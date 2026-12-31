//
//  NotesSyncBackup.swift
//  Note's
//
//  Sauvegarde automatique à chaque modification du dossier ou des données,
//  synchronisée uniquement par le serveur Note's (HTTP/HTTPS).
//
//  - À chaque changement (fichier ajouté, modifié ou supprimé dans Documents,
//    le dossier partagé entre les variantes Note's ou Application Support),
//    une copie locale incrémentale est mise à jour dans
//    « Documents/Sauvegardes/Synchronisation » (visible dans Fichiers).
//  - La sauvegarde passe par le serveur Note's (installé avec le guide en une
//    commande). Tant que le serveur n'est pas connecté, la sauvegarde est
//    grisée dans les réglages et aucun échange n'a lieu.
//  - La synchronisation iCloud par dossier partagé est retirée : tout passe
//    par le serveur Note's. Le code d'accès du serveur est gardé dans le
//    trousseau de l'iPhone (migré depuis les anciens réglages en clair).
//

import Combine
import Foundation
import Security
import SwiftUI
import UIKit

struct NotesSyncStamp: Codable, Equatable {
    var size: Int64
    var mtimeMs: Int64
}

private struct NotesSyncManifest: Codable {
    var version: Int = 1
    var updated: Double = 0
    var local: [String: NotesSyncStamp] = [:]
    var remote: [String: NotesSyncStamp] = [:]
}

enum NotesServerState: Equatable {
    case notConfigured
    case checking
    case connected
    case notAuthorized
    case unreachable

    var isConnected: Bool { self == .connected }
}

private struct NotesServerManifestResponse: Decodable {
    struct Stamp: Decodable {
        var size: Int64
        var mtimeMs: Int64
    }
    var files: [String: Stamp]
}

private struct NotesServerSyncOutcome {
    var pushed: Int = 0
    var pulled: Int = 0
    var deleted: Int = 0
    var conflicts: Int = 0
    var errors: Int = 0
    var lastError: String? = nil
    var pulledAny: Bool = false
    var connected: Bool = false
    var notAuthorized: Bool = false
    var authDetail: String = "Code d'accès refusé."
    var remoteFileCount: Int = 0
    var summary: String = "À jour"
}

private struct NotesHTTPResult {
    var status: Int
    var data: Data?
    var headers: [String: String]
    var error: String?
}

final class NotesAutoBackupManager: ObservableObject {
    static let shared = NotesAutoBackupManager()

    static let syncFolderName = "Synchronisation"
    static let externalSubfolderName = "Notes-Synchronisation"
    private static let externalManifestName = ".notes-sync-manifest.json"

    private static let keyEnabled = "notes.sync.autoBackupEnabled"
    private static let keyBookmark = "notes.sync.externalFolderBookmark"
    private static let keyFolderName = "notes.sync.externalFolderName"
    private static let keyLastSync = "notes.sync.lastSyncDate"
    private static let keyLastSummary = "notes.sync.lastSummary"
    private static let keyServerURL = "notes.server.url"
    private static let keyServerToken = "notes.server.token"
    private static let keyServerAutoSync = "notes.server.autoSync"
    private static let keyServerLastSync = "notes.server.lastSync"
    private static let keyServerLastSummary = "notes.server.lastSummary"
    private static let keychainService = "com.anonymousdev-1.notes.sync"
    private static let keychainAccount = "serverToken"

    // MARK: État publié (toujours mis à jour sur le fil principal)

    @Published var isEnabled: Bool
    @Published private(set) var isSyncing: Bool = false
    @Published private(set) var lastSyncDate: Date?
    @Published private(set) var lastSummary: String
    @Published private(set) var lastError: String?
    @Published private(set) var pendingChanges: Bool = false
    @Published private(set) var externalFolderName: String?
    @Published private(set) var progressText: String = ""
    @Published private(set) var totalPushed: Int = 0
    @Published private(set) var totalPulled: Int = 0
    @Published private(set) var lastScanFileCount: Int = 0
    @Published private(set) var lastSyncDuration: TimeInterval = 0

    // MARK: État publié du serveur

    @Published var serverURL: String
    @Published var serverToken: String
    @Published var serverAutoSync: Bool
    @Published private(set) var serverState: NotesServerState = .notConfigured
    @Published private(set) var serverStateDetail: String = ""
    @Published private(set) var serverLastSyncDate: Date?
    @Published private(set) var serverLastSummary: String = ""
    @Published private(set) var serverLastError: String?
    @Published private(set) var serverIsSyncing: Bool = false
    @Published private(set) var serverLastPushed: Int = 0
    @Published private(set) var serverLastPulled: Int = 0
    @Published private(set) var serverFileCount: Int = 0

    // MARK: Interne

    private let syncQueue = DispatchQueue(label: "notes.autobackup.sync", qos: .utility)
    private let serverStateLock = NSLock()
    private var serverConnectedCache = false
    private var forceServerRequested = false
    private let watchQueue = DispatchQueue(label: "notes.autobackup.watch", qos: .utility)
    private var watchSources: [DispatchSourceFileSystemObject] = []
    private var debounceWork: DispatchWorkItem?
    private var timer: Timer?
    private var isRunningSync = false
    private var needsResync = false
    private var lastKnownLocal: [String: NotesSyncStamp]? = nil
    private var lastErrorText: String? = nil

    private static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f
    }()

    private init() {
        let d = UserDefaults.standard
        if d.object(forKey: Self.keyEnabled) == nil {
            d.set(true, forKey: Self.keyEnabled)
        }
        isEnabled = d.object(forKey: Self.keyEnabled) as? Bool ?? true
        // La synchronisation iCloud par dossier partagé est retirée : on efface
        // l'ancien marqueur pour ne plus jamais accéder à ce dossier.
        d.removeObject(forKey: Self.keyBookmark)
        d.removeObject(forKey: Self.keyFolderName)
        externalFolderName = nil
        if let t = d.object(forKey: Self.keyLastSync) as? Double, t > 0 {
            lastSyncDate = Date(timeIntervalSince1970: t)
        }
        lastSummary = d.string(forKey: Self.keyLastSummary) ?? ""
        serverURL = d.string(forKey: Self.keyServerURL) ?? ""
        serverToken = Self.loadStoredServerToken(defaults: d)
        if d.object(forKey: Self.keyServerAutoSync) == nil {
            d.set(true, forKey: Self.keyServerAutoSync)
        }
        serverAutoSync = d.object(forKey: Self.keyServerAutoSync) as? Bool ?? true
        if let t = d.object(forKey: Self.keyServerLastSync) as? Double, t > 0 {
            serverLastSyncDate = Date(timeIntervalSince1970: t)
        }
        serverLastSummary = d.string(forKey: Self.keyServerLastSummary) ?? ""
        if !serverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            serverState = .checking
        }
    }

    // MARK: Chemins

    var localMirrorDir: URL {
        LCPath.docPath
            .appendingPathComponent(LCDataTransferEngine.backupFolderName, isDirectory: true)
            .appendingPathComponent(Self.syncFolderName, isDirectory: true)
    }

    var sharedMirrorDir: URL {
        LCPath.lcGroupDocPath
            .appendingPathComponent(LCDataTransferEngine.backupFolderName, isDirectory: true)
            .appendingPathComponent(Self.syncFolderName, isDirectory: true)
    }

    private var stateDir: URL {
        LCDataRoot.appSupportURL.appendingPathComponent("NotesSync", isDirectory: true)
    }

    private var enabledNow: Bool {
        UserDefaults.standard.object(forKey: Self.keyEnabled) as? Bool ?? true
    }

    private static var allPrefixes: [String] {
        LCDataRoot.all.map { $0.prefix }
    }

    // MARK: Cycle de vie

    func start() {
        startWatchers()
        startTimer()
        if isServerConfigured {
            // Connexion puis vérification du dossier de données à l'ouverture.
            checkServerConnection()
        } else {
            syncQueue.async { [weak self] in
                guard let self else { return }
                self.lastKnownLocal = Self.scanLocalRoots()
            }
        }
    }

    private func startTimer() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 45, repeats: true) { [weak self] _ in
            self?.checkForChanges()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .active:
            // À chaque ouverture de l'app : vérifie si le dossier de données est
            // à jour avec le serveur ; ne fait rien s'il l'est, sinon se met à jour.
            if isServerConfigured {
                if isServerConnectedCached() {
                    verifyServerUpToDate(reason: "ouverture")
                } else if serverState != .checking {
                    checkServerConnection()
                }
            }
        case .background:
            // En arrière-plan : n'envoie que s'il y a des modifications en attente.
            if enabledNow && isServerConnectedCached() && pendingChanges {
                syncNow()
            }
        default:
            break
        }
    }

    // MARK: API publique

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.keyEnabled)
        if enabled {
            noteDataChanged("activation de la sauvegarde automatique")
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.pendingChanges = false
            }
        }
    }

    /// Signale un changement de données (notes, réglages, apps…).
    func noteDataChanged(_ reason: String = "données") {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in self?.noteDataChanged(reason) }
            return
        }
        pendingChanges = true
        guard enabledNow, isServerConnectedCached() else { return }
        scheduleSync(reason: reason, delay: 4.0)
    }

    /// Synchronisation immédiate (bouton « Synchroniser maintenant »).
    /// Fonctionne dès que le serveur est configuré, même si la sauvegarde
    /// automatique est désactivée ou si la connexion n'est pas encore confirmée :
    /// la synchro teste le serveur, affiche l'erreur éventuelle et met l'état à jour.
    func syncNow() {
        guard isServerConfigured else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.debounceWork?.cancel()
            self.isSyncing = true
            self.progressText = "Synchronisation avec le serveur…"
        }
        syncQueue.async { [weak self] in
            guard let self else { return }
            self.forceServerRequested = true
            self.enqueueSync(reason: "manuel")
        }
    }

    // MARK: Serveur de synchronisation (HTTP/HTTPS)

    /// Vrai si une adresse de serveur et un code d'accès sont enregistrés.
    var isServerConfigured: Bool {
        Self.normalizedServerBase(serverURL) != nil
            && !serverToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Vrai seulement quand le serveur a répondu et accepté le code d'accès.
    var isServerConnected: Bool {
        serverState == .connected
    }

    /// Enregistre l'adresse et le code d'accès, puis teste la connexion.
    func saveServerConfig(url: String, token: String) {
        let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        serverURL = trimmedURL
        serverToken = trimmedToken
        UserDefaults.standard.set(trimmedURL, forKey: Self.keyServerURL)
        Self.saveServerToken(trimmedToken)
        UserDefaults.standard.removeObject(forKey: Self.keyServerToken)
        if trimmedURL.isEmpty {
            serverState = .notConfigured
            serverStateDetail = ""
            setServerConnectedCache(false)
            return
        }
        // La première connexion réussie déclenche immédiatement la sauvegarde
        // et la synchronisation (vérification puis envoi/réception des différences).
        pendingChanges = true
        checkServerConnection()
    }

    func setServerAutoSync(_ enabled: Bool) {
        serverAutoSync = enabled
        UserDefaults.standard.set(enabled, forKey: Self.keyServerAutoSync)
        if enabled {
            noteDataChanged("synchronisation serveur activée")
        }
    }

    /// Teste le serveur : /health puis /api/manifest avec le code d'accès.
    func checkServerConnection() {
        let rawURL = serverURL
        let token = serverToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let base = Self.normalizedServerBase(rawURL) else {
            DispatchQueue.main.async { [weak self] in
                self?.serverState = .notConfigured
                self?.serverStateDetail = ""
                self?.setServerConnectedCache(false)
            }
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.serverState = .checking
            self.serverStateDetail = "Vérification de la connexion…"
            self.setServerConnectedCache(false)
        }
        let normalized = base.absoluteString
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let health = self.serverHTTP(method: "GET", base: base, path: "/health", query: [], token: token, timeout: 10)
            if let error = health.error {
                self.finishServerCheck(.unreachable, detail: "Serveur injoignable : \(error)", normalized: nil)
                return
            }
            guard health.status == 200 else {
                self.finishServerCheck(.unreachable, detail: "Réponse inattendue du serveur (HTTP \(health.status)). Vérifie l'adresse.", normalized: nil)
                return
            }
            if let data = health.data,
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               (obj["ok"] as? Bool) == true {
                // Serveur Note's joignable.
            } else {
                self.finishServerCheck(.unreachable, detail: "Cette adresse ne répond pas comme un serveur Note's.", normalized: nil)
                return
            }
            let manifest = self.serverHTTP(method: "GET", base: base, path: "/api/manifest", query: [], token: token, timeout: 15)
            if let error = manifest.error {
                self.finishServerCheck(.unreachable, detail: "Serveur injoignable : \(error)", normalized: nil)
                return
            }
            switch manifest.status {
            case 200:
                self.finishServerCheck(.connected, detail: "Connecté", normalized: normalized)
            case 401, 403:
                let detail = token.isEmpty ? "Entre le code d'accès du serveur." : "Code d'accès refusé."
                self.finishServerCheck(.notAuthorized, detail: detail, normalized: nil)
            default:
                self.finishServerCheck(.unreachable, detail: "Le serveur a répondu HTTP \(manifest.status).", normalized: nil)
            }
        }
    }

    private func finishServerCheck(_ state: NotesServerState, detail: String, normalized: String?) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.serverState = state
            self.serverStateDetail = detail
            self.setServerConnectedCache(state == .connected)
            if let normalized, self.serverURL != normalized {
                self.serverURL = normalized
                UserDefaults.standard.set(normalized, forKey: Self.keyServerURL)
            }
            if state == .connected {
                // Première connexion : sauvegarde + synchro tout de suite.
                // Ouverture suivante : vérifie d'abord si le dossier est à jour.
                self.verifyServerUpToDate(reason: "connexion")
            }
        }
    }

    /// Vérifie le serveur sans rien transférer si le dossier local est déjà à jour.
    /// S'il manque quelque chose (première connexion, modification locale ou
    /// distante), lance la sauvegarde et la synchronisation des différences.
    func verifyServerUpToDate(reason: String = "ouverture") {
        guard enabledNow else { return }
        DispatchQueue.main.async { [weak self] in self?.debounceWork?.cancel() }
        syncQueue.async { [weak self] in
            guard let self, !self.isRunningSync, self.enabledNow else { return }
            let urlString = UserDefaults.standard.string(forKey: Self.keyServerURL) ?? ""
            let token = Self.storedServerToken()
            guard let base = Self.normalizedServerBase(urlString), !token.isEmpty else { return }
            let local = Self.scanLocalRoots()
            if self.isServerDataUpToDate(base: base, token: token, local: local) {
                self.lastKnownLocal = local
                self.lastErrorText = nil
                DispatchQueue.main.async { [weak self] in
                    self?.pendingChanges = false
                    self?.lastError = nil
                }
                _ = reason
                return
            }
            self.forceServerRequested = true
            self.enqueueSync(reason: reason)
        }
    }

    /// Compare le manifeste local, les fichiers locaux et le manifeste du serveur.
    /// Aucun fichier n'est envoyé ni reçu pendant cette vérification.
    private func isServerDataUpToDate(base: URL, token: String, local: [String: NotesSyncStamp]) -> Bool {
        let manifestURL = stateDir.appendingPathComponent("server-manifest.json")
        guard let manifest = loadManifest(manifestURL) else { return false }
        if manifest.local != local { return false }
        let res = serverHTTP(method: "GET", base: base, path: "/api/manifest", query: [], token: token, timeout: 30)
        if res.error != nil { return false }
        guard res.status == 200, let data = res.data,
              let decoded = try? JSONDecoder().decode(NotesServerManifestResponse.self, from: data) else { return false }
        var remote: [String: NotesSyncStamp] = [:]
        for (key, stamp) in decoded.files {
            if Self.isExcludedKey(key) { continue }
            guard Self.localURL(forKey: key) != nil else { continue }
            remote[key] = NotesSyncStamp(size: stamp.size, mtimeMs: stamp.mtimeMs)
        }
        if manifest.remote != remote { return false }
        return Set(local.keys) == Set(remote.keys) && Set(manifest.local.keys) == Set(manifest.remote.keys)
    }

    /// Synchronisation immédiate avec le serveur (bouton « Synchroniser avec le serveur »).
    /// Fonctionne dès que le serveur est configuré, même sans connexion confirmée.
    func syncServerNow() {
        guard isServerConfigured else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.debounceWork?.cancel()
            self.serverIsSyncing = true
        }
        syncQueue.async { [weak self] in
            guard let self else { return }
            self.forceServerRequested = true
            self.enqueueSync(reason: "serveur manuel")
        }
    }

    private func setServerConnectedCache(_ connected: Bool) {
        serverStateLock.lock()
        serverConnectedCache = connected
        serverStateLock.unlock()
    }

    private func isServerConnectedCached() -> Bool {
        serverStateLock.lock()
        defer { serverStateLock.unlock() }
        return serverConnectedCache
    }

    /// Normalise l'adresse du serveur : « sync.exemple.com » devient
    /// « https://sync.exemple.com » ; enlève les « / » de fin.
    static func normalizedServerBase(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if !s.contains("://") {
            s = "https://" + s
        }
        while s.hasSuffix("/") { s.removeLast() }
        guard let url = URL(string: s),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    // MARK: - Trousseau (code d'accès du serveur)

    private static func keychainQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount
        ]
    }

    /// Lit le code d'accès dans le trousseau ; migre une seule fois l'ancienne
    /// valeur stockée en clair dans les réglages.
    private static func loadStoredServerToken(defaults: UserDefaults) -> String {
        var query = keychainQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
           let data = item as? Data,
           let token = String(data: data, encoding: .utf8) {
            if defaults.object(forKey: keyServerToken) != nil {
                defaults.removeObject(forKey: keyServerToken)
            }
            return token
        }
        if let legacy = defaults.string(forKey: keyServerToken), !legacy.isEmpty {
            saveServerToken(legacy)
            defaults.removeObject(forKey: keyServerToken)
            return legacy
        }
        return ""
    }

    private static func saveServerToken(_ token: String) {
        let query = keychainQuery()
        if token.isEmpty {
            SecItemDelete(query as CFDictionary)
            return
        }
        let data = Data(token.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    /// Lecture du code d'accès depuis le trousseau (fil de synchronisation).
    private static func storedServerToken() -> String {
        var query = keychainQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let token = String(data: data, encoding: .utf8) else { return "" }
        return token
    }

    private func scheduleSync(reason: String, delay: TimeInterval) {
        guard enabledNow, isServerConnectedCached() else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.enabledNow, self.isServerConnectedCached() else { return }
            self.debounceWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.enqueueSync(reason: reason)
            }
            self.debounceWork = work
            self.syncQueue.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    /// Vérifie périodiquement si quelque chose a changé (filet de sécurité si un
    /// événement du système de fichiers n'a pas été reçu).
    func checkForChanges() {
        guard enabledNow, !isRunningSync else { return }
        syncQueue.async { [weak self] in
            guard let self, !self.isRunningSync, self.enabledNow else { return }
            let local = Self.scanLocalRoots()
            if let last = self.lastKnownLocal, last == local { return }
            if !self.isServerConnectedCached() {
                self.lastKnownLocal = local
                return
            }
            DispatchQueue.main.async { [weak self] in self?.pendingChanges = true }
            self.scheduleSync(reason: "surveillance", delay: 0.5)
        }
    }

    // MARK: Dossier partagé externe (iCloud Drive, Fichiers…)

    @discardableResult
    func setExternalFolder(_ url: URL) -> Bool {
        // Refuse un dossier situé dans les dossiers de Note's lui-même (sinon
        // la copie se synchroniserait elle-même en boucle).
        let target = url.standardizedFileURL.path
        for root in [LCPath.docPath, LCPath.lcGroupDocPath] {
            let base = root.standardizedFileURL.path
            if target == base || target.hasPrefix(base + "/") { return false }
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = LCUtils.bookmark(for: url) else { return false }
        UserDefaults.standard.set(data, forKey: Self.keyBookmark)
        UserDefaults.standard.set(url.lastPathComponent, forKey: Self.keyFolderName)
        DispatchQueue.main.async { [weak self] in
            self?.externalFolderName = url.lastPathComponent
        }
        noteDataChanged("dossier partagé choisi")
        return true
    }

    func clearExternalFolder() {
        UserDefaults.standard.removeObject(forKey: Self.keyBookmark)
        UserDefaults.standard.removeObject(forKey: Self.keyFolderName)
        DispatchQueue.main.async { [weak self] in
            self?.externalFolderName = nil
        }
    }

    private func resolveExternalFolder() -> (url: URL, scoped: Bool)? {
        guard let data = UserDefaults.standard.data(forKey: Self.keyBookmark) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data,
                                 options: URL.BookmarkResolutionOptions(rawValue: 1 << 10),
                                 relativeTo: nil,
                                 bookmarkDataIsStale: &stale) else { return nil }
        let scoped = url.startAccessingSecurityScopedResource()
        if stale, let fresh = LCUtils.bookmark(for: url) {
            UserDefaults.standard.set(fresh, forKey: Self.keyBookmark)
        }
        return (url, scoped)
    }

    // MARK: Surveillance du système de fichiers

    private func startWatchers() {
        stopWatchers()
        var dirs: [URL] = [
            LCPath.docPath, LCPath.bundlePath, LCPath.dataPath, LCPath.appGroupPath,
            LCPath.tweakPath, LCDataRoot.appSupportURL
        ]
        if LCPath.lcGroupDocPath.standardizedFileURL != LCPath.docPath.standardizedFileURL {
            dirs += [
                LCPath.lcGroupDocPath, LCPath.lcGroupBundlePath, LCPath.lcGroupDataPath,
                LCPath.lcGroupTweakPath
            ]
        }
        let fm = FileManager.default
        var seen = Set<String>()
        for dir in dirs {
            let path = dir.standardizedFileURL.path
            if seen.contains(path) { continue }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { continue }
            seen.insert(path)
            let fd = open(path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .rename, .delete, .extend, .attrib],
                queue: watchQueue
            )
            source.setEventHandler { [weak self] in
                self?.checkForChanges()
            }
            source.setCancelHandler {
                close(fd)
            }
            source.resume()
            watchSources.append(source)
        }
    }

    private func stopWatchers() {
        for source in watchSources {
            source.cancel()
        }
        watchSources.removeAll()
    }

    // MARK: Moteur de synchronisation

    private func enqueueSync(reason: String) {
        if isRunningSync {
            needsResync = true
            return
        }
        runSync(reason: reason)
    }

    private func runSync(reason: String) {
        let forceServer = forceServerRequested
        forceServerRequested = false
        let autoEnabled = enabledNow
        let serverReady = isServerConnectedCached()
        guard (autoEnabled && serverReady) || forceServer else {
            DispatchQueue.main.async { [weak self] in
                self?.isSyncing = false
                self?.serverIsSyncing = false
                self?.progressText = ""
            }
            return
        }
        isRunningSync = true
        let started = Date()
        lastErrorText = nil
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isSyncing = true
            self.progressText = forceServer ? "Synchronisation avec le serveur…" : "Copie des modifications…"
            self.lastError = nil
        }

        defer {
            isRunningSync = false
            if needsResync {
                needsResync = false
                if forceServerRequested {
                    // Une synchro manuelle a été demandée : on la relance sans
                    // dépendre de l'état de connexion en cache.
                    syncQueue.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                        self?.enqueueSync(reason: "suite")
                    }
                } else {
                    scheduleSync(reason: "suite", delay: 1.5)
                }
            }
        }

        let transferBusy = DispatchQueue.main.sync { LCDataTransferEngine.shared.busy }
        if transferBusy {
            if forceServer { forceServerRequested = true }
            needsResync = true
            DispatchQueue.main.async { [weak self] in
                self?.isSyncing = false
                self?.serverIsSyncing = false
                self?.progressText = ""
            }
            return
        }

        let fm = FileManager.default
        try? fm.createDirectory(at: localMirrorDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: stateDir, withIntermediateDirectories: true)

        let local = Self.scanLocalRoots()
        lastKnownLocal = local

        var pushed = 0
        var pulled = 0
        var deleted = 0
        var conflicts = 0
        var errors = 0
        var pulledAny = false

        if autoEnabled && serverReady {
        // 1. Copie locale toujours à jour (Documents/Sauvegardes/Synchronisation).
        do {
            let result = try syncMirror(
                destDir: localMirrorDir,
                manifestURL: stateDir.appendingPathComponent("mirror-manifest.json"),
                local: local
            )
            pushed += result.pushed
            deleted += result.deleted
        } catch {
            errors += 1
            lastErrorText = "Copie locale : \(error.localizedDescription)"
        }

        // 2. Copie dans le dossier partagé entre les variantes Note's.
        if sharedMirrorDir.standardizedFileURL != localMirrorDir.standardizedFileURL {
            do {
                let result = try syncMirror(
                    destDir: sharedMirrorDir,
                    manifestURL: stateDir.appendingPathComponent("shared-mirror-manifest.json"),
                    local: local
                )
                pushed += result.pushed
                deleted += result.deleted
            } catch {
                errors += 1
                lastErrorText = "Dossier partagé : \(error.localizedDescription)"
            }
        }

        // La synchronisation iCloud par dossier partagé est retirée :
        // tout passe uniquement par le serveur Note's ci-dessous.
        } // if autoEnabled && serverReady

        // 4. Serveur de synchronisation (si connecté et activé, ou demande manuelle).
        let serverURLString = UserDefaults.standard.string(forKey: Self.keyServerURL) ?? ""
        let serverToken = Self.storedServerToken()
        let serverAuto = UserDefaults.standard.object(forKey: Self.keyServerAutoSync) as? Bool ?? true
        let serverBase = Self.normalizedServerBase(serverURLString)
        var serverOutcome: NotesServerSyncOutcome? = nil
        let tryServer = serverBase != nil && !serverToken.isEmpty && (forceServer || (serverAuto && serverReady))
        if let serverBase, tryServer {
            DispatchQueue.main.async { [weak self] in
                self?.serverIsSyncing = true
            }
            let currentLocal = autoEnabled ? Self.scanLocalRoots() : local
            let outcome = performServerSync(base: serverBase, token: serverToken, local: currentLocal)
            serverOutcome = outcome
            pushed += outcome.pushed
            pulled += outcome.pulled
            deleted += outcome.deleted
            conflicts += outcome.conflicts
            errors += outcome.errors
            if outcome.pulledAny { pulledAny = true }
            if let err = outcome.lastError { lastErrorText = err }
        } else if forceServer {
            if serverBase == nil {
                lastErrorText = "Serveur : adresse du serveur invalide."
            } else {
                lastErrorText = "Serveur : code d'accès manquant."
            }
        }

        // Les fichiers récupérés d'un autre appareil sont recopiés dans les copies locales.
        if pulledAny && autoEnabled {
            let refreshed = Self.scanLocalRoots()
            lastKnownLocal = refreshed
            if let result = try? syncMirror(
                destDir: localMirrorDir,
                manifestURL: stateDir.appendingPathComponent("mirror-manifest.json"),
                local: refreshed
            ) {
                pushed += result.pushed
                deleted += result.deleted
            }
            if sharedMirrorDir.standardizedFileURL != localMirrorDir.standardizedFileURL,
               let result = try? syncMirror(
                destDir: sharedMirrorDir,
                manifestURL: stateDir.appendingPathComponent("shared-mirror-manifest.json"),
                local: refreshed
               ) {
                pushed += result.pushed
                deleted += result.deleted
            }
        }

        let end = Date()
        let duration = end.timeIntervalSince(started)
        var parts: [String] = []
        if pushed > 0 { parts.append("\(pushed) fichier(s) copié(s)") }
        if pulled > 0 { parts.append("\(pulled) reçu(s)") }
        if deleted > 0 { parts.append("\(deleted) supprimé(s)") }
        if conflicts > 0 { parts.append("\(conflicts) conflit(s) conservé(s)") }
        if errors > 0 { parts.append("\(errors) erreur(s)") }
        if parts.isEmpty { parts.append("à jour") }
        let summary = parts.joined(separator: " · ")
        let errorText = lastErrorText
        let totalPushed = pushed
        let totalPulled = pulled
        let fileCount = lastKnownLocal?.count ?? local.count
        let serverOutcomeFinal = serverOutcome

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isSyncing = false
            self.progressText = ""
            self.pendingChanges = false
            self.lastSyncDate = end
            self.lastSummary = summary
            self.lastError = errorText
            self.totalPushed = totalPushed
            self.totalPulled = totalPulled
            self.lastScanFileCount = fileCount
            self.lastSyncDuration = duration
            UserDefaults.standard.set(end.timeIntervalSince1970, forKey: Self.keyLastSync)
            UserDefaults.standard.set(summary, forKey: Self.keyLastSummary)
            if let outcome = serverOutcomeFinal {
                self.serverIsSyncing = false
                if outcome.notAuthorized {
                    self.serverState = .notAuthorized
                    self.serverStateDetail = outcome.authDetail
                    self.setServerConnectedCache(false)
                } else if outcome.connected {
                    self.serverState = .connected
                    self.serverStateDetail = "Connecté"
                    self.setServerConnectedCache(true)
                } else {
                    self.serverState = .unreachable
                    self.serverStateDetail = outcome.lastError ?? "Serveur injoignable."
                    self.setServerConnectedCache(false)
                }
                self.serverLastSyncDate = end
                self.serverLastSummary = outcome.summary
                self.serverLastError = outcome.lastError
                self.serverLastPushed = outcome.pushed
                self.serverLastPulled = outcome.pulled
                self.serverFileCount = outcome.remoteFileCount
                UserDefaults.standard.set(end.timeIntervalSince1970, forKey: Self.keyServerLastSync)
                UserDefaults.standard.set(outcome.summary, forKey: Self.keyServerLastSummary)
            } else if self.serverIsSyncing {
                self.serverIsSyncing = false
            }
            if totalPulled > 0 {
                NotificationCenter.default.post(name: Notification.Name("NotesSyncDidPullFiles"), object: nil)
            }
        }
        _ = reason
    }

    // MARK: Serveur de synchronisation — échanges HTTP

    private func performServerSync(base: URL, token: String, local: [String: NotesSyncStamp]) -> NotesServerSyncOutcome {
        var out = NotesServerSyncOutcome()
        let fm = FileManager.default
        let manifestURL = stateDir.appendingPathComponent("server-manifest.json")
        let manifest = loadManifest(manifestURL) ?? NotesSyncManifest()

        let res = serverHTTP(method: "GET", base: base, path: "/api/manifest", query: [], token: token, timeout: 30)
        if let error = res.error {
            out.lastError = "Serveur : \(error)"
            out.errors += 1
            return out
        }
        if res.status == 401 || res.status == 403 {
            out.notAuthorized = true
            out.lastError = token.isEmpty ? "Serveur : code d'accès manquant." : "Serveur : code d'accès refusé."
            out.authDetail = token.isEmpty ? "Entre le code d'accès du serveur." : "Code d'accès refusé."
            out.errors += 1
            return out
        }
        guard res.status == 200, let data = res.data,
              let decoded = try? JSONDecoder().decode(NotesServerManifestResponse.self, from: data) else {
            out.lastError = "Serveur : réponse invalide (HTTP \(res.status))."
            out.errors += 1
            return out
        }
        out.connected = true
        var remote: [String: NotesSyncStamp] = [:]
        for (key, stamp) in decoded.files {
            if Self.isExcludedKey(key) { continue }
            guard Self.localURL(forKey: key) != nil else { continue }
            remote[key] = NotesSyncStamp(size: stamp.size, mtimeMs: stamp.mtimeMs)
        }
        out.remoteFileCount = remote.count

        var newLocal: [String: NotesSyncStamp] = [:]
        var newRemote: [String: NotesSyncStamp] = [:]
        var firstError: String? = nil
        func noteError(_ message: String) {
            out.errors += 1
            if firstError == nil { firstError = message }
        }

        let keys = Set(local.keys).union(remote.keys).union(manifest.local.keys).union(manifest.remote.keys)
        for key in keys.sorted() {
            if Self.isExcludedKey(key) { continue }
            let l = local[key]
            let r = remote[key]
            let ml = manifest.local[key]
            let mr = manifest.remote[key]
            let localChanged = l != ml
            let remoteChanged = r != mr
            if l == nil && r == nil { continue }

            // Présent localement, absent du serveur.
            if let l, r == nil {
                if ml != nil, !localChanged, ml == l {
                    // Supprimé sur le serveur : on supprime localement.
                    if let url = Self.localURL(forKey: key), fm.fileExists(atPath: url.path) {
                        do {
                            try fm.removeItem(at: url)
                            out.deleted += 1
                        } catch {
                            noteError("Serveur : suppression impossible (\(key)).")
                        }
                    }
                } else {
                    guard let source = Self.localURL(forKey: key), fm.fileExists(atPath: source.path) else { continue }
                    if serverUploadFile(base: base, token: token, key: key, from: source, stamp: l) {
                        out.pushed += 1
                        newLocal[key] = l
                        newRemote[key] = l
                    } else {
                        noteError("Serveur : envoi impossible (\(key)).")
                        if let ml { newLocal[key] = ml }
                        if let mr { newRemote[key] = mr }
                    }
                }
                continue
            }

            // Absent localement, présent sur le serveur.
            if l == nil, let r {
                if mr != nil, !remoteChanged, mr == r {
                    // Supprimé localement : on supprime sur le serveur.
                    if serverDeleteFile(base: base, token: token, key: key) {
                        out.deleted += 1
                    } else {
                        noteError("Serveur : suppression impossible (\(key)).")
                    }
                } else {
                    guard let dest = Self.localURL(forKey: key) else { continue }
                    let (ok, stamp) = serverDownloadFile(base: base, token: token, key: key, to: dest)
                    if ok {
                        out.pulled += 1
                        out.pulledAny = true
                        newLocal[key] = stamp ?? r
                        newRemote[key] = r
                    } else {
                        noteError("Serveur : réception impossible (\(key)).")
                        if let ml { newLocal[key] = ml }
                        if let mr { newRemote[key] = mr }
                    }
                }
                continue
            }

            guard let l, let r else { continue }
            if l == r {
                newLocal[key] = l
                newRemote[key] = r
                continue
            }

            if !localChanged && remoteChanged {
                // Modifié sur un autre appareil : on récupère.
                guard let dest = Self.localURL(forKey: key) else { continue }
                let (ok, stamp) = serverDownloadFile(base: base, token: token, key: key, to: dest)
                if ok {
                    out.pulled += 1
                    out.pulledAny = true
                    newLocal[key] = stamp ?? r
                    newRemote[key] = r
                } else {
                    noteError("Serveur : réception impossible (\(key)).")
                    if let ml { newLocal[key] = ml }
                    if let mr { newRemote[key] = mr }
                }
            } else if localChanged && !remoteChanged {
                // Modifié ici : on envoie.
                guard let source = Self.localURL(forKey: key), fm.fileExists(atPath: source.path) else { continue }
                if serverUploadFile(base: base, token: token, key: key, from: source, stamp: l) {
                    out.pushed += 1
                    newLocal[key] = l
                    newRemote[key] = l
                } else {
                    noteError("Serveur : envoi impossible (\(key)).")
                    if let ml { newLocal[key] = ml }
                    if let mr { newRemote[key] = mr }
                }
            } else if !localChanged && !remoteChanged {
                // Même fichier des deux côtés avec un horodatage légèrement différent :
                // on aligne la copie locale sur le serveur.
                if let dest = Self.localURL(forKey: key) {
                    let (ok, stamp) = serverDownloadFile(base: base, token: token, key: key, to: dest)
                    if ok {
                        newLocal[key] = stamp ?? r
                        newRemote[key] = r
                        continue
                    }
                }
                newLocal[key] = l
                newRemote[key] = r
            } else {
                // Modifié des deux côtés : la version la plus récente gagne,
                // l'autre est conservée dans un fichier « conflit » local.
                let conflictKey = Self.conflictKey(for: key)
                guard let conflictURL = Self.localURL(forKey: conflictKey) else { continue }
                if l.mtimeMs >= r.mtimeMs {
                    guard let source = Self.localURL(forKey: key), fm.fileExists(atPath: source.path) else { continue }
                    let (saved, _) = serverDownloadFile(base: base, token: token, key: key, to: conflictURL)
                    if saved, serverUploadFile(base: base, token: token, key: key, from: source, stamp: l) {
                        out.conflicts += 1
                        out.pushed += 1
                        newLocal[key] = l
                        newRemote[key] = l
                    } else {
                        noteError("Serveur : conflit non résolu (\(key)).")
                        if let ml { newLocal[key] = ml }
                        if let mr { newRemote[key] = mr }
                    }
                } else {
                    guard let localSource = Self.localURL(forKey: key) else { continue }
                    let copied = (try? Self.copyFile(from: localSource, to: conflictURL)) != nil
                    guard let dest = Self.localURL(forKey: key) else { continue }
                    let (ok, stamp) = serverDownloadFile(base: base, token: token, key: key, to: dest)
                    if copied && ok {
                        out.conflicts += 1
                        out.pulled += 1
                        out.pulledAny = true
                        newLocal[key] = stamp ?? r
                        newRemote[key] = r
                    } else {
                        noteError("Serveur : conflit non résolu (\(key)).")
                        if let ml { newLocal[key] = ml }
                        if let mr { newRemote[key] = mr }
                    }
                }
            }
        }

        let outManifest = NotesSyncManifest(
            version: 1,
            updated: Date().timeIntervalSince1970,
            local: newLocal,
            remote: newRemote
        )
        saveManifest(outManifest, to: manifestURL)
        out.lastError = firstError

        var parts: [String] = []
        if out.pushed > 0 { parts.append("\(out.pushed) envoyé(s)") }
        if out.pulled > 0 { parts.append("\(out.pulled) reçu(s)") }
        if out.deleted > 0 { parts.append("\(out.deleted) supprimé(s)") }
        if out.conflicts > 0 { parts.append("\(out.conflicts) conflit(s) conservé(s)") }
        if out.errors > 0 { parts.append("\(out.errors) erreur(s)") }
        out.summary = parts.isEmpty ? "À jour" : parts.joined(separator: " · ")
        return out
    }

    private func serverHTTP(
        method: String,
        base: URL,
        path: String,
        query: [URLQueryItem],
        token: String,
        uploadFile: URL? = nil,
        downloadTo: URL? = nil,
        headers extraHeaders: [String: String] = [:],
        timeout: TimeInterval = 60
    ) -> NotesHTTPResult {
        guard var comps = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            return NotesHTTPResult(status: 0, data: nil, headers: [:], error: "adresse invalide")
        }
        let basePath = comps.path
        comps.path = (basePath == "/" ? "" : basePath) + path
        if !query.isEmpty { comps.queryItems = query }
        guard let url = comps.url else {
            return NotesHTTPResult(status: 0, data: nil, headers: [:], error: "adresse invalide")
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Notes/\(NotesVersion.short)", forHTTPHeaderField: "User-Agent")
        for (name, value) in extraHeaders {
            request.setValue(value, forHTTPHeaderField: name)
        }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = max(timeout, 600)
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let session = URLSession(configuration: config)
        let semaphore = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var status = 0
        var responseHeaders: [String: String] = [:]
        var data: Data? = nil
        var errorText: String? = nil

        func handle(_ response: URLResponse?, _ error: Error?) {
            lock.lock()
            defer { lock.unlock() }
            if let error {
                errorText = Self.friendlyURLSessionError(error)
            }
            if let http = response as? HTTPURLResponse {
                status = http.statusCode
                var headers: [String: String] = [:]
                for (k, v) in http.allHeaderFields {
                    if let ks = k as? String, let vs = v as? String {
                        headers[ks.lowercased()] = vs
                    }
                }
                responseHeaders = headers
            }
            semaphore.signal()
        }

        let task: URLSessionTask
        if let uploadFile {
            task = session.uploadTask(with: request, fromFile: uploadFile) { _, response, error in
                handle(response, error)
            }
        } else if let downloadTo {
            task = session.downloadTask(with: request) { tempURL, response, error in
                var errorToReport = error
                if errorToReport == nil, let tempURL {
                    let fm = FileManager.default
                    do {
                        try fm.createDirectory(at: downloadTo.deletingLastPathComponent(), withIntermediateDirectories: true)
                        if fm.fileExists(atPath: downloadTo.path) {
                            try fm.removeItem(at: downloadTo)
                        }
                        try fm.moveItem(at: tempURL, to: downloadTo)
                    } catch {
                        errorToReport = error
                    }
                }
                handle(response, errorToReport)
            }
        } else {
            task = session.dataTask(with: request) { d, response, error in
                lock.lock()
                data = d
                lock.unlock()
                handle(response, error)
            }
        }
        task.resume()
        if semaphore.wait(timeout: .now() + (timeout + 20.0)) == .timedOut {
            task.cancel()
            session.invalidateAndCancel()
            return NotesHTTPResult(status: 0, data: nil, headers: [:], error: "délai dépassé")
        }
        session.finishTasksAndInvalidate()
        lock.lock()
        defer { lock.unlock() }
        return NotesHTTPResult(status: status, data: data, headers: responseHeaders, error: errorText)
    }

    private func serverUploadFile(base: URL, token: String, key: String, from source: URL, stamp: NotesSyncStamp) -> Bool {
        let res = serverHTTP(
            method: "PUT", base: base, path: "/api/file",
            query: [URLQueryItem(name: "path", value: key)],
            token: token, uploadFile: source,
            headers: ["X-Notes-Mtime": String(stamp.mtimeMs)],
            timeout: 300
        )
        return res.error == nil && res.status == 200
    }

    private func serverDownloadFile(base: URL, token: String, key: String, to dest: URL) -> (ok: Bool, stamp: NotesSyncStamp?) {
        let tmp = URL(fileURLWithPath: dest.path + ".notes-server-part")
        try? FileManager.default.removeItem(at: tmp)
        let res = serverHTTP(
            method: "GET", base: base, path: "/api/file",
            query: [URLQueryItem(name: "path", value: key)],
            token: token, downloadTo: tmp, timeout: 300
        )
        guard res.error == nil, res.status == 200, FileManager.default.fileExists(atPath: tmp.path) else {
            try? FileManager.default.removeItem(at: tmp)
            return (false, nil)
        }
        let fm = FileManager.default
        if let raw = res.headers["x-notes-mtime"], let ms = Int64(raw) {
            let date = Date(timeIntervalSince1970: Double(ms) / 1000.0)
            try? fm.setAttributes([.modificationDate: date], ofItemAtPath: tmp.path)
        }
        do {
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: dest.path) {
                try fm.removeItem(at: dest)
            }
            try fm.moveItem(at: tmp, to: dest)
            return (true, Self.stamp(of: dest))
        } catch {
            try? fm.removeItem(at: tmp)
            return (false, nil)
        }
    }

    private func serverDeleteFile(base: URL, token: String, key: String) -> Bool {
        let res = serverHTTP(
            method: "DELETE", base: base, path: "/api/file",
            query: [URLQueryItem(name: "path", value: key)],
            token: token, timeout: 30
        )
        return res.error == nil && (res.status == 200 || res.status == 204 || res.status == 404)
    }

    private static func friendlyURLSessionError(_ error: Error) -> String {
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

    // MARK: Copie locale (miroir à sens unique)

    private func syncMirror(destDir: URL, manifestURL: URL, local: [String: NotesSyncStamp]) throws -> (pushed: Int, deleted: Int) {
        let fm = FileManager.default
        try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
        let existing = Self.scanTree(rootDir: destDir, prefixes: Self.allPrefixes)
        var pushed = 0
        var deleted = 0
        var remoteManifest: [String: NotesSyncStamp] = [:]

        for (key, stamp) in local {
            if let current = existing[key], current == stamp {
                remoteManifest[key] = current
                continue
            }
            guard let source = Self.localURL(forKey: key) else { continue }
            let dest = destDir.appendingPathComponent(key)
            do {
                try Self.copyFile(from: source, to: dest)
                pushed += 1
                remoteManifest[key] = Self.stamp(of: dest) ?? stamp
            } catch {
                if let old = existing[key] { remoteManifest[key] = old }
            }
        }

        for (key, _) in existing where local[key] == nil {
            let dest = destDir.appendingPathComponent(key)
            try? fm.removeItem(at: dest)
            deleted += 1
        }

        let manifest = NotesSyncManifest(
            version: 1,
            updated: Date().timeIntervalSince1970,
            local: local,
            remote: remoteManifest
        )
        saveManifest(manifest, to: manifestURL)
        return (pushed, deleted)
    }

    // MARK: Synchronisation à deux sens avec le dossier partagé externe

    private func syncExternal(destRoot: URL, local: [String: NotesSyncStamp]) throws -> (pushed: Int, pulled: Int, deleted: Int, conflicts: Int, errors: Int, lastError: String?) {
        let fm = FileManager.default
        try fm.createDirectory(at: destRoot, withIntermediateDirectories: true)
        let manifestURL = destRoot.appendingPathComponent(Self.externalManifestName)
        let manifest = loadManifest(manifestURL) ?? NotesSyncManifest()
        let remote = Self.scanTree(rootDir: destRoot, prefixes: Self.allPrefixes)

        var newLocal: [String: NotesSyncStamp] = [:]
        var newRemote: [String: NotesSyncStamp] = [:]
        var pushed = 0
        var pulled = 0
        var deleted = 0
        var conflicts = 0
        var errors = 0
        var errorText: String? = nil

        let keys = Set(local.keys)
            .union(remote.keys)
            .union(manifest.local.keys)
            .union(manifest.remote.keys)

        for key in keys.sorted() {
            if Self.isExcludedKey(key) { continue }
            let l = local[key]
            let r = remote[key]
            let ml = manifest.local[key]
            let mr = manifest.remote[key]
            let localChanged = l != ml
            let remoteChanged = r != mr

            if l == nil && r == nil { continue }

            // Présent localement, absent du dossier partagé.
            if let l, r == nil {
                if ml != nil, !localChanged, ml == l {
                    // Supprimé de l'autre côté : on supprime localement.
                    if let url = Self.localURL(forKey: key) {
                        try? fm.removeItem(at: url)
                        deleted += 1
                    }
                } else {
                    guard let source = Self.localURL(forKey: key) else { continue }
                    let dest = destRoot.appendingPathComponent(key)
                    do {
                        try Self.copyFile(from: source, to: dest)
                        pushed += 1
                        newLocal[key] = l
                        newRemote[key] = Self.stamp(of: dest) ?? l
                    } catch {
                        errors += 1
                        errorText = Self.friendly(error)
                        if let ml { newLocal[key] = ml }
                        if let mr { newRemote[key] = mr }
                    }
                }
                continue
            }

            // Absent localement, présent dans le dossier partagé.
            if l == nil, let r {
                if mr != nil, !remoteChanged, mr == r {
                    // Supprimé localement : on supprime dans le dossier partagé.
                    let dest = destRoot.appendingPathComponent(key)
                    try? fm.removeItem(at: dest)
                    deleted += 1
                } else {
                    guard let dest = Self.localURL(forKey: key) else { continue }
                    let source = destRoot.appendingPathComponent(key)
                    do {
                        try Self.copyFile(from: source, to: dest)
                        pulled += 1
                        newLocal[key] = Self.stamp(of: dest) ?? r
                        newRemote[key] = r
                    } catch {
                        errors += 1
                        errorText = Self.friendly(error)
                        if let ml { newLocal[key] = ml }
                        if let mr { newRemote[key] = mr }
                    }
                }
                continue
            }

            guard let l, let r else { continue }

            if l == r {
                newLocal[key] = l
                newRemote[key] = r
                continue
            }

            if !localChanged && remoteChanged {
                // Modifié sur un autre appareil : on récupère.
                guard let dest = Self.localURL(forKey: key) else { continue }
                let source = destRoot.appendingPathComponent(key)
                do {
                    try Self.copyFile(from: source, to: dest)
                    pulled += 1
                    newLocal[key] = Self.stamp(of: dest) ?? r
                    newRemote[key] = r
                } catch {
                    errors += 1
                    errorText = Self.friendly(error)
                    if let ml { newLocal[key] = ml }
                    if let mr { newRemote[key] = mr }
                }
            } else if localChanged && !remoteChanged {
                // Modifié ici : on envoie.
                guard let source = Self.localURL(forKey: key) else { continue }
                let dest = destRoot.appendingPathComponent(key)
                do {
                    try Self.copyFile(from: source, to: dest)
                    pushed += 1
                    newLocal[key] = l
                    newRemote[key] = Self.stamp(of: dest) ?? l
                } catch {
                    errors += 1
                    errorText = Self.friendly(error)
                    if let ml { newLocal[key] = ml }
                    if let mr { newRemote[key] = mr }
                }
            } else {
                // Modifié des deux côtés : la version la plus récente gagne,
                // l'autre est conservée dans un fichier « conflit ».
                if l.mtimeMs >= r.mtimeMs {
                    guard let source = Self.localURL(forKey: key) else { continue }
                    let dest = destRoot.appendingPathComponent(key)
                    let remoteSource = destRoot.appendingPathComponent(key)
                    let conflictLocal = Self.localURL(forKey: Self.conflictKey(for: key)) ?? Self.localURL(forKey: key)!
                    do {
                        try Self.copyFile(from: remoteSource, to: conflictLocal)
                        try Self.copyFile(from: source, to: dest)
                        conflicts += 1
                        pushed += 1
                        newLocal[key] = l
                        newRemote[key] = Self.stamp(of: dest) ?? l
                    } catch {
                        errors += 1
                        errorText = Self.friendly(error)
                        if let ml { newLocal[key] = ml }
                        if let mr { newRemote[key] = mr }
                    }
                } else {
                    guard let dest = Self.localURL(forKey: key) else { continue }
                    let source = destRoot.appendingPathComponent(key)
                    let localSource = Self.localURL(forKey: key)!
                    let conflictRemote = destRoot.appendingPathComponent(Self.conflictKey(for: key))
                    do {
                        try Self.copyFile(from: localSource, to: conflictRemote)
                        try Self.copyFile(from: source, to: dest)
                        conflicts += 1
                        pulled += 1
                        newLocal[key] = Self.stamp(of: dest) ?? r
                        newRemote[key] = r
                    } catch {
                        errors += 1
                        errorText = Self.friendly(error)
                        if let ml { newLocal[key] = ml }
                        if let mr { newRemote[key] = mr }
                    }
                }
            }
        }

        let out = NotesSyncManifest(
            version: 1,
            updated: Date().timeIntervalSince1970,
            local: newLocal,
            remote: newRemote
        )
        saveManifest(out, to: manifestURL)
        return (pushed, pulled, deleted, conflicts, errors, errorText)
    }

    // MARK: Manifestes

    private func loadManifest(_ url: URL) -> NotesSyncManifest? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(NotesSyncManifest.self, from: data)
    }

    private func saveManifest(_ manifest: NotesSyncManifest, to url: URL) {
        guard let data = try? JSONEncoder().encode(manifest) else { return }
        try? data.write(to: url, options: [.atomic])
    }

    // MARK: Parcours des fichiers

    private static func stamp(of url: URL) -> NotesSyncStamp? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let size = values.fileSize else { return nil }
        let mtime = values.contentModificationDate ?? Date.distantPast
        return NotesSyncStamp(size: Int64(size), mtimeMs: Int64((mtime.timeIntervalSince1970 * 1000).rounded()))
    }

    private static func isExcludedRelative(_ rel: String, prefix: String) -> Bool {
        if LCDataRoot.isExcluded(rel) { return true }
        let comps = (rel as NSString).pathComponents
        if comps.contains(where: { $0.hasSuffix(".notes-sync-part") || $0.hasSuffix(".notes-part") }) { return true }
        if prefix == "AppSupport", let first = comps.first, first == "NotesSync" { return true }
        return false
    }

    private static func isExcludedKey(_ key: String) -> Bool {
        for prefix in allPrefixes {
            if key == prefix { return true }
            if key.hasPrefix(prefix + "/") {
                let rel = String(key.dropFirst(prefix.count + 1))
                return isExcludedRelative(rel, prefix: prefix)
            }
        }
        return true
    }

    private static func scanLocalRoots() -> [String: NotesSyncStamp] {
        var result: [String: NotesSyncStamp] = [:]
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        for root in LCDataRoot.all {
            let base = root.url
            guard let enumerator = fm.enumerator(at: base, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true }) else { continue }
            while true {
                let done = autoreleasepool { () -> Bool in
                    guard let any = enumerator.nextObject() else { return true }
                    guard let url = any as? URL else { return false }
                    let values = try? url.resourceValues(forKeys: Set(keys))
                    let isLink = values?.isSymbolicLink == true
                    let isDir = (values?.isDirectory == true) && !isLink
                    guard let rel = LCDataRoot.relativePath(of: url, under: base), !rel.isEmpty else { return false }
                    if isExcludedRelative(rel, prefix: root.prefix) {
                        if isDir { enumerator.skipDescendants() }
                        return false
                    }
                    if isLink || isDir { return false }
                    guard let size = values?.fileSize else { return false }
                    let mtime = values?.contentModificationDate ?? Date.distantPast
                    let key = root.prefix + "/" + rel
                    result[key] = NotesSyncStamp(size: Int64(size), mtimeMs: Int64((mtime.timeIntervalSince1970 * 1000).rounded()))
                    return false
                }
                if done { break }
            }
        }
        return result
    }

    private static func scanTree(rootDir: URL, prefixes: [String]) -> [String: NotesSyncStamp] {
        var result: [String: NotesSyncStamp] = [:]
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        for prefix in prefixes {
            let base = rootDir.appendingPathComponent(prefix, isDirectory: true)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: base.path, isDirectory: &isDir), isDir.boolValue else { continue }
            guard let enumerator = fm.enumerator(at: base, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true }) else { continue }
            while true {
                let done = autoreleasepool { () -> Bool in
                    guard let any = enumerator.nextObject() else { return true }
                    guard let url = any as? URL else { return false }
                    let values = try? url.resourceValues(forKeys: Set(keys))
                    let isLink = values?.isSymbolicLink == true
                    let isDir = (values?.isDirectory == true) && !isLink
                    guard let rel = LCDataRoot.relativePath(of: url, under: base), !rel.isEmpty else { return false }
                    if isExcludedRelative(rel, prefix: prefix) {
                        if isDir { enumerator.skipDescendants() }
                        return false
                    }
                    if isLink || isDir { return false }
                    guard let size = values?.fileSize else { return false }
                    let mtime = values?.contentModificationDate ?? Date.distantPast
                    let key = prefix + "/" + rel
                    result[key] = NotesSyncStamp(size: Int64(size), mtimeMs: Int64((mtime.timeIntervalSince1970 * 1000).rounded()))
                    return false
                }
                if done { break }
            }
        }
        return result
    }

    /// URL locale correspondant à une clé « Documents/… », « Group/Documents/… » ou « AppSupport/… ».
    private static func localURL(forKey key: String) -> URL? {
        // Trier par préfixe le plus long d'abord (Group/Documents avant Documents).
        let roots = LCDataRoot.all.sorted { $0.prefix.count > $1.prefix.count }
        for root in roots {
            let prefix = root.prefix + "/"
            guard key.hasPrefix(prefix) else { continue }
            let rel = String(key.dropFirst(prefix.count))
            if rel.isEmpty { return nil }
            let comps = rel.split(separator: "/", omittingEmptySubsequences: false)
            if comps.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) { return nil }
            return root.url.appendingPathComponent(rel)
        }
        return nil
    }

    private static func conflictKey(for key: String) -> String {
        let ns = key as NSString
        let ext = ns.pathExtension
        let dir = ns.deletingLastPathComponent
        let base = ns.deletingPathExtension
        let stamp = stampFormatter.string(from: Date())
        let name = ext.isEmpty ? "\(base) (conflit \(stamp))" : "\(base) (conflit \(stamp)).\(ext)"
        return dir.isEmpty ? name : (dir as NSString).appendingPathComponent(name)
    }

    private static func friendly(_ error: Error) -> String {
        let ns = error as NSError
        if ns.domain == NSPOSIXErrorDomain && ns.code == Int(ENOSPC) {
            return "Espace de stockage plein."
        }
        if ns.domain == NSCocoaErrorDomain && ns.code == 640 {
            return "Espace de stockage plein."
        }
        return error.localizedDescription
    }

    // MARK: Copie de fichier (mémoire constante, écriture atomique)

    private static func copyFile(from source: URL, to destination: URL) throws {
        let fm = FileManager.default
        let parent = destination.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let tmpPath = destination.path + ".notes-sync-part"
        try? fm.removeItem(atPath: tmpPath)

        let inFD = open(source.path, O_RDONLY)
        guard inFD >= 0 else {
            let code = errno
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code),
                          userInfo: [NSLocalizedDescriptionKey: String(cString: strerror(code))])
        }
        defer { close(inFD) }

        let outFD = open(tmpPath, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        guard outFD >= 0 else {
            let code = errno
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code),
                          userInfo: [NSLocalizedDescriptionKey: String(cString: strerror(code))])
        }
        var outOpen = true
        var failure: Error?
        let chunk = 1024 * 1024
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: chunk, alignment: MemoryLayout<UInt8>.alignment)
        defer {
            buffer.deallocate()
            if outOpen { close(outFD) }
            try? fm.removeItem(atPath: tmpPath)
        }
        while true {
            let n = read(inFD, buffer, chunk)
            if n < 0 {
                if errno == EINTR { continue }
                let code = errno
                failure = NSError(domain: NSPOSIXErrorDomain, code: Int(code),
                                  userInfo: [NSLocalizedDescriptionKey: String(cString: strerror(code))])
                break
            }
            if n == 0 { break }
            var written = 0
            while written < n {
                let w = write(outFD, buffer + written, n - written)
                if w < 0 {
                    if errno == EINTR { continue }
                    let code = errno
                    failure = NSError(domain: NSPOSIXErrorDomain, code: Int(code),
                                      userInfo: [NSLocalizedDescriptionKey: String(cString: strerror(code))])
                    break
                }
                written += w
            }
            if failure != nil { break }
        }
        if failure == nil && close(outFD) != 0 {
            let code = errno
            failure = NSError(domain: NSPOSIXErrorDomain, code: Int(code),
                              userInfo: [NSLocalizedDescriptionKey: String(cString: strerror(code))])
        }
        outOpen = false
        if let failure { throw failure }

        if let attrs = try? fm.attributesOfItem(atPath: source.path),
           let modified = attrs[.modificationDate] as? Date {
            try? fm.setAttributes([.modificationDate: modified], ofItemAtPath: tmpPath)
        }

        if fm.fileExists(atPath: destination.path) {
            if let attrs = try? fm.attributesOfItem(atPath: destination.path),
               let perms = attrs[.posixPermissions] as? NSNumber {
                try? fm.setAttributes([.posixPermissions: NSNumber(value: perms.uint32Value | 0o200)],
                                      ofItemAtPath: destination.path)
            }
            try fm.removeItem(at: destination)
        }
        try fm.moveItem(atPath: tmpPath, toPath: destination.path)
    }
}
