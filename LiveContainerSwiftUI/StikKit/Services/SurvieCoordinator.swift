//
//  SurvieCoordinator.swift
//  Note's (StikKit)
//
//  Survie multi-instance (2.9.2) : le GPS simulé (position tenue ou
//  itinéraire) continue si l'app qui le pilote est tuée.
//
//  Principe :
//  - toutes les variantes Note's (Note's, Note's 2, Note's 3) partagent un
//    App Group ; une session active y est décrite dans
//    `Survie/session.json` (type de tâche, propriétaire, lease, progression) ;
//  - l'instance propriétaire réécrit sa lease toutes les 2 s (durée 6 s) ;
//  - les autres variantes sont réveillées par `notes2://survie?id=…` /
//    `notes3://survie?id=…` (ou rejoignent au lancement), gardent l'audio
//    silencieux actif et surveillent la lease ;
//  - si la lease expire (> 6 s sans battement : app tuée), une variante de
//    secours devient propriétaire et rejoue la tâche (même position, ou
//    l'itinéraire à partir du dernier point atteint) ;
//  - Stop explicite : le fichier de session est effacé, tout le monde s'arrête.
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

    private struct Presence: Codable {
        var variant: String
        var sessionID: String
        var at: Double
    }

    private struct RouteProgress {
        var index: Int
        var latitude: Double
        var longitude: Double
        var elapsed: Double
        var trimFactor: Double
        var multiplier: Double
    }

    private enum Mode {
        case idle
        case owner   // session lancée depuis l'écran GPS de cette instance
        case joined  // secours (ou reprise) d'une session partagée
    }

    // MARK: - Constantes

    static let leaseDuration: TimeInterval = 6
    static let heartbeatInterval: TimeInterval = 2
    static let staleGrace: TimeInterval = 600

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
    /// Où vit le registre partagé : App Group (partagé entre les Note's) ou local.
    @Published private(set) var registryLabel: String = ""

    // MARK: - État interne

    private let registryURL: URL?
    private var mode: Mode = .idle
    private var currentSessionID: String?
    private var nextHeartbeatAt: TimeInterval = 0
    private var nextPresenceAt: TimeInterval = 0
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
        let resolved = Self.resolveRegistryDirectory()
        registryURL = resolved.url
        registryLabel = resolved.label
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
        guard let session = readSession() else { return }
        let now = Date().timeIntervalSince1970
        if session.ended == true || now > session.leaseUntil + Self.staleGrace {
            removeSessionFiles()
            return
        }
        if session.owner != Self.variantID || now > session.leaseUntil {
            adopt(session)
        }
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
        guard let session = readSession(), session.ended != true else { return }
        let now = Date().timeIntervalSince1970
        guard now <= session.leaseUntil + Self.staleGrace else { return }
        if let sessionID, !sessionID.isEmpty, session.id != sessionID { return }
        if mode == .joined, currentSessionID == session.id { return }
        adopt(session)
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

    /// Stop explicite : efface la session partagée (toutes les variantes s'arrêtent).
    func endLocalSession() {
        LogManager.shared.addInfoLog("Survie : session arrêtée par \(Self.ownLabel).")
        removeSessionFiles()
        if executingSessionID != nil {
            stopExecuting()
        }
        releaseStandbyAudio()
        resetState(event: "Session arrêtée")
    }

    /// S'assure que cette variante a un fichier d'appairage pour simuler la
    /// position : le fichier local, sinon la copie partagée dans le dossier
    /// Survie de l'App Group (déposée par la variante propriétaire), sinon un
    /// fichier trouvé dans les conteneurs SideStore/AltStore. Copié localement.
    @discardableResult
    func ensurePairingAvailable() -> Bool {
        let destination = PairingFileStore.url
        if FileManager.default.fileExists(atPath: destination.path) { return true }
        var candidates: [URL] = []
        if let shared = registryURL?.appendingPathComponent("pairingFile.plist") {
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

    /// Dépose une copie du fichier d'appairage dans le dossier Survie de l'App
    /// Group (accès limité aux apps de la même équipe) : la variante de secours
    /// peut ainsi simuler la position sans import manuel.
    private func sharePairingFileForStandbys() {
        guard let shared = registryURL?.appendingPathComponent("pairingFile.plist") else { return }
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
        removeSessionFiles()
        writeSession(session)
        mode = .owner
        currentSessionID = session.id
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
        LogManager.shared.addInfoLog("Survie : session ouverte par \(Self.ownLabel) — \(Self.kindLabel(session.kind)) (registre : \(registryLabel)).")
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

    private func adopt(_ session: Session) {
        mode = .joined
        currentSessionID = session.id
        isSessionActive = true
        activeKind = session.kind
        ownerVariant = session.owner
        isOwner = session.owner == Self.variantID
        isStandby = true
        nextPresenceAt = 0
        if !standbyAudioHeld {
            standbyAudioHeld = true
            BackgroundAudioManager.shared.requestStart()
        }
        ensureTimer()
        lastEvent = isOwner
            ? "Secours prêt — reprise de la tâche"
            : "Secours actif — reprise automatique si \(Self.variantLabel(session.owner)) s'arrête"
        LogManager.shared.addInfoLog("Survie : \(Self.ownLabel) suit la session de \(Self.variantLabel(session.owner)) (\(Self.kindLabel(session.kind))).")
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
        isSessionActive = false
        activeKind = nil
        ownerVariant = nil
        isOwner = false
        isStandby = false
        isExecutingTask = false
        connectedPeers = []
        latestRouteProgress = nil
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
        guard let session = readSession() else { return }
        if session.ended == true || now > session.leaseUntil + Self.staleGrace {
            removeSessionFiles()
            return
        }
        // Session vivante (ou très récemment orpheline) : on devient secours.
        adopt(session)
    }

    private func tickOwner(now: TimeInterval) {
        guard let id = currentSessionID else {
            resetState(event: "")
            return
        }
        guard let session = readSession(), session.id == id, session.ended != true else {
            // Session effacée ailleurs : on ne touche pas au GPS de l'écran.
            resetState(event: "Session terminée")
            return
        }
        guard now >= nextHeartbeatAt else { return }
        nextHeartbeatAt = now + Self.heartbeatInterval
        var updated = session
        updated.owner = Self.variantID
        updated.leaseUntil = now + Self.leaseDuration
        applyProgress(to: &updated)
        writeSession(updated)
        connectedPeers = peerLabels(sessionID: id, now: now)
    }

    private func tickJoined(now: TimeInterval) {
        guard let id = currentSessionID else {
            resetState(event: "")
            return
        }
        guard let session = readSession(), session.id == id, session.ended != true else {
            leaveJoined(event: "Session terminée")
            return
        }
        if session.owner == Self.variantID {
            // Nous sommes propriétaires (reprise) : on renouvelle la lease.
            guard now >= nextHeartbeatAt else { return }
            nextHeartbeatAt = now + Self.heartbeatInterval
            var updated = session
            updated.leaseUntil = now + Self.leaseDuration
            applyProgress(to: &updated)
            writeSession(updated)
            ownerVariant = Self.variantID
            isOwner = true
            connectedPeers = peerLabels(sessionID: id, now: now)
            return
        }
        if now > session.leaseUntil + 1.0 {
            takeOver(session)
            return
        }
        ownerVariant = session.owner
        isOwner = false
        if now >= nextPresenceAt {
            nextPresenceAt = now + Self.heartbeatInterval
            writePresence(sessionID: id, now: now)
            connectedPeers = peerLabels(sessionID: id, now: now)
        }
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
        writeSession(updated)
        mode = .joined
        currentSessionID = session.id
        ownerVariant = Self.variantID
        isOwner = true
        isStandby = true
        nextHeartbeatAt = now + Self.heartbeatInterval
        releaseStandbyAudio()
        startExecuting(updated)
        connectedPeers = peerLabels(sessionID: session.id, now: now)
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

    // MARK: - Fichiers partagés (App Group)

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

    /// Identifiants App Group candidats pour cette app (les mêmes pour toutes les
    /// variantes Note's signées avec la même équipe) : groupes du profil embarqué,
    /// puis `group.com.SideStore.SideStore.<équipe>` / `group.com.rileytestut.AltStore.<équipe>`
    /// (convention de LiveContainer), puis noms sans suffixe.
    /// `containerURL(forSecurityApplicationGroupIdentifier:)` ne renvoie un
    /// conteneur que pour un groupe réellement autorisé pour cette app.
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

    /// Cherche le dossier partagé entre les variantes Note's : le conteneur d'un
    /// App Group autorisé à cette app (le même pour toutes les variantes de
    /// l'équipe), sinon un repli local (non partagé).
    private static func resolveRegistryDirectory() -> (url: URL?, label: String) {
        let fileManager = FileManager.default
        func prepare(_ container: URL, label: String) -> (url: URL?, label: String) {
            let directory = container.appendingPathComponent("Survie", isDirectory: true)
            if (try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)) != nil {
                return (directory, label)
            }
            return (nil, "Indisponible")
        }
        for groupID in appGroupIdentifiers() {
            if let container = fileManager.containerURL(forSecurityApplicationGroupIdentifier: groupID) {
                return prepare(container, label: "App Group partagé (\(groupID))")
            }
        }
        let fallback = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Survie", isDirectory: true)
        if (try? fileManager.createDirectory(at: fallback, withIntermediateDirectories: true)) != nil {
            return (fallback, "Local à cette variante (aucun App Group partagé)")
        }
        return (nil, "Indisponible")
    }

    private var directoryURL: URL? { registryURL }

    private var sessionFileURL: URL? {
        directoryURL?.appendingPathComponent("session.json")
    }

    private func presenceFileURL(for variant: String) -> URL? {
        directoryURL?.appendingPathComponent("presence-\(variant).json")
    }

    private func readSession() -> Session? {
        guard let url = sessionFileURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Session.self, from: data)
    }

    private func writeSession(_ session: Session) {
        guard let url = sessionFileURL, let data = try? JSONEncoder().encode(session) else { return }
        try? data.write(to: url, options: .atomic)
    }

    private func writePresence(sessionID: String, now: TimeInterval) {
        guard let url = presenceFileURL(for: Self.variantID) else { return }
        let presence = Presence(variant: Self.variantID, sessionID: sessionID, at: now)
        guard let data = try? JSONEncoder().encode(presence) else { return }
        try? data.write(to: url, options: .atomic)
    }

    private func peerLabels(sessionID: String, now: TimeInterval) -> [String] {
        var labels: [String] = []
        for variant in ["notes", "notes2", "notes3", "livecontainer"] where variant != Self.variantID {
            guard let url = presenceFileURL(for: variant),
                  let data = try? Data(contentsOf: url),
                  let presence = try? JSONDecoder().decode(Presence.self, from: data),
                  presence.sessionID == sessionID,
                  now - presence.at <= 8 else { continue }
            labels.append(Self.variantLabel(variant))
        }
        return labels
    }

    private func removeSessionFiles() {
        let fileManager = FileManager.default
        guard let directory = directoryURL else { return }
        if let files = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            for file in files where file.lastPathComponent == "session.json" || file.lastPathComponent.hasPrefix("presence-") {
                try? fileManager.removeItem(at: file)
            }
        }
    }
}
