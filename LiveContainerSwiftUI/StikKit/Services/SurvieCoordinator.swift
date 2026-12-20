//
//  SurvieCoordinator.swift
//  Note's (StikKit)
//
//  Survie multi-instance (2.9.2 ; relais local 3.1.0) : le GPS simulé (position
//  tenue ou itinéraire) continue si l'app qui le pilote est tuée.
//
//  Principe :
//  - chaque variante Note's (Note's, Note's 2, Note's 3) expose sa session sur
//    127.0.0.1 via `SurvieRelay` (port fixe par variante : 18300 / 18310 /
//    18320 / 18330) : `GET /survie/session` renvoie la session détenue (JSON),
//    `{"ended":true}` après un Stop explicite, ou 404 ; `GET /survie/who` dit
//    quelle session la variante suit. Aucun App Group n'est nécessaire : la
//    boucle locale du téléphone sert de canal entre les variantes, même si
//    elles ont été signées séparément ;
//  - l'instance propriétaire réécrit sa lease toutes les 2 s (durée 6 s) ;
//  - les autres variantes sont réveillées par `notes2://survie?id=…` /
//    `notes3://survie?id=…` (ou rejoignent au lancement / toutes les 2 s en
//    interrogeant les relais des autres variantes), gardent l'audio silencieux
//    actif et interrogent le relais du propriétaire chaque seconde ;
//  - si la lease expire (> 6 s sans battement : app tuée), une variante de
//    secours devient propriétaire et rejoue la tâche (même position, ou
//    l'itinéraire à partir du dernier point atteint) ;
//  - Stop explicite : le propriétaire répond `{"ended":true}` pendant 12 s et
//    tout le monde s'arrête.
//
//  La session détenue par une variante est aussi écrite dans son dossier local
//  (Application Support/Survie/session.json) : si l'app propriétaire est
//  relancée, elle reprend la main immédiatement.
//

import Combine
import CoreLocation
import Foundation
import UIKit

final class SurvieCoordinator: ObservableObject {
    static let shared = SurvieCoordinator()

    // MARK: - Modèle partagé

    struct Session: Codable {
        var id: String
        var kind: String
        var owner: String
        var createdAt: Double
        var leaseUntil: Double
        var latitude: Double?
        var longitude: Double?
        /// Échantillons d'itinéraire : [latitude, longitude, délaiDepuisPrécédent, distanceParcourue].
        var samples: [[Double]]?
        var totalDistance: Double?
        var travelMode: String?
        var progressIndex: Int?
        var progressLatitude: Double?
        var progressLongitude: Double?
        var progressElapsed: Double?
        var trimFactor: Double?
        var multiplier: Double?
        var ended: Bool?
    }

    private struct RouteProgress {
        var index: Int
        var latitude: Double
        var longitude: Double
        var elapsed: Double
        var trimFactor: Double
        var multiplier: Double
    }

    private struct PeerTarget {
        let port: UInt16
        let base: URL
    }

    private enum Mode {
        case idle
        case owner   // session lancée depuis l'écran GPS de cette instance
        case joined  // secours (ou reprise : ownedSession non nil) d'une session partagée
    }

    // MARK: - Constantes

    static let leaseDuration: TimeInterval = 6
    static let heartbeatInterval: TimeInterval = 2
    static let staleGrace: TimeInterval = 600
    /// Durée pendant laquelle le relais répond « ended » après un Stop explicite.
    static let endedGrace: TimeInterval = 12

    static let holdKind = "gps-hold"
    static let routeKind = "gps-route"

    // MARK: - État publié (UI)

    @Published private(set) var isSessionActive = false
    @Published private(set) var activeKind: String?
    @Published private(set) var ownerVariant: String?
    @Published private(set) var isOwner = false
    @Published private(set) var isStandby = false
    @Published private(set) var isExecutingTask = false
    @Published private(set) var connectedPeers: [String] = []
    @Published private(set) var lastEvent: String = ""
    /// Canal entre les variantes : « Relais local (127.0.0.1:<port>) ».
    @Published private(set) var registryLabel: String = "Relais local (démarrage…)"

    // MARK: - État interne

    private let localURL: URL?
    private let appGroupURL: URL?
    private let relay = SurvieRelay.shared

    private var mode: Mode = .idle
    private var currentSessionID: String?
    /// Session dont cette variante est propriétaire (servie par le relais).
    private var ownedSession: Session?
    /// Relais du propriétaire quand on est secours.
    private var peerBaseURL: URL?
    /// Dernière session vue chez le propriétaire (source de la reprise).
    private var lastPolled: Session?
    private var nextHeartbeatAt: TimeInterval = 0
    private var nextPollAt: TimeInterval = 0
    private var nextDiscoverAt: TimeInterval = 0
    private var pollInFlight = false
    private var presenceInFlight = false
    private var endedUntil: TimeInterval = 0
    private var standbyAudioHeld = false
    private var executingSessionID: String?
    private var tickTimer: Timer?
    private var latestRouteProgress: RouteProgress?

    // Rejeu d'itinéraire après reprise.
    private var routeSamples: [[Double]] = []
    private var routeCursor = 0
    private var routeStepTimer: Timer?
    private var routeTrimFactor = 1.0
    private var routeMultiplier = 1.0
    private var routeLastCoordinate: CLLocationCoordinate2D?
    private var routeTotalDistance = 0.0

    private init() {
        localURL = Self.prepareLocalDirectory()
        appGroupURL = Self.sharedAppGroupDirectory()
        relay.onReady = { [weak self] port in
            self?.registryLabel = "Relais local (127.0.0.1:\(port))"
        }
        relay.start()
    }

    // MARK: - Variantes

    /// Identifiant de la variante courante (dérivé du bundle id).
    static var variantID: String {
        let bundleID = Bundle.main.bundleIdentifier ?? ""
        if bundleID.hasSuffix(".note-s2") { return "notes2" }
        if bundleID.hasSuffix(".note-s3") { return "notes3" }
        if bundleID == "com.kdt.livecontainer" { return "livecontainer" }
        return "notes"
    }

    static func variantLabel(_ variant: String) -> String {
        switch variant {
        case "notes2": return "Note's 2"
        case "notes3": return "Note's 3"
        case "livecontainer": return "Note's (LiveContainer)"
        default: return "Note's"
        }
    }

    static var ownLabel: String { variantLabel(variantID) }

    /// Variantes à réveiller (schéma d'URL, nom) quand cette instance démarre une tâche.
    private static var wakeTargets: [(scheme: String, name: String)] {
        switch variantID {
        case "notes2":
            return [("notes3", "Note's 3"), ("livecontainer", "Note's")]
        case "notes3":
            return [("notes2", "Note's 2"), ("livecontainer", "Note's")]
        default:
            return [("notes2", "Note's 2"), ("notes3", "Note's 3")]
        }
    }

    // MARK: - Cycle de vie

    /// À appeler au lancement de l'app (AppDelegate).
    func activate() {
        ensureTimer()
        ensurePairingAvailable()
        guard mode == .idle else { return }
        let now = Date().timeIntervalSince1970
        if let session = readLocalSession() {
            if session.ended == true || now > session.leaseUntil + Self.staleGrace {
                removeLocalSessionFile()
            } else if now <= session.leaseUntil + 1.0 {
                // Cette variante pilotait la session avant d'être relancée : elle reprend la main.
                resumeOwned(session)
                return
            } else {
                removeLocalSessionFile()
            }
        }
        discoverRemoteSession(sessionID: nil)
    }

    /// URLs `notes2://survie?id=…`, `notes3://survie?id=…`, `livecontainer://survie?id=…`.
    @discardableResult
    func handleIncomingURL(_ url: URL) -> Bool {
        guard url.host?.lowercased() == "survie" else { return false }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let id = items.first(where: { $0.name.lowercased() == "id" })?.value
        join(sessionID: id)
        return true
    }

    /// Rejoint une session partagée (réveil par URL ou lancement manuel).
    func join(sessionID: String?) {
        ensureTimer()
        guard mode != .owner else { return }
        guard ownedSession == nil else { return }
        discoverRemoteSession(sessionID: sessionID)
    }

    // MARK: - Démarrage côté propriétaire (écrans GPS)

    /// Position tenue : l'instance courante devient propriétaire de la session.
    func beginLocalHold(latitude: Double, longitude: Double) {
        var session = Session(
            id: UUID().uuidString,
            kind: Self.holdKind,
            owner: Self.variantID,
            createdAt: Date().timeIntervalSince1970,
            leaseUntil: Date().timeIntervalSince1970 + Self.leaseDuration
        )
        session.latitude = latitude
        session.longitude = longitude
        startOwned(session)
    }

    /// Itinéraire : l'instance courante devient propriétaire de la session.
    func beginLocalRoute(samples: [[Double]], totalDistance: Double, travelMode: String) {
        guard samples.count > 1 else { return }
        let now = Date().timeIntervalSince1970
        var session = Session(
            id: UUID().uuidString,
            kind: Self.routeKind,
            owner: Self.variantID,
            createdAt: now,
            leaseUntil: now + Self.leaseDuration
        )
        session.samples = samples
        session.totalDistance = totalDistance
        session.travelMode = travelMode
        session.progressIndex = 0
        session.progressLatitude = samples[0][0]
        session.progressLongitude = samples[0][1]
        session.progressElapsed = 0
        session.trimFactor = 1.0
        session.multiplier = 1.0
        latestRouteProgress = nil
        startOwned(session)
    }

    /// Progression de l'itinéraire joué par l'écran GPS propriétaire.
    func updateRouteProgress(index: Int, coordinate: CLLocationCoordinate2D, elapsed: TimeInterval,
                             trimFactor: Double, multiplier: Double) {
        latestRouteProgress = RouteProgress(
            index: index,
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
            elapsed: elapsed,
            trimFactor: trimFactor,
            multiplier: multiplier
        )
    }

    /// Stop explicite : le relais répond « ended » 12 s (toutes les variantes s'arrêtent).
    func endLocalSession() {
        LogManager.shared.addInfoLog("Survie : session arrêtée par \(Self.ownLabel).")
        endedUntil = Date().timeIntervalSince1970 + Self.endedGrace
        removeLocalSessionFile()
        if executingSessionID != nil {
            stopExecuting()
        }
        releaseStandbyAudio()
        resetState(event: "Session arrêtée")
    }

    /// S'assure que cette variante a un fichier d'appairage pour simuler la
    /// position : le fichier local, sinon la copie partagée dans l'App Group
    /// (si les variantes partagent un groupe), sinon un fichier trouvé dans les
    /// conteneurs SideStore/AltStore. Copié localement.
    @discardableResult
    func ensurePairingAvailable() -> Bool {
        let destination = PairingFileStore.url
        if FileManager.default.fileExists(atPath: destination.path) { return true }
        var candidates: [URL] = []
        if let shared = appGroupURL?.appendingPathComponent("pairingFile.plist") {
            candidates.append(shared)
        }
        candidates.append(contentsOf: PairingFileStore.sideStorePairingURLs())
        for candidate in candidates {
            if let summary = try? PairingFileStore.replace(with: candidate) {
                LogManager.shared.addInfoLog("Survie : fichier d'appairage importé (\(candidate.lastPathComponent), \(summary.kindLabel)) sur \(Self.ownLabel).")
                return true
            }
        }
        return false
    }

    /// Dépose une copie du fichier d'appairage dans l'App Group (s'il existe) :
    /// les variantes de la même équipe peuvent ainsi simuler la position sans
    /// import manuel. Le relais local, lui, ne transporte jamais ce fichier.
    private func sharePairingFileForStandbys() {
        guard let shared = appGroupURL?.appendingPathComponent("pairingFile.plist") else { return }
        let local = PairingFileStore.url
        guard FileManager.default.fileExists(atPath: local.path) else { return }
        if FileManager.default.fileExists(atPath: shared.path) { return }
        try? FileManager.default.copyItem(at: local, to: shared)
    }

    /// État lisible par le serveur local (RPC `survie.state`).
    func snapshot() -> [String: Any] {
        let role: String
        if executingSessionID != nil {
            role = "reprise en cours"
        } else if isOwner {
            role = "propriétaire"
        } else if isStandby {
            role = "secours"
        } else {
            role = "aucun"
        }
        return [
            "variant": Self.variantID,
            "variant_label": Self.ownLabel,
            "registry": registryLabel,
            "active": isSessionActive,
            "kind": activeKind.map { Self.kindLabel($0) } ?? "",
            "owner": ownerVariant.map { Self.variantLabel($0) } ?? "",
            "role": role,
            "is_owner": isOwner,
            "is_executing": isExecutingTask,
            "peers": connectedPeers,
            "last_event": lastEvent,
        ]
    }

    private func startOwned(_ session: Session) {
        removeLocalSessionFile()
        mode = .owner
        currentSessionID = session.id
        ownedSession = session
        endedUntil = 0
        let now = Date().timeIntervalSince1970
        nextHeartbeatAt = now + Self.heartbeatInterval
        isSessionActive = true
        activeKind = session.kind
        ownerVariant = Self.variantID
        isOwner = true
        isStandby = false
        connectedPeers = []
        lastEvent = "Session partagée — \(Self.ownLabel) propriétaire"
        ensureTimer()
        persistOwned(session)
        LogManager.shared.addInfoLog("Survie : session ouverte par \(Self.ownLabel) — \(Self.kindLabel(session.kind)) (\(registryLabel)).")
        sharePairingFileForStandbys()
        wakePeers(sessionID: session.id)
    }

    private func wakePeers(sessionID: String) {
        for target in Self.wakeTargets {
            guard let probe = URL(string: target.scheme + "://") else { continue }
            guard UIApplication.shared.canOpenURL(probe) else { continue }
            guard let url = URL(string: target.scheme + "://survie?id=" + sessionID) else { continue }
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
        }
    }

    // MARK: - Secours / reprise

    private func adoptRemote(session: Session, base: URL) {
        mode = .joined
        currentSessionID = session.id
        peerBaseURL = base
        lastPolled = session
        ownedSession = nil
        endedUntil = 0
        isSessionActive = true
        activeKind = session.kind
        ownerVariant = session.owner
        isOwner = session.owner == Self.variantID
        isStandby = true
        nextPollAt = 0
        if !standbyAudioHeld {
            standbyAudioHeld = true
            BackgroundAudioManager.shared.requestStart()
        }
        ensureTimer()
        syncRelay()
        lastEvent = "Secours actif — reprise automatique si \(Self.variantLabel(session.owner)) s'arrête"
        LogManager.shared.addInfoLog("Survie : \(Self.ownLabel) suit la session de \(Self.variantLabel(session.owner)) (\(base.absoluteString), \(Self.kindLabel(session.kind))).")
    }

    /// Variante propriétaire relancée : elle reprend la main sur sa session locale.
    private func resumeOwned(_ session: Session) {
        mode = .joined
        currentSessionID = session.id
        lastPolled = session
        takeOver(session)
    }

    private func leaveJoined(event: String) {
        if executingSessionID != nil {
            stopExecuting()
        }
        releaseStandbyAudio()
        resetState(event: event)
        LogManager.shared.addInfoLog("Survie : \(Self.ownLabel) quitte la session (\(event)).")
    }

    private func resetState(event: String) {
        mode = .idle
        currentSessionID = nil
        ownedSession = nil
        peerBaseURL = nil
        lastPolled = nil
        isSessionActive = false
        activeKind = nil
        ownerVariant = nil
        isOwner = false
        isStandby = false
        isExecutingTask = false
        connectedPeers = []
        latestRouteProgress = nil
        syncRelay()
        if !event.isEmpty {
            lastEvent = event
        }
    }

    private func releaseStandbyAudio() {
        guard standbyAudioHeld else { return }
        standbyAudioHeld = false
        BackgroundAudioManager.shared.requestStop()
    }

    // MARK: - Battement (timer 1 s, thread principal)

    private func ensureTimer() {
        guard tickTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    private func tick() {
        let now = Date().timeIntervalSince1970
        switch mode {
        case .idle:
            tickIdle(now: now)
        case .owner:
            tickOwner(now: now)
        case .joined:
            tickJoined(now: now)
        }
    }

    private func tickIdle(now: TimeInterval) {
        guard now >= nextDiscoverAt else { return }
        nextDiscoverAt = now + 2.0
        discoverRemoteSession(sessionID: nil)
    }

    private func tickOwner(now: TimeInterval) {
        guard let id = currentSessionID else {
            resetState(event: "")
            return
        }
        guard var mine = ownedSession, mine.id == id else {
            resetState(event: "Session terminée")
            return
        }
        guard now >= nextHeartbeatAt else { return }
        nextHeartbeatAt = now + Self.heartbeatInterval
        mine.owner = Self.variantID
        mine.leaseUntil = now + Self.leaseDuration
        applyProgress(to: &mine)
        persistOwned(mine)
        probePresence(sessionID: id)
    }

    private func tickJoined(now: TimeInterval) {
        guard let id = currentSessionID else {
            resetState(event: "")
            return
        }
        if ownedSession != nil {
            // Nous sommes propriétaires (reprise) : on renouvelle la lease.
            guard now >= nextHeartbeatAt else { return }
            nextHeartbeatAt = now + Self.heartbeatInterval
            var updated = ownedSession ?? Session(id: id, kind: Self.holdKind, owner: Self.variantID,
                                                  createdAt: now, leaseUntil: now + Self.leaseDuration)
            updated.owner = Self.variantID
            updated.leaseUntil = now + Self.leaseDuration
            applyProgress(to: &updated)
            persistOwned(updated)
            ownerVariant = Self.variantID
            isOwner = true
            probePresence(sessionID: id)
            return
        }
        if let last = lastPolled, last.id == id, now > last.leaseUntil + 1.0 {
            takeOver(last)
            return
        }
        guard let base = peerBaseURL, let basePort = base.port else { return }
        guard now >= nextPollAt, !pollInFlight else { return }
        nextPollAt = now + 1.0
        pollOwner(port: UInt16(basePort), sessionID: id)
    }

    private func applyProgress(to session: inout Session) {
        guard let progress = latestRouteProgress else { return }
        session.progressIndex = progress.index
        session.progressLatitude = progress.latitude
        session.progressLongitude = progress.longitude
        session.progressElapsed = progress.elapsed
        session.trimFactor = progress.trimFactor
        session.multiplier = progress.multiplier
    }

    private func takeOver(_ session: Session) {
        guard ensurePairingAvailable() else {
            lastEvent = "Secours prêt, mais fichier d'appairage absent sur \(Self.ownLabel)"
            return
        }
        guard session.kind == Self.holdKind || session.kind == Self.routeKind else {
            lastEvent = "Tâche « \(session.kind) » non prise en charge par cette version"
            return
        }
        let now = Date().timeIntervalSince1970
        var updated = session
        updated.owner = Self.variantID
        updated.leaseUntil = now + Self.leaseDuration
        mode = .joined
        currentSessionID = session.id
        ownerVariant = Self.variantID
        isOwner = true
        isStandby = true
        isSessionActive = true
        activeKind = updated.kind
        endedUntil = 0
        nextHeartbeatAt = now + Self.heartbeatInterval
        releaseStandbyAudio()
        persistOwned(updated)
        startExecuting(updated)
        lastEvent = "Reprise sur \(Self.ownLabel) — la tâche continue (\(Self.kindLabel(updated.kind)))"
        LogManager.shared.addInfoLog("Survie : reprise sur \(Self.ownLabel) — \(Self.kindLabel(updated.kind)).")
    }

    static func kindLabel(_ kind: String) -> String {
        switch kind {
        case holdKind: return "position tenue"
        case routeKind: return "itinéraire"
        default: return kind
        }
    }

    // MARK: - Exécution (reprise)

    private func startExecuting(_ session: Session) {
        executingSessionID = session.id
        isExecutingTask = true
        if session.kind == Self.holdKind {
            let coordinate = CLLocationCoordinate2D(
                latitude: session.latitude ?? session.progressLatitude ?? 0,
                longitude: session.longitude ?? session.progressLongitude ?? 0
            )
            startHoldResending(at: coordinate)
            return
        }
        // Itinéraire : reprend au dernier point atteint.
        let samples = session.samples ?? []
        guard samples.count > 1 else {
            stopExecuting()
            return
        }
        let startIndex = min(max(session.progressIndex ?? 0, 0), samples.count - 1)
        routeSamples = samples
        routeCursor = startIndex
        routeTrimFactor = max(0.5, min(1.5, session.trimFactor ?? 1.0))
        routeMultiplier = max(0.1, session.multiplier ?? 1.0)
        routeTotalDistance = session.totalDistance ?? samples.last?[3] ?? 0
        let startCoordinate = CLLocationCoordinate2D(
            latitude: session.progressLatitude ?? samples[startIndex][0],
            longitude: session.progressLongitude ?? samples[startIndex][1]
        )
        routeLastCoordinate = startCoordinate
        let coordinates = samples[startIndex...].map {
            CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1])
        }
        _ = LocationSimulationSession.shared.startRoute(
            at: startCoordinate,
            coordinates: coordinates,
            travelMode: RouteTravelMode(rawValue: session.travelMode ?? "") ?? .driving,
            segmentSpeeds: nil,
            distance: routeTotalDistance,
            duration: 60
        )
        let deviceIP = DeviceConnectionContext.targetIPAddress
        let pairingPath = PairingFileStore.prepareURL().path
        LocationSimulationCommandQueue.shared.async {
            _ = simulate_location(deviceIP, startCoordinate.latitude, startCoordinate.longitude, pairingPath)
        }
        stepRoute()
    }

    private func startHoldResending(at coordinate: CLLocationCoordinate2D) {
        let deviceIP = DeviceConnectionContext.targetIPAddress
        let pairingPath = PairingFileStore.prepareURL().path
        LocationSimulationCommandQueue.shared.async {
            _ = simulate_location(deviceIP, coordinate.latitude, coordinate.longitude, pairingPath)
        }
        LocationSimulationSession.shared.startResending(at: coordinate) {
            LocationSimulationCommandQueue.shared.async {
                _ = simulate_location(deviceIP, coordinate.latitude, coordinate.longitude, pairingPath)
            }
        }
    }

    private func stepRoute() {
        routeStepTimer?.invalidate()
        routeStepTimer = nil
        guard executingSessionID != nil else { return }
        guard routeCursor + 1 < routeSamples.count else {
            if let last = routeLastCoordinate {
                startHoldResending(at: last)
            }
            return
        }
        let nextIndex = routeCursor + 1
        let sample = routeSamples[nextIndex]
        let baseDelay = max(0.02, sample[2] * routeTrimFactor)
        let delay = max(0.02, baseDelay / routeMultiplier)
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            DispatchQueue.main.async {
                self?.sendRouteSample(nextIndex)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        routeStepTimer = timer
    }

    private func sendRouteSample(_ index: Int) {
        guard executingSessionID != nil, index < routeSamples.count else { return }
        let sample = routeSamples[index]
        let coordinate = CLLocationCoordinate2D(latitude: sample[0], longitude: sample[1])
        let deviceIP = DeviceConnectionContext.targetIPAddress
        let pairingPath = PairingFileStore.prepareURL().path
        let total = max(routeTotalDistance, 1)
        LocationSimulationCommandQueue.shared.async { [weak self] in
            let code = simulate_location(deviceIP, coordinate.latitude, coordinate.longitude, pairingPath)
            DispatchQueue.main.async {
                guard let self, self.executingSessionID != nil else { return }
                guard code == 0 else { // LocationSimulationStatus.ok
                    self.routeStepTimer = nil
                    self.lastEvent = "Itinéraire interrompu (code \(code)) — position tenue"
                    self.startHoldResending(at: self.routeLastCoordinate ?? coordinate)
                    return
                }
                self.routeCursor = index
                self.routeLastCoordinate = coordinate
                LocationSimulationSession.shared.updateCoordinate(coordinate, progress: min(1, sample[3] / total))
                let elapsed = self.routeSamples[0...index].reduce(0.0) { $0 + max(0, $1[2]) } * self.routeTrimFactor
                self.latestRouteProgress = RouteProgress(
                    index: index,
                    latitude: coordinate.latitude,
                    longitude: coordinate.longitude,
                    elapsed: elapsed,
                    trimFactor: self.routeTrimFactor,
                    multiplier: self.routeMultiplier
                )
                self.stepRoute()
            }
        }
    }

    private func stopExecuting() {
        executingSessionID = nil
        isExecutingTask = false
        routeStepTimer?.invalidate()
        routeStepTimer = nil
        routeSamples = []
        routeCursor = 0
        routeLastCoordinate = nil
        LocationSimulationSession.shared.stop()
        LocationSimulationCommandQueue.shared.async {
            _ = clear_simulated_location()
        }
    }

    // MARK: - Relais local (127.0.0.1) : publier, interroger, découvrir

    private static func prepareLocalDirectory() -> URL? {
        let fileManager = FileManager.default
        let directory = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Survie", isDirectory: true)
        if (try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)) != nil {
            return directory
        }
        return nil
    }

    /// Plist du profil de provisionnement embarqué (`embedded.mobileprovision`).
    private static func profilePlist() -> [String: Any]? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), options: .backwards),
              start.lowerBound < end.upperBound else {
            return nil
        }
        let plistData = data.subdata(in: start.lowerBound..<end.upperBound)
        return try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any]
    }

    /// Identifiants App Group candidats (groupes du profil embarqué, puis
    /// conventions SideStore/AltStore avec l'équipe du profil, puis sans suffixe).
    private static func appGroupIdentifiers() -> [String] {
        let profile = profilePlist()
        let entitlements = profile?["Entitlements"] as? [String: Any]
        var groups: [String] = []
        if let list = entitlements?["com.apple.security.application-groups"] as? [String] {
            groups.append(contentsOf: list)
        }
        var teamID: String?
        if let appID = entitlements?["application-identifier"] as? String, let dot = appID.firstIndex(of: ".") {
            teamID = String(appID[..<dot])
        }
        if teamID == nil, let teams = profile?["TeamIdentifier"] as? [String] {
            teamID = teams.first
        }
        if let teamID, !teamID.isEmpty {
            groups.append("group.com.SideStore.SideStore." + teamID)
            groups.append("group.com.rileytestut.AltStore." + teamID)
        }
        groups.append("group.com.SideStore.SideStore")
        groups.append("group.com.rileytestut.AltStore")
        var seen = Set<String>()
        return groups.filter { seen.insert($0).inserted }
    }

    /// App Group éventuel (variantes signées par la même équipe) : sert
    /// uniquement à partager le fichier d'appairage, jamais la session.
    private static func sharedAppGroupDirectory() -> URL? {
        let fileManager = FileManager.default
        for groupID in appGroupIdentifiers() {
            guard let container = fileManager.containerURL(forSecurityApplicationGroupIdentifier: groupID) else { continue }
            let directory = container.appendingPathComponent("Survie", isDirectory: true)
            if (try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)) != nil {
                return directory
            }
        }
        return nil
    }

    private var localSessionURL: URL? {
        localURL?.appendingPathComponent("session.json")
    }

    private func readLocalSession() -> Session? {
        guard let url = localSessionURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Session.self, from: data)
    }

    private func removeLocalSessionFile() {
        guard let url = localSessionURL else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// Enregistre la session détenue (fichier local + réponse du relais).
    private func persistOwned(_ session: Session) {
        ownedSession = session
        if let url = localSessionURL, let data = try? JSONEncoder().encode(session) {
            try? data.write(to: url, options: .atomic)
        }
        syncRelay()
    }

    /// Recopie l'état courant vers le relais (session détenue, fin explicite, session suivie).
    private func syncRelay() {
        let now = Date().timeIntervalSince1970
        let payload: Data? = ownedSession.flatMap { try? JSONEncoder().encode($0) }
        relay.update(sessionPayload: payload,
                     endedUntil: endedUntil > now ? endedUntil : 0,
                     following: currentSessionID ?? "")
    }

    /// Relais des autres variantes (ports candidats de chacune).
    private static func peerTargets() -> [PeerTarget] {
        var targets: [PeerTarget] = []
        for variant in ["notes", "notes2", "notes3", "livecontainer"] where variant != variantID {
            for port in SurvieRelay.candidatePorts(for: variant) {
                if let base = URL(string: "http://127.0.0.1:\(port)") {
                    targets.append(PeerTarget(port: port, base: base))
                }
            }
        }
        return targets
    }

    /// GET local (127.0.0.1) ; la réponse est toujours rendue sur le thread principal.
    private func getPeer(port: UInt16, path: String, completion: @escaping (Int, Data?) -> Void) {
        guard let url = URL(string: "http://127.0.0.1:\(port)\(path)") else {
            completion(0, nil)
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 0.5
        request.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: request) { data, response, error in
            let code = error == nil ? ((response as? HTTPURLResponse)?.statusCode ?? 0) : 0
            DispatchQueue.main.async { completion(code, data) }
        }.resume()
    }

    /// Interroge le relais du propriétaire (une fois par seconde).
    private func pollOwner(port: UInt16, sessionID: String) {
        pollInFlight = true
        getPeer(port: port, path: "/survie/session") { [weak self] code, data in
            guard let self else { return }
            self.pollInFlight = false
            guard self.mode == .joined, self.currentSessionID == sessionID, self.ownedSession == nil else { return }
            guard code == 200, let data else { return }
            if let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
               (object["ended"] as? Bool) == true {
                self.leaveJoined(event: "Session arrêtée")
                return
            }
            if let session = try? JSONDecoder().decode(Session.self, from: data),
               session.id == sessionID, session.ended != true {
                self.lastPolled = session
                self.ownerVariant = session.owner
            }
        }
    }

    /// Cherche une session active chez les autres variantes et la rejoint
    /// (au lancement, au réveil par URL, ou toutes les 2 s quand on est inactif).
    private func discoverRemoteSession(sessionID: String?) {
        guard mode != .owner, ownedSession == nil else { return }
        let wanted = (sessionID?.isEmpty == false) ? sessionID : nil
        scanPeers { [weak self] hits in
            guard let self else { return }
            guard self.mode != .owner, self.ownedSession == nil else { return }
            let now = Date().timeIntervalSince1970
            let live = hits.filter { hit in
                hit.session.ended != true
                    && now <= hit.session.leaseUntil + Self.staleGrace
                    && (wanted == nil || hit.session.id == wanted)
            }
            guard let found = live.first else { return }
            if self.mode == .joined, self.currentSessionID == found.session.id {
                self.peerBaseURL = found.base
                self.lastPolled = found.session
                return
            }
            self.adoptRemote(session: found.session, base: found.base)
        }
    }

    private func scanPeers(_ completion: @escaping ([(base: URL, session: Session)]) -> Void) {
        let targets = Self.peerTargets()
        guard !targets.isEmpty else {
            completion([])
            return
        }
        let group = DispatchGroup()
        var hits: [(base: URL, session: Session)] = []
        for target in targets {
            group.enter()
            getPeer(port: target.port, path: "/survie/session") { code, data in
                defer { group.leave() }
                guard code == 200, let data,
                      let session = try? JSONDecoder().decode(Session.self, from: data),
                      session.ended != true else { return }
                // Les réponses arrivent sur le thread principal : pas de course sur `hits`.
                hits.append((target.base, session))
            }
        }
        group.notify(queue: .main) { completion(hits) }
    }

    /// Demande aux autres variantes ce qu'elles suivent (affichage « Secours actifs »).
    private func probePresence(sessionID: String) {
        guard !presenceInFlight else { return }
        let targets = Self.peerTargets()
        guard !targets.isEmpty else { return }
        presenceInFlight = true
        let group = DispatchGroup()
        var variants: [String] = []
        for target in targets {
            group.enter()
            getPeer(port: target.port, path: "/survie/who") { code, data in
                defer { group.leave() }
                guard code == 200, let data,
                      let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                      (object["following"] as? String) == sessionID,
                      let variant = object["variant"] as? String else { return }
                if !variants.contains(variant) { variants.append(variant) }
            }
        }
        group.notify(queue: .main) { [weak self] in
            guard let self else { return }
            self.presenceInFlight = false
            guard self.isOwner, self.currentSessionID == sessionID else { return }
            self.connectedPeers = variants.map { Self.variantLabel($0) }.sorted()
        }
    }
}
