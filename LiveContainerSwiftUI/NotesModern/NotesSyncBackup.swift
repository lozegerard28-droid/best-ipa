//
//  NotesSyncBackup.swift
//  Note's
//
//  Sauvegarde automatique à chaque modification du dossier ou des données,
//  avec synchronisation partagée entre plusieurs appareils.
//
//  - À chaque changement (fichier ajouté, modifié ou supprimé dans Documents,
//    le dossier partagé ou Application Support), une copie incrémentale est
//    mise à jour dans « Documents/Sauvegardes/Synchronisation » (visible dans
//    Fichiers) et dans le dossier partagé entre les variantes Note's.
//  - Si l'utilisateur choisit un dossier partagé (par exemple un dossier
//    iCloud Drive visible sur plusieurs appareils, ou un dossier Fichiers
//    synchronisé), les changements y sont envoyés et ceux venus des autres
//    appareils sont récupérés automatiquement (fusion à deux sens, la version
//    la plus récente gagne, les conflits sont conservés à côté).
//

import Combine
import Foundation
import SwiftUI
import UIKit

private struct NotesSyncStamp: Codable, Equatable {
    var size: Int64
    var mtimeMs: Int64
}

private struct NotesSyncManifest: Codable {
    var version: Int = 1
    var updated: Double = 0
    var local: [String: NotesSyncStamp] = [:]
    var remote: [String: NotesSyncStamp] = [:]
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

    // MARK: Interne

    private let syncQueue = DispatchQueue(label: "notes.autobackup.sync", qos: .utility)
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
        externalFolderName = d.string(forKey: Self.keyFolderName)
        if let t = d.object(forKey: Self.keyLastSync) as? Double, t > 0 {
            lastSyncDate = Date(timeIntervalSince1970: t)
        }
        lastSummary = d.string(forKey: Self.keyLastSummary) ?? ""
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
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            self?.noteDataChanged("démarrage")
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
            noteDataChanged("retour au premier plan")
            checkForChanges()
        case .background:
            if enabledNow {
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
        guard enabledNow else { return }
        scheduleSync(reason: reason, delay: 4.0)
    }

    /// Synchronisation immédiate (bouton « Synchroniser maintenant »).
    func syncNow() {
        guard enabledNow else { return }
        DispatchQueue.main.async { [weak self] in self?.debounceWork?.cancel() }
        syncQueue.async { [weak self] in
            self?.enqueueSync(reason: "manuel")
        }
    }

    private func scheduleSync(reason: String, delay: TimeInterval) {
        guard enabledNow else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.enabledNow else { return }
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
                self?.noteDataChanged("modification du dossier")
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
        guard enabledNow else {
            DispatchQueue.main.async { [weak self] in
                self?.isSyncing = false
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
            self.progressText = "Copie des modifications…"
            self.lastError = nil
        }

        defer {
            isRunningSync = false
            if needsResync {
                needsResync = false
                scheduleSync(reason: "suite", delay: 1.5)
            }
        }

        let transferBusy = DispatchQueue.main.sync { LCDataTransferEngine.shared.busy }
        if transferBusy {
            needsResync = true
            DispatchQueue.main.async { [weak self] in
                self?.isSyncing = false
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

        // 3. Dossier partagé externe (iCloud Drive / Fichiers) à deux sens.
        var pulledAny = false
        if let ext = resolveExternalFolder() {
            defer { if ext.scoped { ext.url.stopAccessingSecurityScopedResource() } }
            let destRoot = ext.url.appendingPathComponent(Self.externalSubfolderName, isDirectory: true)
            do {
                let result = try syncExternal(destRoot: destRoot, local: local)
                pushed += result.pushed
                pulled += result.pulled
                deleted += result.deleted
                conflicts += result.conflicts
                errors += result.errors
                pulledAny = result.pulled > 0 || result.deleted > 0
                if let err = result.lastError { lastErrorText = err }
            } catch {
                errors += 1
                lastErrorText = "Dossier partagé : \(error.localizedDescription)"
            }
        }

        // Les fichiers récupérés d'un autre appareil sont recopiés dans les copies locales.
        if pulledAny {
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
        let fileCount = local.count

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
            if totalPulled > 0 {
                NotificationCenter.default.post(name: Notification.Name("NotesSyncDidPullFiles"), object: nil)
            }
        }
        _ = reason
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
                        if let conf = Self.stamp(of: conflictLocal) {
                            newLocal[Self.conflictKey(for: key)] = conf
                        }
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
                        if let conf = Self.stamp(of: conflictRemote) {
                            newRemote[Self.conflictKey(for: key)] = conf
                        }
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
