//
//  NotesParentalServerSync.swift
//  Note's
//
//  Serveur parent du contrôle parental (3.10.6) : synchronisation entre le
//  téléphone parent et le téléphone enfant, indépendante du serveur de
//  sauvegarde. Le téléphone parent crée un mot de passe spécial ; le téléphone
//  enfant se connecte avec l'adresse du serveur parent et ce mot de passe.
//
//  Le téléphone parent envoie les règles et les actions (bonus, pause,
//  verrouillage, réponse aux demandes) ; le téléphone enfant envoie sa demande
//  en cours, son activité et ses événements. Le parent reçoit une notification
//  locale et une alerte dans l'app.
//

import Combine
import Foundation
import Security
import SwiftUI
import UIKit
import UserNotifications

// MARK: - Modèles échangés avec le serveur parent

struct NotesParentalRulesSnapshot: Codable, Equatable {
    var isEnabled: Bool
    var dailyQuotaMinutes: Int
    var weekendQuotaEnabled: Bool
    var weekendQuotaMinutes: Int
    var bedtimeEnabled: Bool
    var bedtimeStart: Int
    var bedtimeEnd: Int
    var scheduleEnabled: Bool
    var dayRules: [String: NotesParentalDayRule]
    var appRules: [String: NotesParentalAppRule]
    var appNames: [String: String]
    var allowExtraTimeRequests: Bool
    var requirePINToInstall: Bool
    var requirePINToDelete: Bool
    var requirePINToChangeSettings: Bool
    var requirePINToImportData: Bool

    init(state: NotesParentalState) {
        isEnabled = state.isEnabled
        dailyQuotaMinutes = state.dailyQuotaMinutes
        weekendQuotaEnabled = state.weekendQuotaEnabled
        weekendQuotaMinutes = state.weekendQuotaMinutes
        bedtimeEnabled = state.bedtimeEnabled
        bedtimeStart = state.bedtimeStart
        bedtimeEnd = state.bedtimeEnd
        scheduleEnabled = state.scheduleEnabled
        dayRules = state.dayRules
        appRules = state.appRules
        appNames = state.appNames
        allowExtraTimeRequests = state.allowExtraTimeRequests
        requirePINToInstall = state.requirePINToInstall
        requirePINToDelete = state.requirePINToDelete
        requirePINToChangeSettings = state.requirePINToChangeSettings
        requirePINToImportData = state.requirePINToImportData
    }
}

struct NotesParentalCloudRequest: Codable, Identifiable, Equatable {
    var id: UUID
    var date: Date
    var requestedMinutes: Int
    var appName: String
    var reason: String
    var status: String        // "pending" | "approved" | "refused"
    var decidedAt: Date?
    var grantedMinutes: Int?
}

struct NotesParentalCloudEvent: Codable, Identifiable, Equatable {
    var id: UUID
    var date: Date
    var kind: String
    var title: String
    var appName: String
}

struct NotesParentalCloudAction: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var date: Date
    var kind: String          // bonus | pause | resume | lock | resetUsage | approveRequest | refuseRequest
    var minutes: Int = 0
    var requestID: UUID? = nil
}

struct NotesParentalChildReport: Codable, Equatable {
    var deviceName: String
    var lastSeen: Date
    var isEnabled: Bool
    var rulesAppliedAt: Double
    var pendingRequest: NotesParentalCloudRequest?
    var todayUsedSeconds: Int
    var todayRemainingMinutes: Int?
    var events: [NotesParentalCloudEvent]
    var requests: [NotesParentalCloudRequest]
}

struct NotesParentalCloudDoc: Codable, Equatable {
    var version: Int = 1
    var rulesUpdatedAt: Double = 0
    var rules: NotesParentalRulesSnapshot?
    var actions: [NotesParentalCloudAction] = []
    var child: NotesParentalChildReport?
}

private struct NotesParentalStateEnvelope: Codable {
    var ok: Bool?
    var state: NotesParentalCloudDoc?
}

struct NotesParentalInAppAlert: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var date: Date
    var title: String
    var body: String
}

private struct NotesParentalLocalState: Codable {
    var appliedActionIDs: [UUID] = []
    var appliedRulesUpdatedAt: Double = 0
    var requests: [NotesParentalCloudRequest] = []
    var seenChildEventIDs: [UUID] = []
    var seenPendingRequestID: UUID? = nil
    var hasSeenChildReport: Bool = false
    var alerts: [NotesParentalInAppAlert] = []
    var lastChildSyncAt: Double = 0
}

struct NotesParentalHTTPResponse {
    var status: Int
    var data: Data?
    var error: String?
}

enum NotesParentalHTTP {
    static func normalizedBase(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if !s.contains("://") { s = "https://" + s }
        while s.hasSuffix("/") { s.removeLast() }
        guard let url = URL(string: s),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    static func request(
        method: String,
        base: URL,
        path: String,
        password: String? = nil,
        adminToken: String? = nil,
        body: Data? = nil,
        timeout: TimeInterval = 20
    ) async -> NotesParentalHTTPResponse {
        guard var comps = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            return NotesParentalHTTPResponse(status: 0, data: nil, error: "adresse invalide")
        }
        let basePath = comps.path
        comps.path = (basePath == "/" ? "" : basePath) + path
        guard let url = comps.url else {
            return NotesParentalHTTPResponse(status: 0, data: nil, error: "adresse invalide")
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: timeout)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let password {
            req.setValue(password, forHTTPHeaderField: "X-Notes-Parent-Password")
        }
        if let adminToken {
            req.setValue("Bearer \(adminToken)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout + 10
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, response) = try await session.data(for: req)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            return NotesParentalHTTPResponse(status: status, data: data, error: nil)
        } catch {
            return NotesParentalHTTPResponse(status: 0, data: nil, error: friendly(error))
        }
    }

    static func friendly(_ error: Error) -> String {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorTimedOut: return "délai dépassé"
            case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: return "serveur introuvable"
            case NSURLErrorCannotConnectToHost: return "connexion refusée"
            case NSURLErrorNotConnectedToInternet: return "pas de connexion Internet"
            case NSURLErrorNetworkConnectionLost: return "connexion interrompue"
            case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted,
                 NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateNotYetValid,
                 NSURLErrorServerCertificateHasUnknownRoot:
                return "connexion HTTPS impossible (certificat)"
            default: break
            }
        }
        return error.localizedDescription
    }
}

final class NotesParentalNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotesParentalNotificationDelegate()

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }
}

// MARK: - Gestionnaire de synchronisation parent-enfant

@MainActor
final class NotesParentalServerSync: ObservableObject {
    static let shared = NotesParentalServerSync()

    @Published private(set) var role: String?          // "parent" | "child" | nil
    @Published private(set) var serverURL: String
    @Published private(set) var specialPassword: String
    @Published private(set) var isSyncing: Bool = false
    @Published private(set) var lastSyncDate: Date?
    @Published private(set) var lastError: String?
    @Published private(set) var statusDetail: String = ""
    @Published private(set) var cloudDoc: NotesParentalCloudDoc?
    @Published private(set) var alerts: [NotesParentalInAppAlert] = []
    @Published private(set) var unseenAlerts: Int = 0

    private static let defaultsRole = "notes.parental.server.role"
    private static let defaultsURL = "notes.parental.server.url"
    private static let defaultsLocal = "notes.parental.server.local"
    private static let keychainService = "com.anonymousdev-1.notes.parental"
    private static let keychainPassword = "parentPassword"
    private static let keychainAdmin = "serverAdminToken"

    private var localState: NotesParentalLocalState
    private var timer: Timer?
    private var scheduleTask: Task<Void, Never>?
    private var isApplyingRemote = false
    private var needsResync = false

    private init() {
        let d = UserDefaults.standard
        let loaded: NotesParentalLocalState
        if let data = d.data(forKey: Self.defaultsLocal),
           let decoded = try? JSONDecoder().decode(NotesParentalLocalState.self, from: data) {
            loaded = decoded
        } else {
            loaded = NotesParentalLocalState()
        }
        let storedRole = d.string(forKey: Self.defaultsRole)
        role = (storedRole == "parent" || storedRole == "child") ? storedRole : nil
        serverURL = d.string(forKey: Self.defaultsURL) ?? ""
        specialPassword = Self.keychainLoad(Self.keychainPassword)
        localState = loaded
        alerts = loaded.alerts
    }

    var isConfigured: Bool {
        role != nil && !specialPassword.isEmpty && NotesParentalHTTP.normalizedBase(serverURL) != nil
    }

    var isParent: Bool { role == "parent" }
    var isChild: Bool { role == "child" }

    // MARK: Cycle de vie

    func start() {
        UNUserNotificationCenter.current().delegate = NotesParentalNotificationDelegate.shared
        guard timer == nil else { return }
        let t = Timer(timeInterval: 25, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.syncOnce() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        if isConfigured {
            Task { await syncOnce() }
        }
    }

    func handleScenePhase(_ phase: ScenePhase) {
        if phase == .active, isConfigured {
            Task { await syncOnce() }
        }
    }

    /// Appelé quand le contrôle parental local change (règles, demande, usage…).
    func noteStateChanged() {
        guard isConfigured, !isApplyingRemote else { return }
        scheduleTask?.cancel()
        scheduleTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            await self?.syncOnce()
        }
    }

    func syncNow() {
        scheduleTask?.cancel()
        if isSyncing {
            needsResync = true
            return
        }
        Task { await syncOnce() }
    }

    // MARK: Configuration

    func setupParent(url: String, adminToken: String) async -> Bool {
        let token = adminToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let base = NotesParentalHTTP.normalizedBase(url) else {
            setError("Adresse du serveur parent invalide. Exemple : https://sync.exemple.com")
            return false
        }
        guard token.count >= 16 else {
            setError("Le code d'accès du serveur est trop court (16 caractères minimum).")
            return false
        }
        let newPassword = Self.makeSpecialPassword()
        guard let body = try? JSONSerialization.data(withJSONObject: ["password": newPassword]) else {
            setError("Impossible de préparer le mot de passe spécial.")
            return false
        }
        statusDetail = "Vérification du serveur parent…"
        let health = await NotesParentalHTTP.request(method: "GET", base: base, path: "/health", timeout: 12)
        if let err = health.error {
            setError("Serveur parent injoignable : \(err)")
            return false
        }
        guard health.status == 200 else {
            setError("Cette adresse ne répond pas comme un serveur Note's (HTTP \(health.status)).")
            return false
        }
        let res = await NotesParentalHTTP.request(method: "POST", base: base, path: "/api/parent/setup", adminToken: token, body: body, timeout: 20)
        if let err = res.error {
            setError("Serveur parent injoignable : \(err)")
            return false
        }
        if res.status == 401 || res.status == 403 {
            setError("Code d'accès du serveur refusé.")
            return false
        }
        guard res.status == 200 else {
            setError("Impossible de configurer le serveur parent (HTTP \(res.status)).")
            return false
        }
        UserDefaults.standard.set("parent", forKey: Self.defaultsRole)
        UserDefaults.standard.set(base.absoluteString, forKey: Self.defaultsURL)
        Self.keychainSave(newPassword, account: Self.keychainPassword)
        Self.keychainSave(token, account: Self.keychainAdmin)
        role = "parent"
        serverURL = base.absoluteString
        specialPassword = newPassword
        lastError = nil
        statusDetail = "Serveur parent configuré"
        await requestNotifications()
        await syncOnce()
        return true
    }

    func regenerateParentPassword() async -> Bool {
        guard role == "parent", let base = NotesParentalHTTP.normalizedBase(serverURL) else {
            setError("Configure d'abord le serveur parent.")
            return false
        }
        let admin = Self.keychainLoad(Self.keychainAdmin)
        guard admin.count >= 16 else {
            setError("Code d'accès du serveur manquant : déconnecte puis reconfigure le serveur parent.")
            return false
        }
        let newPassword = Self.makeSpecialPassword()
        guard let body = try? JSONSerialization.data(withJSONObject: ["password": newPassword]) else { return false }
        statusDetail = "Création du nouveau mot de passe spécial…"
        let res = await NotesParentalHTTP.request(method: "POST", base: base, path: "/api/parent/setup", adminToken: admin, body: body, timeout: 20)
        if let err = res.error {
            setError("Serveur parent injoignable : \(err)")
            return false
        }
        if res.status == 401 || res.status == 403 {
            setError("Code d'accès du serveur refusé.")
            return false
        }
        guard res.status == 200 else {
            setError("Impossible de changer le mot de passe spécial (HTTP \(res.status)).")
            return false
        }
        Self.keychainSave(newPassword, account: Self.keychainPassword)
        specialPassword = newPassword
        lastError = nil
        statusDetail = "Nouveau mot de passe spécial créé"
        await syncOnce()
        return true
    }

    func connectChild(url: String, password: String) async -> Bool {
        guard let base = NotesParentalHTTP.normalizedBase(url) else {
            setError("Adresse du serveur parent invalide. Exemple : https://sync.exemple.com")
            return false
        }
        let pwd = password.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidSpecialPassword(pwd) else {
            setError("Mot de passe spécial invalide (12 caractères minimum : lettres, chiffres, tirets).")
            return false
        }
        statusDetail = "Vérification du serveur parent…"
        let health = await NotesParentalHTTP.request(method: "GET", base: base, path: "/health", timeout: 12)
        if let err = health.error {
            setError("Serveur parent injoignable : \(err)")
            return false
        }
        guard health.status == 200 else {
            setError("Cette adresse ne répond pas comme un serveur Note's (HTTP \(health.status)).")
            return false
        }
        let res = await NotesParentalHTTP.request(method: "GET", base: base, path: "/api/parent/state", password: pwd, timeout: 20)
        if let err = res.error {
            setError("Serveur parent injoignable : \(err)")
            return false
        }
        if res.status == 404 {
            setError("Le serveur parent n'a pas encore de mot de passe spécial. Configure-le d'abord dans l'onglet « Je suis parent » sur le téléphone parent.")
            return false
        }
        if res.status == 401 || res.status == 403 {
            setError("Mot de passe spécial refusé.")
            return false
        }
        if res.status == 429 {
            setError("Trop d'essais. Réessaie dans quelques minutes.")
            return false
        }
        guard res.status == 200, let data = res.data,
              (try? JSONDecoder().decode(NotesParentalStateEnvelope.self, from: data)) != nil else {
            setError("Réponse du serveur parent invalide (HTTP \(res.status)).")
            return false
        }
        UserDefaults.standard.set("child", forKey: Self.defaultsRole)
        UserDefaults.standard.set(base.absoluteString, forKey: Self.defaultsURL)
        Self.keychainSave(pwd, account: Self.keychainPassword)
        role = "child"
        serverURL = base.absoluteString
        specialPassword = pwd
        localState = NotesParentalLocalState()
        alerts = []
        unseenAlerts = 0
        persistLocal()
        lastError = nil
        statusDetail = "Connecté au serveur parent"
        await syncOnce()
        return lastError == nil
    }

    func disconnect() {
        scheduleTask?.cancel()
        needsResync = false
        UserDefaults.standard.removeObject(forKey: Self.defaultsRole)
        UserDefaults.standard.removeObject(forKey: Self.defaultsURL)
        Self.keychainDelete(Self.keychainPassword)
        if role == "parent" {
            Self.keychainDelete(Self.keychainAdmin)
        }
        role = nil
        serverURL = ""
        specialPassword = ""
        cloudDoc = nil
        lastError = nil
        lastSyncDate = nil
        statusDetail = ""
        localState = NotesParentalLocalState()
        alerts = []
        unseenAlerts = 0
        persistLocal()
    }

    func markAlertsRead() {
        if unseenAlerts != 0 { unseenAlerts = 0 }
    }

    // MARK: Actions du parent

    func approveRequest(_ request: NotesParentalCloudRequest, minutes: Int? = nil) {
        let granted = max(1, minutes ?? request.requestedMinutes)
        Task { await decideRequest(request, approve: true, minutes: granted) }
    }

    func refuseRequest(_ request: NotesParentalCloudRequest) {
        Task { await decideRequest(request, approve: false, minutes: 0) }
    }

    func sendAction(kind: String, minutes: Int = 0) {
        Task { await pushParentAction(kind: kind, minutes: minutes) }
    }

    private func decideRequest(_ request: NotesParentalCloudRequest, approve: Bool, minutes: Int) async {
        guard role == "parent", isConfigured, let base = NotesParentalHTTP.normalizedBase(serverURL) else { return }
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        let get = await NotesParentalHTTP.request(method: "GET", base: base, path: "/api/parent/state", password: specialPassword)
        if let err = get.error {
            setError("Serveur parent injoignable : \(err)")
            return
        }
        guard get.status == 200, let data = get.data,
              let env = try? JSONDecoder().decode(NotesParentalStateEnvelope.self, from: data) else {
            setError("Impossible de lire l'état du serveur parent (HTTP \(get.status)).")
            return
        }
        var doc = env.state ?? NotesParentalCloudDoc()
        let now = Date()
        func updated(_ r: NotesParentalCloudRequest) -> NotesParentalCloudRequest {
            guard r.id == request.id else { return r }
            var copy = r
            copy.status = approve ? "approved" : "refused"
            copy.decidedAt = now
            copy.grantedMinutes = approve ? minutes : nil
            return copy
        }
        if var child = doc.child {
            if let pending = child.pendingRequest { child.pendingRequest = updated(pending) }
            child.requests = child.requests.map(updated)
            doc.child = child
        }
        var action = NotesParentalCloudAction(date: now, kind: approve ? "approveRequest" : "refuseRequest", minutes: approve ? minutes : 0, requestID: request.id)
        action.id = UUID()
        doc.actions.append(action)
        trimActions(&doc)
        cloudDoc = doc
        let put = await putDoc(doc, base: base)
        if let put {
            setError(put)
            return
        }
        lastError = nil
        lastSyncDate = now
        statusDetail = "Connecté au serveur parent"
        await syncOnce()
    }

    private func pushParentAction(kind: String, minutes: Int) async {
        guard role == "parent", isConfigured, let base = NotesParentalHTTP.normalizedBase(serverURL) else { return }
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        let get = await NotesParentalHTTP.request(method: "GET", base: base, path: "/api/parent/state", password: specialPassword)
        if let err = get.error {
            setError("Serveur parent injoignable : \(err)")
            return
        }
        guard get.status == 200, let data = get.data,
              let env = try? JSONDecoder().decode(NotesParentalStateEnvelope.self, from: data) else {
            setError("Impossible de lire l'état du serveur parent (HTTP \(get.status)).")
            return
        }
        var doc = env.state ?? NotesParentalCloudDoc()
        let now = Date()
        var action = NotesParentalCloudAction(date: now, kind: kind, minutes: minutes)
        action.id = UUID()
        doc.actions.append(action)
        trimActions(&doc)
        cloudDoc = doc
        if let put = await putDoc(doc, base: base) {
            setError(put)
            return
        }
        lastError = nil
        lastSyncDate = now
        statusDetail = "Connecté au serveur parent"
        await syncOnce()
    }

    // MARK: Synchronisation

    func syncOnce() async {
        guard isConfigured, let base = NotesParentalHTTP.normalizedBase(serverURL), let currentRole = role else { return }
        if isSyncing {
            needsResync = true
            return
        }
        isSyncing = true
        await performSync(base: base, role: currentRole)
        isSyncing = false
        if needsResync {
            needsResync = false
            await syncOnce()
        }
    }

    private func performSync(base: URL, role currentRole: String) async {
        let get = await NotesParentalHTTP.request(method: "GET", base: base, path: "/api/parent/state", password: specialPassword)
        if let err = get.error {
            setError("Serveur parent injoignable : \(err)")
            return
        }
        switch get.status {
        case 200:
            break
        case 404:
            setError("Le serveur parent n'a pas encore de mot de passe spécial. Configure-le d'abord sur le téléphone parent.")
            return
        case 401, 403:
            setError("Mot de passe spécial refusé.")
            return
        case 429:
            setError("Trop d'essais. Réessaie dans quelques minutes.")
            return
        default:
            setError("Le serveur parent a répondu HTTP \(get.status).")
            return
        }
        guard let data = get.data,
              let env = try? JSONDecoder().decode(NotesParentalStateEnvelope.self, from: data) else {
            setError("Réponse du serveur parent invalide.")
            return
        }
        var doc = env.state ?? NotesParentalCloudDoc()
        var changed = false
        if currentRole == "parent" {
            changed = prepareParentDoc(&doc)
        } else {
            changed = prepareChildDoc(&doc)
        }
        cloudDoc = doc
        persistLocal()
        if changed {
            if let message = await putDoc(doc, base: base) {
                setError(message)
                return
            }
        }
        let now = Date()
        lastError = nil
        lastSyncDate = now
        statusDetail = "Connecté au serveur parent"
        cloudDoc = doc
    }

    private func putDoc(_ doc: NotesParentalCloudDoc, base: URL) async -> String? {
        guard let encoded = try? JSONEncoder().encode(doc) else { return "Impossible de préparer les données parentales." }
        let put = await NotesParentalHTTP.request(method: "PUT", base: base, path: "/api/parent/state", password: specialPassword, body: encoded)
        if let err = put.error { return "Envoi au serveur parent impossible : \(err)" }
        if put.status == 401 || put.status == 403 { return "Mot de passe spécial refusé." }
        if put.status == 413 { return "Données parentales trop volumineuses pour le serveur." }
        guard put.status == 200 else { return "Le serveur parent a refusé la mise à jour (HTTP \(put.status))." }
        return nil
    }

    private func prepareParentDoc(_ doc: inout NotesParentalCloudDoc) -> Bool {
        var changed = false
        if doc.version != 1 { doc.version = 1; changed = true }
        let snapshot = NotesParentalRulesSnapshot(state: NotesParentalControlManager.shared.state)
        if doc.rules != snapshot {
            doc.rules = snapshot
            doc.rulesUpdatedAt = Date().timeIntervalSince1970
            changed = true
        }
        guard let child = doc.child else { return changed }
        if let req = child.pendingRequest, req.status == "pending", localState.seenPendingRequestID != req.id {
            localState.seenPendingRequestID = req.id
            let app = req.appName.isEmpty ? "Note's" : req.appName
            let reason = req.reason.isEmpty ? "" : " — « \(req.reason) »"
            addParentAlert(
                title: "Demande de temps de \(child.deviceName)",
                body: "+\(req.requestedMinutes) min · \(app)\(reason)"
            )
            changed = true
        }
        let known = Set(localState.seenChildEventIDs)
        let newEvents = child.events.filter { !known.contains($0.id) }
        if !newEvents.isEmpty {
            var seen = localState.seenChildEventIDs
            for ev in newEvents.prefix(40) where !seen.contains(ev.id) { seen.append(ev.id) }
            localState.seenChildEventIDs = Array(seen.suffix(120))
            if localState.hasSeenChildReport {
                let interesting = newEvents.filter { $0.kind == "blocked" || $0.kind == "request" || $0.kind == "install" || $0.kind == "pin" }
                if let ev = interesting.first {
                    let extra = interesting.count > 1 ? " (+\(interesting.count - 1) autre(s))" : ""
                    let app = ev.appName.isEmpty ? "" : "\(ev.appName) · "
                    addParentAlert(title: "\(child.deviceName) : activité", body: app + ev.title + extra)
                }
            }
            changed = true
        }
        localState.hasSeenChildReport = true
        localState.lastChildSyncAt = child.lastSeen.timeIntervalSince1970
        return changed
    }

    private func prepareChildDoc(_ doc: inout NotesParentalCloudDoc) -> Bool {
        var changed = false
        let manager = NotesParentalControlManager.shared

        if let rules = doc.rules, doc.rulesUpdatedAt > localState.appliedRulesUpdatedAt {
            localState.appliedRulesUpdatedAt = doc.rulesUpdatedAt
            isApplyingRemote = true
            manager.applyRemoteRules(rules)
            isApplyingRemote = false
            changed = true
        }

        let known = Set(localState.appliedActionIDs)
        let pendingActions = doc.actions.filter { !known.contains($0.id) }.sorted { $0.date < $1.date }
        var applied: [UUID] = []
        for action in pendingActions {
            isApplyingRemote = true
            switch action.kind {
            case "approveRequest":
                if let rid = action.requestID, let pending = manager.state.pendingRequest, pending.id == rid {
                    let minutes = action.minutes > 0 ? action.minutes : pending.requestedMinutes
                    manager.approvePendingRequest(bonusMinutes: minutes)
                    markLocalRequest(id: rid, status: "approved", decidedAt: action.date, grantedMinutes: minutes)
                }
            case "refuseRequest":
                if let rid = action.requestID, let pending = manager.state.pendingRequest, pending.id == rid {
                    manager.refusePendingRequest()
                    markLocalRequest(id: rid, status: "refused", decidedAt: action.date, grantedMinutes: nil)
                }
            case "bonus":
                manager.grantBonus(minutes: max(1, action.minutes))
            case "pause":
                manager.pauseRules(hours: max(1, action.minutes))
            case "resume":
                manager.resumeRules()
            case "lock":
                manager.lockNow()
            case "resetUsage":
                manager.resetTodayUsage()
            default:
                break
            }
            isApplyingRemote = false
            applied.append(action.id)
            changed = true
        }
        if !applied.isEmpty {
            localState.appliedActionIDs.append(contentsOf: applied)
            if localState.appliedActionIDs.count > 200 {
                localState.appliedActionIDs = Array(localState.appliedActionIDs.suffix(200))
            }
        }

        // Statuts des demandes décidées par le parent (même sans action).
        if let child = doc.child {
            let remoteRequests = ([child.pendingRequest].compactMap { $0 }) + child.requests
            for remote in remoteRequests where remote.status != "pending" {
                if let idx = localState.requests.firstIndex(where: { $0.id == remote.id }),
                   localState.requests[idx].status == "pending" {
                    localState.requests[idx].status = remote.status
                    localState.requests[idx].decidedAt = remote.decidedAt
                    localState.requests[idx].grantedMinutes = remote.grantedMinutes
                    changed = true
                }
            }
        }

        // Demande en cours côté enfant.
        let pending = manager.state.pendingRequest
        var requests = localState.requests
        if let p = pending {
            if let idx = requests.firstIndex(where: { $0.id == p.id }) {
                if requests[idx].status != "pending" {
                    requests[idx].status = "pending"
                    requests[idx].decidedAt = nil
                    requests[idx].grantedMinutes = nil
                    changed = true
                }
            } else {
                requests.append(NotesParentalCloudRequest(
                    id: p.id, date: p.date, requestedMinutes: p.requestedMinutes,
                    appName: p.appName, reason: p.reason, status: "pending",
                    decidedAt: nil, grantedMinutes: nil
                ))
                changed = true
            }
        }
        let sortedRequests = Array(requests.sorted { $0.date > $1.date }.prefix(30))
        if sortedRequests != localState.requests {
            localState.requests = sortedRequests
            changed = true
        }

        let pendingCloud: NotesParentalCloudRequest? = pending.map { p in
            if let existing = localState.requests.first(where: { $0.id == p.id }) { return existing }
            return NotesParentalCloudRequest(
                id: p.id, date: p.date, requestedMinutes: p.requestedMinutes,
                appName: p.appName, reason: p.reason, status: "pending",
                decidedAt: nil, grantedMinutes: nil
            )
        }
        let cloudEvents: [NotesParentalCloudEvent] = manager.state.events.prefix(40).map {
            NotesParentalCloudEvent(id: $0.id, date: $0.date, kind: $0.kind, title: $0.title, appName: $0.appName)
        }
        let now = Date()
        let report = NotesParentalChildReport(
            deviceName: UIDevice.current.name,
            lastSeen: now,
            isEnabled: manager.state.isEnabled,
            rulesAppliedAt: localState.appliedRulesUpdatedAt,
            pendingRequest: pendingCloud,
            todayUsedSeconds: manager.todayUsedSeconds(),
            todayRemainingMinutes: manager.todayRemainingMinutes(),
            events: cloudEvents,
            requests: localState.requests
        )
        if var old = doc.child {
            old.lastSeen = report.lastSeen
            if old == report && !changed {
                // Cœur du rapport inchangé : simple signe de vie toutes les 90 s.
                let age = now.timeIntervalSince1970 - localState.lastChildSyncAt
                if age < 90 { return changed }
                doc.child = report
                localState.lastChildSyncAt = now.timeIntervalSince1970
                return true
            }
        }
        doc.child = report
        localState.lastChildSyncAt = now.timeIntervalSince1970
        return true
    }

    private func markLocalRequest(id: UUID, status: String, decidedAt: Date, grantedMinutes: Int?) {
        if let idx = localState.requests.firstIndex(where: { $0.id == id }) {
            localState.requests[idx].status = status
            localState.requests[idx].decidedAt = decidedAt
            localState.requests[idx].grantedMinutes = grantedMinutes
        }
    }

    private func trimActions(_ doc: inout NotesParentalCloudDoc) {
        if doc.actions.count > 80 {
            doc.actions = Array(doc.actions.suffix(80))
        }
    }

    private func addParentAlert(title: String, body: String) {
        let alert = NotesParentalInAppAlert(date: Date(), title: title, body: body)
        localState.alerts.insert(alert, at: 0)
        if localState.alerts.count > 30 {
            localState.alerts = Array(localState.alerts.prefix(30))
        }
        alerts = localState.alerts
        unseenAlerts += 1
        persistLocal()
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: "notes-parental-\(alert.id.uuidString)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    private func setError(_ message: String) {
        lastError = message
        statusDetail = message
    }

    private func requestNotifications() async {
        let center = UNUserNotificationCenter.current()
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
    }

    private func persistLocal() {
        if let data = try? JSONEncoder().encode(localState) {
            UserDefaults.standard.set(data, forKey: Self.defaultsLocal)
        }
    }

    // MARK: Mot de passe spécial

    static func makeSpecialPassword() -> String {
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        var chars: [String] = []
        for _ in 0..<20 {
            chars.append(String(alphabet.randomElement() ?? "A"))
        }
        var groups: [String] = []
        var i = 0
        while i < chars.count {
            let end = min(i + 4, chars.count)
            groups.append(chars[i..<end].joined())
            i = end
        }
        return groups.joined(separator: "-")
    }

    static func isValidSpecialPassword(_ value: String) -> Bool {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        return value.count >= 12 && value.count <= 128 && value.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    // MARK: Trousseau

    private static func keychainQuery(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account
        ]
    }

    private static func keychainLoad(_ account: String) -> String {
        var query = keychainQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8) else { return "" }
        return value
    }

    private static func keychainSave(_ value: String, account: String) {
        let query = keychainQuery(account)
        if value.isEmpty {
            SecItemDelete(query as CFDictionary)
            return
        }
        let data = Data(value.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    private static func keychainDelete(_ account: String) {
        SecItemDelete(keychainQuery(account) as CFDictionary)
    }
}
