//
//  LCDataTransfer.swift
//  LiveContainerSwiftUI
//
//  Export / Import of ALL app data (notes, guest apps, sandboxes, tweaks, settings)
//  into a single portable .zip archive, shared between the two bundles.
//
//  - Backups are saved automatically into Documents/Sauvegardes/ (visible in Files).
//  - Operations are resumable: if the app is killed or an error interrupts an
//    export/import, it CONTINUES where it stopped on the next launch (per-file
//    resume, not from scratch).
//

import SwiftUI
import UniformTypeIdentifiers
import Security
import UserNotifications

// MARK: - Racines de données (export, import, transfert direct)

/// Emplacement d'une racine de données sauvegardée / transférée. Les mêmes
/// racines servent à l'export .zip, à l'import et au transfert direct entre
/// instances : `prefix` est le chemin stocké dans l'archive.
enum LCDataRoot {
    case documents
    case groupDocuments
    case appSupport

    var prefix: String {
        switch self {
        case .documents: return "Documents"
        case .groupDocuments: return "Group/Documents"
        case .appSupport: return "AppSupport"
        }
    }

    static var appSupportURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? LCPath.docPath.appendingPathComponent("Library/Application Support", isDirectory: true)
    }

    var url: URL {
        switch self {
        case .documents: return LCPath.docPath
        case .groupDocuments: return LCPath.lcGroupDocPath
        case .appSupport: return Self.appSupportURL
        }
    }

    /// Racines réellement distinctes : Group/Documents est ignoré quand le
    /// dossier partagé n'existe pas (lcGroupDocPath == Documents).
    static var all: [LCDataRoot] {
        var roots: [LCDataRoot] = [.documents]
        if LCPath.lcGroupDocPath.standardizedFileURL != LCPath.docPath.standardizedFileURL {
            roots.append(.groupDocuments)
        }
        roots.append(.appSupport)
        return roots
    }

    /// Chemin relatif de `fileURL` sous `root`. NSDirectoryEnumerator peut
    /// renvoyer des chemins résolus (« /private/var/… ») alors que la racine
    /// est « /var/… » : l'ancien calcul par longueur donnait
    /// « ouments/… » et la sauvegarde partait dans le mauvais dossier.
    static func relativePath(of fileURL: URL, under root: URL) -> String? {
        let filePath = fileURL.path
        var bases = [root.path]
        let standardized = root.standardizedFileURL.path
        if !bases.contains(standardized) { bases.append(standardized) }
        let resolved = root.resolvingSymlinksInPath().path
        if !bases.contains(resolved) { bases.append(resolved) }
        for rawBase in bases {
            let base = rawBase.hasSuffix("/") ? String(rawBase.dropLast()) : rawBase
            if filePath == base { return "" }
            if filePath.hasPrefix(base + "/") { return String(filePath.dropFirst(base.count + 1)) }
        }
        let resolvedFile = fileURL.resolvingSymlinksInPath().path
        for rawBase in bases {
            let base = rawBase.hasSuffix("/") ? String(rawBase.dropLast()) : rawBase
            if resolvedFile == base { return "" }
            if resolvedFile.hasPrefix(base + "/") { return String(resolvedFile.dropFirst(base.count + 1)) }
        }
        return nil
    }

    /// Mêmes exclusions que l'export : caches / fichiers temporaires, corbeille
    /// et dossier des sauvegardes (pour ne pas sauvegarder une sauvegarde).
    static func isExcluded(_ rel: String) -> Bool {
        let components = (rel as NSString).pathComponents
        guard let first = components.first else { return false }
        if first == "Sauvegardes" || first == ".Trash" { return true }
        for component in components {
            if component == "Caches" || component == "tmp" || component == ".DS_Store" { return true }
        }
        return false
    }
}

/// Autre instance Note's / LiveContainer joignable sur cet iPhone : son
/// serveur local écoute sur 127.0.0.1 tant que l'app est ouverte (même en
/// arrière-plan, l'audio silencieux la garde éveillée).
struct LCLiveTransferInstance: Identifiable, Equatable {
    let variant: String
    let label: String
    let version: String
    let port: UInt16
    let canTransfer: Bool

    var id: String { "\(variant)-\(port)" }
}

/// Autorisation d'import direct entre instances signées par des Apple ID
/// différents : chaque Apple ID a son propre dossier de groupe, donc pas de
/// jeton commun. L'utilisateur approuve une fois l'autre instance dans CETTE
/// app (alerte « Autoriser l'import des données ? ») ; l'accord est mémorisé
/// ici pour ce client.
final class LCLiveTransferApproval: ObservableObject {
    static let shared = LCLiveTransferApproval()

    struct Request: Identifiable, Equatable {
        let clientID: String
        let label: String
        var id: String { clientID }
        var code: String { LCLiveTransferApproval.code(for: clientID) }
    }

    /// Demande en attente d'affichage (alerte dans l'interface).
    @Published var pending: Request?

    private static let approvedKey = "notes.liveTransfer.approvedClients"
    private let lock = NSLock()
    private var approved: Set<String>
    private var denied: Set<String> = []
    private var requested: Set<String> = []
    /// Demande reçue pendant que l'app est en arrière-plan : l'alerte n'est
    /// affichée qu'au retour au premier plan (sinon SwiftUI peut la perdre).
    private var queued: Request?

    private init() {
        approved = Set(UserDefaults.standard.stringArray(forKey: Self.approvedKey) ?? [])
        _ = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification,
                                                   object: nil, queue: .main) { [weak self] _ in
            self?.presentQueuedIfPossible()
        }
    }

    /// Code court (4 caractères) affiché dans l'alerte de cette instance et
    /// dans le message de l'import, pour vérifier que la demande correspond.
    static func code(for clientID: String) -> String {
        let suffix = String(clientID.suffix(4)).uppercased()
        return suffix.count == 4 ? suffix : "----"
    }

    /// Appelé depuis le serveur local (fil de fond), sans bloquer.
    func isApproved(_ clientID: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return approved.contains(clientID)
    }

    /// Appelé depuis le serveur local (fil de fond) quand une instance inconnue
    /// demande le transfert. Une seule demande affichée à la fois.
    func requestApproval(clientID: String, label: String) {
        lock.lock()
        let known = approved.contains(clientID) || denied.contains(clientID) || requested.contains(clientID)
        lock.unlock()
        if known { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let already = self.approved.contains(clientID) || self.denied.contains(clientID) || self.requested.contains(clientID)
            let busy = self.pending != nil || self.queued != nil
            var newlyQueued: Request?
            if !already && !busy {
                let request = Request(clientID: clientID, label: label)
                self.requested.insert(clientID)
                self.queued = request
                newlyQueued = request
            }
            self.lock.unlock()
            if let newlyQueued, UIApplication.shared.applicationState != .active {
                self.postNotification(for: newlyQueued)
            }
            self.presentQueuedIfPossible()
        }
    }

    /// Affiche la demande en attente dès que l'app est au premier plan.
    private func presentQueuedIfPossible() {
        guard pending == nil else { return }
        lock.lock()
        let request = queued
        if request != nil, UIApplication.shared.applicationState == .active { queued = nil }
        lock.unlock()
        guard let request, pending == nil else { return }
        pending = request
    }

    func approve(_ request: Request) {
        lock.lock()
        approved.insert(request.clientID)
        denied.remove(request.clientID)
        let list = Array(approved)
        lock.unlock()
        UserDefaults.standard.set(list, forKey: Self.approvedKey)
        if pending?.clientID == request.clientID { pending = nil }
        presentQueuedIfPossible()
    }

    func deny(_ request: Request) {
        lock.lock()
        approved.remove(request.clientID)
        denied.insert(request.clientID)
        lock.unlock()
        if pending?.clientID == request.clientID { pending = nil }
        presentQueuedIfPossible()
    }

    /// Bannière si les notifications sont déjà autorisées (sinon ignoré) :
    /// prévient pendant que l'utilisateur est dans l'autre Note's.
    private func postNotification(for request: Request) {
        let content = UNMutableNotificationContent()
        content.title = "Note's : demande d'import"
        content.body = "\(request.label) veut importer toutes tes données. Ouvre Note's et autorise l'import (code \(request.code))."
        content.sound = .default
        let notification = UNNotificationRequest(identifier: "notes.liveTransfer.pairing", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(notification, withCompletionHandler: nil)
    }
}

// MARK: - Journal de diagnostic (import/export)

/// Appends short lines to `Documents/Sauvegardes/journal.txt`.
/// A hard crash (jetsam, segfault) leaves the last line written here, with the
/// memory footprint, so the next report tells exactly which phase/entry failed.
enum LCDataTransferJournal {
    private static let maxBytes = 512 * 1024
    private static let lock = NSLock()

    static var fileURL: URL {
        LCPath.docPath
            .appendingPathComponent(LCDataTransferEngine.backupFolderName, isDirectory: true)
            .appendingPathComponent("journal.txt")
    }

    /// Starts a fresh journal for a new manual operation and points the
    /// libarchive tracer at the same file.
    static func reset(_ reason: String) {
        LCSetTraceFile(fileURL.path)
        let fm = FileManager.default
        try? fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let header = String(format: "%.3f [%.0f Mo] === %@ — Note's %@/%@ ===\n",
                            Date().timeIntervalSince1970, LCProcessFootprintMB(), reason,
                            NotesVersion.short, NotesVersion.build)
        lock.lock()
        defer { lock.unlock() }
        let fd = open(fileURL.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        guard fd >= 0 else { return }
        writeAll(fd, header)
        close(fd)
    }

    static func log(_ message: String) {
        append(String(format: "%.3f [%.0f Mo] %@\n",
                      Date().timeIntervalSince1970, LCProcessFootprintMB(), message))
    }

    /// Called from the uncaught-exception handler too: never assumes the journal exists.
    static func append(_ line: String) {
        lock.lock()
        defer { lock.unlock() }
        let fm = FileManager.default
        try? fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let path = fileURL.path
        if let attrs = try? fm.attributesOfItem(atPath: path),
           let size = attrs[.size] as? NSNumber, size.intValue > maxBytes {
            return
        }
        let fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0o644)
        guard fd >= 0 else { return }
        writeAll(fd, line)
        close(fd)
    }

    private static func writeAll(_ fd: Int32, _ text: String) {
        var bytes = Array(text.utf8)
        guard !bytes.isEmpty else { return }
        _ = bytes.withUnsafeMutableBytes { raw -> Int in
            guard let base = raw.baseAddress else { return 0 }
            var offset = 0
            while offset < raw.count {
                let n = write(fd, base + offset, raw.count - offset)
                if n < 0 {
                    if errno == EINTR { continue }
                    break
                }
                offset += n
            }
            return offset
        }
    }
}

private func lcDataTransferExceptionHandler(_ exception: NSException) {
    let symbols = exception.callStackSymbols.prefix(14).joined(separator: " <- ")
    LCDataTransferJournal.append(String(format: "%.3f [%.0f Mo] EXCEPTION %@ : %@ — %@\n",
                                        Date().timeIntervalSince1970, LCProcessFootprintMB(),
                                        exception.name.rawValue, exception.reason ?? "-", symbols))
}

final class LCDataTransferEngine: ObservableObject {
    static let shared = LCDataTransferEngine()

    private init() {
        NSSetUncaughtExceptionHandler(lcDataTransferExceptionHandler)
    }

    static let backupFolderName = "Sauvegardes"
    private static let stateFileName = ".operation-state.plist"
    private static let stagingFileName = ".import-staging.zip"
    private static let extractDirName = ".import-extract"
    private static let exportStateFileName = ".export-progress.plist"
    private static let importStateFileName = ".import-progress.plist"

    @Published var busy = false
    @Published var operationLabel = ""
    @Published var progressFraction: Double?
    @Published var lastMessage: String?
    @Published var lastMessageIsError = false
    @Published var cancelRequested = false
    /// Message de l'alerte « Autorisation nécessaire » pendant l'attente de
    /// l'accord de l'autre instance (import entre deux Apple ID différents).
    @Published var approvalNotice: String?

    /// Set from the UI to ask the running operation to stop as soon as possible.
    private var cancelled = false
    private var liveProgress: Progress?
    private var pollTimer: Timer?

    func cancelOperation() {
        guard busy else { return }
        cancelled = true
        cancelRequested = true
        operationLabel += " — annulation…"
    }

    private var isCancelled: Bool { cancelled }

    var backupDir: URL {
        LCPath.docPath.appendingPathComponent(Self.backupFolderName, isDirectory: true)
    }
    /// Folder shared with the other Note's / LiveContainer variant (same App Group):
    /// exports are mirrored here so the other app can import them directly.
    var sharedBackupDir: URL {
        LCPath.lcGroupDocPath.appendingPathComponent(Self.backupFolderName, isDirectory: true)
    }
    private var stateURL: URL { backupDir.appendingPathComponent(Self.stateFileName) }
    private var stagingURL: URL { backupDir.appendingPathComponent(Self.stagingFileName) }
    private var extractDirURL: URL { backupDir.appendingPathComponent(Self.extractDirName, isDirectory: true) }
    private var exportStateURL: URL { backupDir.appendingPathComponent(Self.exportStateFileName) }
    private var importStateURL: URL { backupDir.appendingPathComponent(Self.importStateFileName) }

    private enum StateKey {
        static let type = "type"          // "export" | "import"
        static let dest = "dest"          // output zip path
        static let started = "started"    // unix time
        static let copyDone = "copyDone"  // import: staging copy complete
        static let merged = "merged"      // import: archive prefixes already merged
        static let sourceVariant = "sourceVariant" // import direct : variante de l'autre instance
        static let sourcePort = "sourcePort"       // import direct : port de l'autre instance
    }

    // MARK: - Export

    func startExport() {
        // Fresh user action: drop leftovers from a previous interrupted operation
        // so old state/entry lists cannot mix with this one.
        clearOperationArtifacts()
        LCDataTransferJournal.reset("export")
        let dest = beginOperation(label: "Export", type: "export", dest: nil)
        runExport(dest: dest)
    }

    // MARK: - Import

    func startImport(from url: URL) {
        clearOperationArtifacts()
        LCDataTransferJournal.reset("import \(url.lastPathComponent)")
        beginOperation(label: "Import", type: "import", dest: nil)
        runImport(source: url, resuming: false)
    }

    /// Newest backup written by the other Note's / LiveContainer variant into
    /// the shared App Group folder, if any.
    func sharedImportCandidate() -> URL? {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: sharedBackupDir,
            includingPropertiesForKeys: [.contentModificationDateKey]
        ) else { return nil }
        return items
            .filter { $0.pathExtension.lowercased() == "zip" }
            .max { a, b in
                let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                return da < db
            }
    }

    func startImportFromShared() {
        guard let candidate = sharedImportCandidate() else { return }
        clearOperationArtifacts()
        LCDataTransferJournal.reset("import (autre app) \(candidate.lastPathComponent)")
        beginOperation(label: "Import (autre app)", type: "import", dest: nil)
        runImport(source: candidate, resuming: false)
    }

    // MARK: - Transfert direct entre instances (sans export .zip)

    /// Libellé lisible d'une variante (même découpage que le serveur local).
    static func liveVariantLabel(_ variant: String) -> String {
        switch variant {
        case "notes2": return "Note's 2"
        case "notes3": return "Note's 3"
        case "livecontainer": return "Note's (LiveContainer)"
        default: return "Note's"
        }
    }

    /// Jeton partagé entre les instances Note's / LiveContainer du même appareil
    /// (App Group). Généré au premier usage, identique dans toutes les copies.
    static func liveTransferToken() -> String {
        let key = "notes.liveTransfer.token"
        let defaults = LCUtils.appGroupUserDefault
        if let stored = defaults.string(forKey: key), stored.count >= 16 { return stored }
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let generated = bytes.map { String(format: "%02x", $0) }.joined()
        defaults.set(generated, forKey: key)
        return generated
    }

    /// Identifiant de CETTE installation pour l'import entre Apple ID
    /// différents (aucun App Group commun) : persisté dans UserDefaults.standard.
    static func liveClientID() -> String {
        let key = "notes.liveTransfer.clientID"
        let defaults = UserDefaults.standard
        if let stored = defaults.string(forKey: key), stored.count >= 16 { return stored }
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let generated = bytes.map { String(format: "%02x", $0) }.joined()
        defaults.set(generated, forKey: key)
        return generated
    }

    /// Code court (4 caractères) à vérifier dans les deux instances lors de
    /// l'autorisation d'un transfert entre Apple ID différents.
    static func livePairingCode(_ clientID: String) -> String {
        LCLiveTransferApproval.code(for: clientID)
    }

    /// Nom de cette instance envoyé à l'autre Note's pour la demande d'autorisation.
    static func liveInstanceLabel() -> String {
        let base = liveVariantLabel(AutomationServer.variantID)
        let version = AutomationServer.appVersionShort
        return version.isEmpty ? base : "\(base) (\(version))"
    }

    /// Variante, port et état de notre propre serveur local (lus sur le fil principal).
    private static func ownServerSnapshot() -> (variant: String, port: UInt16, running: Bool) {
        let read: () -> (variant: String, port: UInt16, running: Bool) = {
            (variant: AutomationServer.variantID, port: AutomationServer.shared.port, running: AutomationServer.shared.isRunning)
        }
        if Thread.isMainThread { return read() }
        return DispatchQueue.main.sync(execute: read)
    }

    /// Cherche les autres instances qui tournent sur cet iPhone : chaque
    /// variante écoute sur 127.0.0.1 (8201/8211/8221/8231, +0…7 si le port est
    /// pris). Toute réponse « Note's » valide est acceptée : même variante,
    /// bundle id re-signé ou autre Apple ID compris ; seule notre propre
    /// instance est écartée. À lancer sur un fil de fond (bloque jusqu'à ~1 s).
    static func discoverLiveInstances() -> [LCLiveTransferInstance] {
        let families: [(variant: String, base: UInt16)] = [
            ("notes", 8201), ("notes2", 8211), ("notes3", 8221), ("livecontainer", 8231)
        ]
        let own = ownServerSnapshot()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 0.7
        config.timeoutIntervalForResource = 1.0
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let session = URLSession(configuration: config)
        let group = DispatchGroup()
        let lock = NSLock()
        var found: [LCLiveTransferInstance] = []
        for family in families {
            for offset in 0..<8 {
                let port = family.base + UInt16(offset)
                guard let url = URL(string: "http://127.0.0.1:\(port)/health") else { continue }
                group.enter()
                session.dataTask(with: url) { data, _, _ in
                    defer { group.leave() }
                    guard let data,
                          let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                          (obj["ok"] as? Bool) == true,
                          (obj["app"] as? String) == "Note's",
                          let variant = obj["variant"] as? String,
                          (obj["server_port"] as? NSNumber)?.intValue == Int(port) else { return }
                    // Notre propre serveur (même variante, même port) : pas une autre instance.
                    if own.running, own.port == port, own.variant == variant { return }
                    let instance = LCLiveTransferInstance(variant: variant,
                                                          label: liveVariantLabel(variant),
                                                          version: obj["version"] as? String ?? "",
                                                          port: port,
                                                          canTransfer: (obj["transfer"] as? Bool) == true)
                    lock.lock()
                    if !found.contains(where: { $0.port == port }) { found.append(instance) }
                    lock.unlock()
                }.resume()
            }
        }
        _ = group.wait(timeout: .now() + 3.0)
        session.invalidateAndCancel()
        let order = families.map { $0.variant }
        return found.sorted {
            let a = order.firstIndex(of: $0.variant) ?? 99
            let b = order.firstIndex(of: $1.variant) ?? 99
            return a != b ? a < b : $0.port < $1.port
        }
    }

    /// Importe TOUTES les données d'une autre instance : son serveur local
    /// (déjà démarré avec l'app) sert le manifeste puis chaque fichier, écrit
    /// directement dans nos dossiers (sans archive intermédiaire).
    func startLiveImport(from instance: LCLiveTransferInstance) {
        clearOperationArtifacts()
        LCDataTransferJournal.reset("import direct \(instance.label) \(instance.version)")
        beginOperation(label: "Import direct (\(instance.label))", type: "importLive", dest: nil)
        updateOperationState {
            $0[StateKey.sourceVariant] = instance.variant
            $0[StateKey.sourcePort] = Int(instance.port)
        }
        runLiveImport(instance: instance)
    }

    /// Resume an interrupted operation (called at app launch and when the
    /// settings page appears).
    func resumeIfNeeded() {
        guard !busy else { return }
        let fm = FileManager.default
        guard fm.fileExists(atPath: stateURL.path) else { return }
        guard let state = NSDictionary(contentsOf: stateURL) as? [String: Any],
              let type = state[StateKey.type] as? String else {
            try? fm.removeItem(at: stateURL)
            return
        }
        // After 3 failed attempts, stop auto-resuming (the user was already
        // shown the error): avoid looping on a permanently broken operation.
        let attempts = (state["attempts"] as? NSNumber)?.intValue ?? 0
        LCSetTraceFile(LCDataTransferJournal.fileURL.path)
        LCDataTransferJournal.log("reprise auto \(type) — essai \(attempts + 1)")
        guard attempts < 3 else {
            LCDataTransferJournal.log("reprise auto abandonnée après 3 essais — nettoyage des fichiers temporaires")
            clearOperationArtifacts()
            return
        }
        let dest = state[StateKey.dest] as? String ?? ""

        if type == "export" {
            // The partial zip + export state are kept: the archiver appends
            // where the previous run stopped.
            let destURL = dest.isEmpty
                ? nil
                : URL(fileURLWithPath: dest)
            // Count this resume attempt BEFORE running: if the app is killed
            // again (jetsam, crash), the increment is already on disk and the
            // 3-attempt cap stops an auto-resume crash loop at launch.
            updateOperationState { $0["attempts"] = attempts + 1 }
            beginOperation(label: "Reprise — Export", type: "export", dest: destURL)
            runExport(dest: destURL ?? backupDir.appendingPathComponent("Notes-Sauvegarde-\(Self.backupStamp()).zip"))
        } else if type == "import" {
            let copyDone = (state[StateKey.copyDone] as? Bool)
                ?? ((state[StateKey.copyDone] as? NSNumber)?.boolValue ?? false)
            guard fm.fileExists(atPath: stagingURL.path), copyDone else {
                // Killed during the initial copy: the source file picker URL is
                // gone, so this one unfortunately cannot be resumed.
                LCDataTransferJournal.log("reprise import impossible : copie initiale interrompue — nettoyage")
                clearOperationArtifacts()
                return
            }
            updateOperationState { $0["attempts"] = attempts + 1 }
            beginOperation(label: "Reprise — Import", type: "import", dest: URL(fileURLWithPath: dest))
            runImport(source: stagingURL, resuming: true)
        } else if type == "importLive" {
            // Import direct : aucune copie temporaire à garder. On relance si
            // l'autre instance est encore joignable ; les fichiers déjà copiés
            // sont sautés par taille + date.
            let variant = state[StateKey.sourceVariant] as? String ?? ""
            let savedPort = (state[StateKey.sourcePort] as? NSNumber)?.intValue ?? 0
            clearOperationArtifacts()
            LCDataTransferJournal.log("reprise import direct (\(variant))")
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let found = Self.discoverLiveInstances().first(where: {
                    $0.canTransfer && $0.variant == variant && (savedPort == 0 || Int($0.port) == savedPort)
                })
                DispatchQueue.main.async {
                    guard let self, let found else {
                        LCDataTransferJournal.log("reprise import direct abandonnée : autre instance introuvable")
                        return
                    }
                    self.beginOperation(label: "Import direct (\(found.label))", type: "importLive", dest: nil)
                    self.updateOperationState {
                        $0[StateKey.sourceVariant] = variant
                        $0[StateKey.sourcePort] = Int(found.port)
                    }
                    self.runLiveImport(instance: found)
                }
            }
        }
    }

    // MARK: - Operation plumbing

    @discardableResult
    private func beginOperation(label: String, type: String, dest: URL?) -> URL {
        busy = true
        cancelled = false
        cancelRequested = false
        operationLabel = label
        progressFraction = 0
        lastMessage = nil
        approvalNotice = nil

        let fm = FileManager.default
        try? fm.createDirectory(at: backupDir, withIntermediateDirectories: true)

        let destURL = dest ?? backupDir.appendingPathComponent("Notes-Sauvegarde-\(Self.backupStamp()).zip")

        // Merge with the existing state so resume bookkeeping survives.
        var state = (NSDictionary(contentsOf: stateURL) as? [String: Any]) ?? [:]
        state[StateKey.type] = type
        state[StateKey.dest] = destURL.path
        state[StateKey.started] = Int(Date().timeIntervalSince1970)
        (state as NSDictionary).write(to: stateURL, atomically: true)

        startPolling()
        return destURL
    }

    private func updateOperationState(_ mutate: (inout [String: Any]) -> Void) {
        var state = (NSDictionary(contentsOf: stateURL) as? [String: Any]) ?? [:]
        mutate(&state)
        (state as NSDictionary).write(to: stateURL, atomically: true)
    }

    private func runExport(dest: URL) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let fm = FileManager.default
            var errorText: String?
            var mirrored = false
            do {
                try fm.createDirectory(at: self.backupDir, withIntermediateDirectories: true)
                // When the app group folder is unavailable, lcGroupDocPath is
                // the Documents folder itself: archiving it twice under two
                // prefixes doubled the backup (size, time and memory). Keep a
                // single source in that case.
                // Mêmes racines que l'import et le transfert direct : Documents,
                // dossier partagé entre variants (s'il existe) et Application
                // Support (notes locales, fonds d'écran, cartes, coffre…).
                let roots = LCDataRoot.all
                let sources = roots.map { $0.url }
                let prefixes = roots.map { $0.prefix }
                var total: Int64 = 0
                for source in sources {
                    total += Self.directorySize(source)
                }
                // Fail early with a clear message when the backup cannot fit.
                let free = Self.availableCapacity()
                let margin: UInt64 = 100 * 1024 * 1024
                let totalBytes = UInt64(max(total, 0))
                if free > 0, totalBytes + margin > free {
                    throw NSError(domain: "LCDataTransfer", code: 5,
                                  userInfo: [NSLocalizedDescriptionKey: "Espace libre insuffisant pour la sauvegarde : il faut environ \(Self.formatBytes(totalBytes)), il reste \(Self.formatBytes(free)). Libère de l'espace puis réessaie."])
                }
                LCDataTransferJournal.log("export: \(totalBytes) octets à archiver, \(Self.formatBytes(free)) libres")
                let progress = Progress(totalUnitCount: max(total, 1))
                DispatchQueue.main.async { self.liveProgress = progress }
                let rc = LCArchiveDirectoriesResumableCancellable(sources,
                                                                  prefixes,
                                                                  dest.path,
                                                                  self.exportStateURL.path,
                                                                  progress,
                                                                  nil,
                                                                  { self.isCancelled })
                if rc == 2 {
                    DispatchQueue.main.async {
                        self.finishOperation(success: false, outputPath: dest,
                                             successMessage: "", errorText: nil, wasCancelled: true)
                    }
                    return
                }
                LCDataTransferJournal.log("export: écriture code \(rc)")
                if rc != 0 {
                    errorText = "La création de la sauvegarde a échoué (espace libre insuffisant ou fichier illisible)."
                } else if self.sharedBackupDir.standardizedFileURL != self.backupDir.standardizedFileURL {
                    // Mirror the backup into the shared App Group folder so the
                    // other Note's / LiveContainer variant can import it directly.
                    // Skipped when the shared folder IS Documents (mirror == dest:
                    // the old code deleted the fresh backup before copying it
                    // onto itself, losing the export).
                    DispatchQueue.main.async { self.operationLabel = "Export — partage avec l'autre app" }
                    LCDataTransferJournal.log("export: partage avec l'autre app")
                    do {
                        try fm.createDirectory(at: self.sharedBackupDir, withIntermediateDirectories: true)
                        let mirror = self.sharedBackupDir.appendingPathComponent(dest.lastPathComponent)
                        if fm.fileExists(atPath: mirror.path) {
                            try fm.removeItem(at: mirror)
                        }
                        try fm.copyItem(at: dest, to: mirror)
                        mirrored = true
                    } catch {
                        // Non-fatal: the local backup is fine; only the direct
                        // import from the other app won't see this backup.
                    }
                }
            } catch {
                errorText = Self.friendlyMessage(for: error)
            }

            let sharedText = mirrored ? ", aussi partagée avec l'autre app" : ""
            DispatchQueue.main.async {
                self.finishOperation(success: errorText == nil,
                                     outputPath: dest,
                                     successMessage: "Sauvegarde enregistrée : \(dest.lastPathComponent) (dossier « \(Self.backupFolderName) »\(sharedText)).",
                                     errorText: errorText)
            }
        }
    }

    private func runImport(source: URL, resuming: Bool) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let fm = FileManager.default
            var errorText: String?
            var skippedFiles = 0
            let staging = self.stagingURL
            var scoped = false

            do {
                // ---- Phase 1: copy the picked file into the app's storage
                // (persistent, so the extract can resume after a kill).
                if !resuming {
                    scoped = source.startAccessingSecurityScopedResource()
                    if fm.fileExists(atPath: staging.path) {
                        try fm.removeItem(at: staging)
                    }
                    let resourceSize = Int64((try? source.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
                    let attrs = try? fm.attributesOfItem(atPath: source.path)
                    let attrSize = ((attrs?[.size]) as? NSNumber)?.int64Value ?? 0
                    let sourceSize = max(resourceSize, attrSize)

                    // Check free space first: copy + extraction need about the
                    // archive size plus its uncompressed size. Running out of
                    // space mid-copy used to abort the app (uncaught file error).
                    var uncompressed: UInt64 = 0
                    let sizeRc = LCArchiveUncompressedSize(source.path, &uncompressed)
                    let archiveBytes = UInt64(max(sourceSize, 0))
                    let extractedBytes = sizeRc == 0 ? uncompressed : archiveBytes
                    let needed = archiveBytes + extractedBytes
                    let free = Self.availableCapacity()
                    let margin: UInt64 = 100 * 1024 * 1024
                    if free > 0, needed + margin > free {
                        throw NSError(domain: "LCDataTransfer", code: 4,
                                      userInfo: [NSLocalizedDescriptionKey: "Espace libre insuffisant pour l'import : il faut environ \(Self.formatBytes(needed)) (copie + extraction), il reste \(Self.formatBytes(free)). Libère de l'espace puis réessaie."])
                    }

                    LCDataTransferJournal.log("import: archive \(sourceSize) octets, \(Self.formatBytes(extractedBytes)) à extraire, \(Self.formatBytes(free)) libres")
                    let copyProgress = Progress(totalUnitCount: max(sourceSize, 1))
                    DispatchQueue.main.async { self.liveProgress = copyProgress }

                    LCDataTransferJournal.log("import: copie début")
                    // Copy with plain POSIX read/write and ONE reused buffer.
                    // The old FileHandle loop created a fresh 4 MB Data per
                    // chunk in a GCD block without autorelease pool: those
                    // chunks stayed alive until the block ended, so memory grew
                    // with the copied bytes and iOS killed the app around 60 %
                    // of a large backup. This loop allocates no object at all.
                    let input = try FileHandle(forReadingFrom: source)
                    defer { try? input.close() }
                    try Self.copyFilePOSIX(fromFD: input.fileDescriptor, to: staging, progress: copyProgress)
                    LCDataTransferJournal.log("import: copie terminée")
                    self.updateOperationState { $0[StateKey.copyDone] = true }
                } else {
                    self.updateOperationState { $0[StateKey.copyDone] = true }
                }

                // ---- Phase 2: extract (resumable, per entry).
                try fm.createDirectory(at: self.extractDirURL, withIntermediateDirectories: true)
                let progress = Progress()
                DispatchQueue.main.async { self.liveProgress = progress }
                DispatchQueue.main.async { self.operationLabel = "Import — extraction" }
                LCDataTransferJournal.log(resuming ? "import: extraction (reprise)" : "import: extraction début")
                let rc = extractResumableCancellable(staging.path,
                                                     self.extractDirURL.path,
                                                     progress,
                                                     self.importStateURL.path,
                                                     nil,
                                                     { self.isCancelled })
                if rc == 2 {
                    DispatchQueue.main.async {
                        self.finishOperation(success: false, outputPath: nil,
                                             successMessage: "", errorText: nil, wasCancelled: true)
                    }
                    return
                }
                LCDataTransferJournal.log("import: extraction code \(rc)")
                guard rc == 0 else {
                    throw NSError(domain: "LCDataTransfer", code: 1,
                                  userInfo: [NSLocalizedDescriptionKey: "Extraction de l'archive impossible (fichier invalide ou espace libre insuffisant)."])
                }

                // ---- Phase 3: merge into the live data roots (resumable, per prefix).
                DispatchQueue.main.async { self.operationLabel = "Import — finalisation" }
                LCDataTransferJournal.log("import: fusion début")
                let alreadyMerged = ((NSDictionary(contentsOf: self.stateURL) as? [String: Any])?[StateKey.merged] as? [String]) ?? []
                var merged = alreadyMerged

                // Only relative prefixes are stored in the archive, so a backup
                // made on the old bundle imports into the new bundle as-is.
                let targets: [(String, URL)] = LCDataRoot.all.map { ($0.prefix, $0.url) }
                for (prefix, destination) in targets {
                    if self.isCancelled {
                        DispatchQueue.main.async {
                            self.finishOperation(success: false, outputPath: nil,
                                                 successMessage: "", errorText: nil, wasCancelled: true)
                        }
                        return
                    }
                    if merged.contains(prefix) { continue }
                    let srcDir = self.extractDirURL.appendingPathComponent(prefix, isDirectory: true)
                    var isDir: ObjCBool = false
                    if fm.fileExists(atPath: srcDir.path, isDirectory: &isDir), isDir.boolValue {
                        skippedFiles += try Self.mergeDirectory(from: srcDir, to: destination,
                                                                excludingTopLevel: [Self.backupFolderName])
                        merged.append(prefix)
                        self.updateOperationState { $0[StateKey.merged] = merged }
                        LCDataTransferJournal.log("import: fusion \(prefix) terminée (fichiers ignorés : \(skippedFiles))")
                    }
                }
                if merged.isEmpty {
                    throw NSError(domain: "LCDataTransfer", code: 2,
                                  userInfo: [NSLocalizedDescriptionKey: "Aucune donnée connue trouvée dans ce fichier de sauvegarde."])
                }
                LCDataTransferJournal.log("import: fusion terminée")
                self.removeLegacyMangledFolder()
            } catch {
                errorText = Self.friendlyMessage(for: error)
                LCDataTransferJournal.log("import: échec — \(errorText ?? "")")
            }
            if scoped { source.stopAccessingSecurityScopedResource() }

            DispatchQueue.main.async {
                var message = "Données importées avec succès. Redémarre l'app pour que tout soit rechargé."
                if skippedFiles > 0 {
                    message += " (\(skippedFiles) fichiers ignorés : permissions)"
                }
                self.finishOperation(success: errorText == nil,
                                     outputPath: nil,
                                     successMessage: message,
                                     errorText: errorText)
            }
        }
    }

    private func finishOperation(success: Bool,
                                 outputPath: URL?,
                                 successMessage: String,
                                 errorText: String?,
                                 wasCancelled: Bool = false) {
        stopPolling()
        approvalNotice = nil
        if wasCancelled {
            // Deliberate cancel: drop the operation state and partial artifacts
            // so nothing auto-resumes at the next launch.
            clearOperationArtifacts()
            LCDataTransferJournal.log("terminé: annulé")
            if let outputPath { try? FileManager.default.removeItem(at: outputPath) }
            liveProgress = nil
            busy = false
            lastMessageIsError = false
            lastMessage = "Opération annulée."
            return
        }
        LCDataTransferJournal.log(success ? "terminé: succès (\(successMessage))" : "terminé: échec (\(errorText ?? "erreur inconnue"))")
        if success {
            progressFraction = 1
            clearOperationArtifacts()
        } else {
            // Keep the state + partial artifacts so the next launch resumes
            // where it stopped; count the failed attempt (3 strikes = stop).
            updateOperationState { state in
                let previous = (state["attempts"] as? NSNumber)?.intValue ?? 0
                state["attempts"] = previous + 1
            }
        }
        liveProgress = nil
        busy = false
        lastMessageIsError = errorText != nil
        lastMessage = errorText ?? successMessage
        _ = outputPath
    }

    /// Removes the operation state and all temporary artifacts (only on success
    /// or unrecoverable states — otherwise they are kept for the resume).
    private func clearOperationArtifacts() {
        let fm = FileManager.default
        try? fm.removeItem(at: stateURL)
        try? fm.removeItem(at: exportStateURL)
        try? fm.removeItem(at: importStateURL)
        try? fm.removeItem(at: stagingURL)
        try? fm.removeItem(at: extractDirURL)
    }

    private func startPolling() {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            guard let self, self.busy, let progress = self.liveProgress else { return }
            let total = progress.totalUnitCount
            let fraction = total > 0 ? Double(progress.completedUnitCount) / Double(total) : 0
            self.progressFraction = min(max(fraction, 0), 1)
        }
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    // MARK: - Helpers

    static func backupStamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm"
        return formatter.string(from: Date())
    }

    /// Total bytes of regular files under `url`, using the exact same exclusion
    /// rules as LCArchiveDirectoriesResumable (so the % reaches 100).
    static func directorySize(_ url: URL) -> Int64 {
        let fm = FileManager.default
        var total: Int64 = 0
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey, .isSymbolicLinkKey]
        ) else { return 0 }
        // Pool around -nextObject too: the URL and attribute temporaries are
        // autoreleased before the loop body, so they must be drained here.
        while true {
            let done = autoreleasepool { () -> Bool in
                guard let any = enumerator.nextObject() else { return true }
                guard let fileURL = any as? URL else { return false }
                let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey, .isSymbolicLinkKey])
                if values?.isSymbolicLink == true {
                    enumerator.skipDescendants()
                    return false
                }
                guard let relative = LCDataRoot.relativePath(of: fileURL, under: url) else { return false }
                let excluded = LCDataRoot.isExcluded(relative)
                if excluded {
                    if values?.isDirectory == true { enumerator.skipDescendants() }
                    return false
                }
                if values?.isDirectory != true, let size = values?.fileSize {
                    total += Int64(size)
                }
                return false
            }
            if done { break }
        }
        return total
    }

    // MARK: - Helpers (espace libre, erreurs)

    /// Free space available on the backup volume (bytes); 0 when unknown.
    static func availableCapacity() -> UInt64 {
        let url = LCPath.docPath
        if let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let cap = values.volumeAvailableCapacityForImportantUsage, cap > 0 {
            return UInt64(cap)
        }
        if let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey]),
           let cap = values.volumeAvailableCapacity, cap > 0 {
            return UInt64(cap)
        }
        return 0
    }

    static func formatBytes(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .file)
    }

    // MARK: - Copie POSIX (mémoire constante)

    /// Copies the open input descriptor into `destination` with plain POSIX
    /// read/write calls and ONE reusable buffer (no Foundation object per
    /// chunk). The old FileHandle loop allocated a fresh 4 MB Data per chunk
    /// in a long GCD block with no autorelease pool: those chunks piled up in
    /// the pool until the block ended, so memory grew with the copied bytes
    /// and iOS killed the app around 60 % of a large backup.
    private static func copyFilePOSIX(fromFD inFD: Int32, to destination: URL, progress: Progress) throws {
        let outFD = open(destination.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        guard outFD >= 0 else { throw Self.posixError(errno) }
        var outOpen = true
        defer { if outOpen { close(outFD) } }

        let chunkSize = 1024 * 1024
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: chunkSize, alignment: MemoryLayout<UInt8>.alignment)
        defer { buffer.deallocate() }

        var copied: Int64 = 0
        var nextLog: Int64 = 64 * 1024 * 1024
        let total = max(progress.totalUnitCount, 0)
        while true {
            let n = read(inFD, buffer, chunkSize)
            if n < 0 {
                if errno == EINTR { continue }
                throw Self.posixError(errno)
            }
            if n == 0 { break }
            var written = 0
            while written < n {
                let w = write(outFD, buffer + written, n - written)
                if w < 0 {
                    if errno == EINTR { continue }
                    throw Self.posixError(errno)
                }
                written += w
            }
            copied += Int64(n)
            progress.completedUnitCount = copied
            if copied >= nextLog {
                nextLog += 64 * 1024 * 1024
                LCDataTransferJournal.log("import: copie \(copied / (1024 * 1024)) Mo / \(total / (1024 * 1024)) Mo")
            }
        }
        if close(outFD) != 0 {
            let code = errno
            outOpen = false
            throw Self.posixError(code)
        }
        outOpen = false
    }

    private static func posixError(_ code: Int32) -> NSError {
        let reason = String(cString: strerror(code))
        let underlying = NSError(domain: NSPOSIXErrorDomain, code: Int(code),
                                 userInfo: [NSLocalizedDescriptionKey: reason])
        return NSError(domain: "LCDataTransfer", code: 6,
                       userInfo: [NSLocalizedDescriptionKey: "Copie de la sauvegarde impossible : \(reason).",
                                  NSUnderlyingErrorKey: underlying])
    }

    static func isOutOfSpace(_ error: Error) -> Bool {
        let ns = error as NSError
        // 640 = NSFileWriteOutOfSpaceError, 642 = NSFileWriteVolumeReadOnlyError
        if ns.domain == NSCocoaErrorDomain, ns.code == 640 || ns.code == 642 { return true }
        if ns.domain == NSPOSIXErrorDomain, ns.code == Int(ENOSPC) { return true }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError {
            if underlying.domain == NSPOSIXErrorDomain, underlying.code == Int(ENOSPC) { return true }
            if underlying.domain == NSCocoaErrorDomain, underlying.code == 640 { return true }
        }
        return false
    }

    static func friendlyMessage(for error: Error) -> String {
        if isOutOfSpace(error) {
            return "Espace de stockage plein. Libère de l'espace puis réessaie."
        }
        return error.localizedDescription
    }

    /// Recursively copies `src` over `dst`, merging directory trees.
    /// - Files already identical (same size + mtime) are skipped untouched —
    ///   this avoids overwriting files in use by the app itself.
    /// - Symlinks are copied as links and NEVER followed: a guest sandbox
    ///   contains links such as `tmp -> <host tmp>`; following them recursed
    ///   into live directories instead of restoring the link.
    /// - Files that fail to copy (permissions) are retried once after making
    ///   the target writable, then counted as skipped instead of failing
    ///   the whole import. Running out of space is NOT skipped: it fails the
    ///   import with a clear message.
    /// - Returns the number of skipped files.
    @discardableResult
    static func mergeDirectory(from src: URL, to dst: URL, excludingTopLevel: Set<String> = []) throws -> Int {
        let fm = FileManager.default
        try fm.createDirectory(at: dst, withIntermediateDirectories: true)
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dst.path)

        var skipped = 0
        let items = (try? fm.contentsOfDirectory(
            at: src,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        )) ?? []

        for item in items {
            if excludingTopLevel.contains(item.lastPathComponent) { continue }
            let name = item.lastPathComponent
            // One pool per item: a restore can copy tens of thousands of files
            // in a single GCD block, and Foundation's temporaries would pile up.
            try autoreleasepool { () -> Void in
                let values = try? item.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
                let isLink = values?.isSymbolicLink == true
                let isDir = (values?.isDirectory == true) && !isLink
                let target = dst.appendingPathComponent(name)

                if isLink {
                    let srcLink = try? fm.destinationOfSymbolicLink(atPath: item.path)
                    if let srcLink,
                       let dstLink = try? fm.destinationOfSymbolicLink(atPath: target.path),
                       srcLink == dstLink {
                        return
                    }
                } else if !isDir,
                          let srcAttrs = try? fm.attributesOfItem(atPath: item.path),
                          let dstAttrs = try? fm.attributesOfItem(atPath: target.path),
                          let srcSize = srcAttrs[.size] as? NSNumber,
                          let dstSize = dstAttrs[.size] as? NSNumber,
                          srcSize == dstSize,
                          let srcDate = srcAttrs[.modificationDate] as? Date,
                          let dstDate = dstAttrs[.modificationDate] as? Date,
                          abs(srcDate.timeIntervalSince(dstDate)) < 1.0 {
                    return
                }

                let copyOnce: () throws -> Void = {
                    if isDir {
                        let nested = try Self.mergeDirectory(from: item, to: target)
                        skipped += nested
                    } else {
                        // Regular file or symlink: replace whatever is there
                        // (including a dangling symlink, for which fileExists
                        // returns false).
                        if fm.fileExists(atPath: target.path)
                            || (try? fm.destinationOfSymbolicLink(atPath: target.path)) != nil {
                            try fm.removeItem(at: target)
                        }
                        try fm.copyItem(at: item, to: target)
                    }
                }

                do {
                    try copyOnce()
                } catch {
                    if Self.isOutOfSpace(error) { throw error }
                    // Make the target writable, remove it, then retry once.
                    if let attrs = try? fm.attributesOfItem(atPath: target.path),
                       let perms = attrs[.posixPermissions] as? NSNumber {
                        try? fm.setAttributes(
                            [.posixPermissions: NSNumber(value: perms.uint32Value | 0o200)],
                            ofItemAtPath: target.path
                        )
                    }
                    try? fm.removeItem(at: target)
                    do {
                        try copyOnce()
                    } catch {
                        if Self.isOutOfSpace(error) { throw error }
                        skipped += 1
                    }
                }
            }
        }
        return skipped
    }

    // MARK: - Transfert direct : import de toutes les données de l'autre instance

    private struct LiveEntry {
        let path: String
        let type: String   // "f" fichier, "d" dossier, "l" lien symbolique
        let size: Int64
        let mtime: Int64
        let link: String
    }

    private static func authorizedRequest(urlString: String, token: String, timeout: TimeInterval) -> URLRequest {
        var request = URLRequest(url: URL(string: urlString) ?? URL(fileURLWithPath: "/"))
        request.timeoutInterval = timeout
        request.setValue(token, forHTTPHeaderField: "X-Notes-Token")
        // Identité de cette installation : si l'autre Note's a un autre Apple ID
        // (pas de jeton commun), elle demandera l'accord de l'utilisateur.
        request.setValue(liveClientID(), forHTTPHeaderField: "X-Notes-Client")
        request.setValue(liveInstanceLabel(), forHTTPHeaderField: "X-Notes-Instance")
        return request
    }

    /// Requête synchrone (appelée depuis un fil de fond).
    private static func fetchSync(_ request: URLRequest) throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = request.timeoutInterval
        config.timeoutIntervalForResource = request.timeoutInterval
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let session = URLSession(configuration: config)
        let semaphore = DispatchSemaphore(value: 0)
        var resultData: Data?
        var resultError: Error?
        var status = 0
        session.dataTask(with: request) { data, response, error in
            resultData = data
            resultError = error
            status = (response as? HTTPURLResponse)?.statusCode ?? 0
            semaphore.signal()
        }.resume()
        _ = semaphore.wait(timeout: .now() + request.timeoutInterval + 5)
        session.finishTasksAndInvalidate()
        if let resultError { throw resultError }
        guard status == 200 else {
            var pairingRequired = false
            if let resultData,
               let object = (try? JSONSerialization.jsonObject(with: resultData)) as? [String: Any],
               (object["pairing_required"] as? Bool) == true {
                pairingRequired = true
            }
            let message: String
            var code = 7
            var extra: [String: Any] = [:]
            switch status {
            case 404:
                message = "L'autre instance n'a pas le transfert direct (mets-la à jour en 3.9.4 ou plus)."
                code = 404
            case 401:
                message = "L'autre instance a refusé le transfert. Mets-la à jour en 3.9.5 (import entre deux Apple ID différents), ouvre-la, puis réessaie."
                code = 401
            case 403 where pairingRequired:
                let pairingCode = livePairingCode(liveClientID())
                message = "L'autre instance n'a pas autorisé l'import : ouvre-la, accepte « Autoriser l'import des données ? » (code \(pairingCode)), puis relance l'import."
                code = 403
                extra["pairingCode"] = pairingCode
            default:
                message = "Réponse inattendue de l'autre instance (code \(status))."
            }
            var info: [String: Any] = [NSLocalizedDescriptionKey: message]
            for (key, value) in extra { info[key] = value }
            throw NSError(domain: "LCDataTransfer", code: code, userInfo: info)
        }
        return resultData ?? Data()
    }

    private static func parseLiveManifest(_ data: Data) -> [LiveEntry] {
        var entries: [LiveEntry] = []
        entries.reserveCapacity(16384)
        for line in data.split(separator: 0x0A) {
            if line.isEmpty { continue }
            autoreleasepool {
                guard let obj = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any],
                      let path = obj["p"] as? String else { return }
                let type = obj["t"] as? String ?? "f"
                let size = (obj["s"] as? NSNumber)?.int64Value ?? 0
                let mtime = (obj["m"] as? NSNumber)?.int64Value ?? 0
                let link = obj["k"] as? String ?? ""
                entries.append(LiveEntry(path: path, type: type, size: size, mtime: mtime, link: link))
            }
        }
        return entries
    }

    /// Destination locale d'une entrée du manifeste (« Documents/… »,
    /// « Group/Documents/… », « AppSupport/… »), nil si interdite ou exclue.
    private static func liveDestination(forEntryPath path: String) -> URL? {
        for root in LCDataRoot.all {
            let prefix = root.prefix + "/"
            guard path.hasPrefix(prefix) else { continue }
            let rel = String(path.dropFirst(prefix.count))
            if rel.isEmpty { return nil }
            let comps = rel.split(separator: "/", omittingEmptySubsequences: false)
            if comps.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) { return nil }
            if LCDataRoot.isExcluded(rel) { return nil }
            return root.url.appendingPathComponent(rel)
        }
        return nil
    }

    private static func liveFileURL(base: String, entryPath: String) -> URL {
        var components = URLComponents(string: base + "/transfer/file")
        components?.queryItems = [URLQueryItem(name: "path", value: entryPath)]
        return components?.url ?? URL(fileURLWithPath: "/")
    }

    private func runLiveImport(instance: LCLiveTransferInstance) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let fm = FileManager.default
            var errorText: String?
            var wasCancelled = false
            var copiedFiles = 0
            var copiedBytes: Int64 = 0
            var skippedFiles = 0
            var failedFiles = 0
            let base = "http://127.0.0.1:\(instance.port)"
            let token = Self.liveTransferToken()

            do {
                LCDataTransferJournal.log("import direct: connexion à \(instance.label) \(instance.version) (port \(instance.port))")
                let request = Self.authorizedRequest(urlString: base + "/transfer/manifest", token: token, timeout: 90)
                var manifestData = Data()
                var approvalShown = false
                let approvalDeadline = Date().addingTimeInterval(300)
                while true {
                    if self.isCancelled {
                        DispatchQueue.main.async {
                            self.finishOperation(success: false, outputPath: nil, successMessage: "", errorText: nil, wasCancelled: true)
                        }
                        return
                    }
                    do {
                        manifestData = try Self.fetchSync(request)
                        break
                    } catch let error as NSError where error.domain == "LCDataTransfer" && error.code == 403 {
                        if Date() >= approvalDeadline { throw error }
                        let code = (error.userInfo["pairingCode"] as? String) ?? Self.livePairingCode(Self.liveClientID())
                        if !approvalShown {
                            approvalShown = true
                            LCDataTransferJournal.log("import direct: autorisation nécessaire dans \(instance.label) (code \(code)), en attente")
                            DispatchQueue.main.async {
                                self.operationLabel = "En attente d'autorisation dans \(instance.label) (code \(code))"
                                self.approvalNotice = "L'autre instance (\(instance.label)) a été signée avec un autre Apple ID. Ouvre-la : accepte la demande « Autoriser l'import des données ? » (code \(code)), puis reviens ici. L'import démarre tout seul dès que c'est autorisé."
                            }
                        }
                        Thread.sleep(forTimeInterval: 1.0)
                    } catch let error as NSError where approvalShown && Date() < approvalDeadline {
                        // Pendant l'attente de l'accord, une coupure (app mise en pause,
                        // autre instance relancée) est réessayée au lieu d'abandonner.
                        LCDataTransferJournal.log("import direct: attente autorisation, nouvelle tentative (\(error.localizedDescription))")
                        Thread.sleep(forTimeInterval: 1.0)
                    }
                }
                if approvalShown {
                    LCDataTransferJournal.log("import direct: autorisation accordée")
                    DispatchQueue.main.async {
                        self.approvalNotice = nil
                        self.operationLabel = "Import direct (\(instance.label))"
                    }
                }
                let entries = Self.parseLiveManifest(manifestData)
                guard !entries.isEmpty else {
                    throw NSError(domain: "LCDataTransfer", code: 2,
                                  userInfo: [NSLocalizedDescriptionKey: "L'autre instance (\(instance.label)) n'a envoyé aucune donnée."])
                }
                let totalBytes = entries.reduce(Int64(0)) { $0 + max($1.size, 0) }
                let maxFile = entries.map { max($0.size, 0) }.max() ?? 0
                let free = Self.availableCapacity()
                let needed = UInt64(max(totalBytes + maxFile, 0))
                let margin: UInt64 = 150 * 1024 * 1024
                if free > 0, needed + margin > free {
                    throw NSError(domain: "LCDataTransfer", code: 4,
                                  userInfo: [NSLocalizedDescriptionKey: "Espace libre insuffisant pour l'import direct : il faut environ \(Self.formatBytes(needed)), il reste \(Self.formatBytes(free)). Libère de l'espace puis réessaie."])
                }
                LCDataTransferJournal.log("import direct: \(entries.count) entrées, \(Self.formatBytes(UInt64(max(totalBytes, 0)))) au total, \(Self.formatBytes(free)) libres")
                let progress = Progress(totalUnitCount: max(totalBytes, 1))
                DispatchQueue.main.async { self.liveProgress = progress }

                var nextLog: Int64 = 256 * 1024 * 1024
                for entry in entries {
                    if self.isCancelled {
                        wasCancelled = true
                        break
                    }
                    do {
                        try autoreleasepool {
                            guard let dst = Self.liveDestination(forEntryPath: entry.path) else { return }
                            let parent = dst.deletingLastPathComponent()
                            if entry.type == "d" {
                                if !fm.fileExists(atPath: dst.path) {
                                    try fm.createDirectory(at: dst, withIntermediateDirectories: true)
                                }
                                return
                            }
                            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
                            if entry.type == "l" {
                                if let existing = try? fm.destinationOfSymbolicLink(atPath: dst.path), existing == entry.link { return }
                                if fm.fileExists(atPath: dst.path) || (try? fm.destinationOfSymbolicLink(atPath: dst.path)) != nil {
                                    try? fm.removeItem(at: dst)
                                }
                                try fm.createSymbolicLink(atPath: dst.path, withDestinationPath: entry.link)
                                copiedFiles += 1
                                return
                            }
                            // Fichier déjà présent à l'identique (taille + date) : rien à faire.
                            if let attrs = try? fm.attributesOfItem(atPath: dst.path),
                               (attrs[.type] as? FileAttributeType) == .typeRegular,
                               let dstSize = attrs[.size] as? NSNumber, dstSize.int64Value == entry.size,
                               let dstDate = attrs[.modificationDate] as? Date,
                               abs(Int64(dstDate.timeIntervalSince1970.rounded()) - entry.mtime) <= 1 {
                                skippedFiles += 1
                                progress.completedUnitCount += max(entry.size, 0)
                                return
                            }
                            let part = dst.path + ".notes-part"
                            try? fm.removeItem(atPath: part)
                            let fd = open(part, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
                            guard fd >= 0 else {
                                let code = errno
                                throw NSError(domain: NSPOSIXErrorDomain, code: Int(code),
                                              userInfo: [NSLocalizedDescriptionKey: "Écriture impossible : \(String(cString: strerror(code)))."])
                            }
                            var downloadError: Error?
                            do {
                                let downloader = LCLiveFileDownload(fd: fd, progress: progress, isCancelled: { self.isCancelled })
                                try downloader.run(url: Self.liveFileURL(base: base, entryPath: entry.path),
                                                   token: token, expectedSize: entry.size)
                            } catch {
                                downloadError = error
                            }
                            if close(fd) != 0, downloadError == nil {
                                let code = errno
                                downloadError = NSError(domain: NSPOSIXErrorDomain, code: Int(code),
                                                        userInfo: [NSLocalizedDescriptionKey: "Écriture impossible : \(String(cString: strerror(code)))."])
                            }
                            if let downloadError {
                                try? fm.removeItem(atPath: part)
                                throw downloadError
                            }
                            if entry.mtime > 0 {
                                try? fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: TimeInterval(entry.mtime))],
                                                      ofItemAtPath: part)
                            }
                            if fm.fileExists(atPath: dst.path) || (try? fm.destinationOfSymbolicLink(atPath: dst.path)) != nil {
                                if let attrs = try? fm.attributesOfItem(atPath: dst.path),
                                   let perms = attrs[.posixPermissions] as? NSNumber {
                                    try? fm.setAttributes([.posixPermissions: NSNumber(value: perms.uint32Value | 0o200)],
                                                          ofItemAtPath: dst.path)
                                }
                                try fm.removeItem(at: dst)
                            }
                            try fm.moveItem(atPath: part, toPath: dst.path)
                            copiedFiles += 1
                            copiedBytes += max(entry.size, 0)
                        }
                    } catch let error as NSError {
                        if error.domain == "LCDataTransfer" && error.code == 9 {
                            wasCancelled = true
                            break
                        }
                        if error.domain == "LCDataTransfer" && error.code == 404 {
                            // Fichier disparu entre le manifeste et le téléchargement : ignoré.
                            failedFiles += 1
                            progress.completedUnitCount += max(entry.size, 0)
                            continue
                        }
                        throw error
                    }
                    if copiedBytes >= nextLog {
                        nextLog += 256 * 1024 * 1024
                        LCDataTransferJournal.log("import direct: \(Self.formatBytes(UInt64(max(copiedBytes, 0)))) copiés, \(copiedFiles) fichiers (\(instance.label))")
                    }
                }
                if wasCancelled {
                    DispatchQueue.main.async {
                        self.finishOperation(success: false, outputPath: nil, successMessage: "", errorText: nil, wasCancelled: true)
                    }
                    return
                }
                LCDataTransferJournal.log("import direct: fini (\(copiedFiles) fichiers copiés, \(skippedFiles) déjà présents, \(failedFiles) ignorés)")
                self.removeLegacyMangledFolder()
            } catch {
                if self.isCancelled {
                    DispatchQueue.main.async {
                        self.finishOperation(success: false, outputPath: nil, successMessage: "", errorText: nil, wasCancelled: true)
                    }
                    return
                }
                errorText = Self.friendlyMessage(for: error)
                LCDataTransferJournal.log("import direct: échec — \(errorText ?? "")")
            }
            DispatchQueue.main.async {
                var message = "Données de \(instance.label) importées : \(copiedFiles) fichiers copiés"
                if skippedFiles > 0 { message += ", \(skippedFiles) déjà présents" }
                if failedFiles > 0 { message += ", \(failedFiles) ignorés" }
                message += ". Redémarre l'app pour que tout soit rechargé."
                self.finishOperation(success: errorText == nil, outputPath: nil,
                                     successMessage: message, errorText: errorText)
            }
        }
    }

    /// Supprime le dossier « ouments » créé par l'ancien bug de restauration
    /// (les données privées atterrissaient dans Documents/ocuments/…).
    private func removeLegacyMangledFolder() {
        let fm = FileManager.default
        let mangled = LCPath.docPath.appendingPathComponent("ocuments", isDirectory: true)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: mangled.path, isDirectory: &isDir), isDir.boolValue else { return }
        let names = (try? fm.contentsOfDirectory(atPath: mangled.path)) ?? []
        let markers: Set<String> = ["Applications", "Data", "Sauvegardes", ".Trash", "Android", "Tweaks"]
        guard names.contains(where: { markers.contains($0) }) else { return }
        do {
            try fm.removeItem(at: mangled)
            LCDataTransferJournal.log("nettoyage: ancien dossier Documents/ocuments supprimé")
        } catch {
            LCDataTransferJournal.log("nettoyage: Documents/ocuments non supprimé — \(error.localizedDescription)")
        }
    }
}

/// Téléchargement d'un fichier du serveur de transfert directement dans un
/// descripteur (écriture au fil de l'eau, mémoire constante).
private final class LCLiveFileDownload: NSObject, URLSessionDataDelegate {
    private let fd: Int32
    private let progress: Progress
    private let isCancelled: () -> Bool
    private let done = DispatchSemaphore(value: 0)
    private var session: URLSession?
    private var failure: Error?
    private var statusCode = 0
    private var expectedSize: Int64 = 0
    private var bytesWritten: Int64 = 0

    init(fd: Int32, progress: Progress, isCancelled: @escaping () -> Bool) {
        self.fd = fd
        self.progress = progress
        self.isCancelled = isCancelled
        super.init()
    }

    func run(url: URL, token: String, expectedSize: Int64) throws {
        self.expectedSize = expectedSize
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 6 * 3600
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
        self.session = session
        var request = URLRequest(url: url)
        request.setValue(token, forHTTPHeaderField: "X-Notes-Token")
        request.setValue(LCDataTransferEngine.liveClientID(), forHTTPHeaderField: "X-Notes-Client")
        request.setValue(LCDataTransferEngine.liveInstanceLabel(), forHTTPHeaderField: "X-Notes-Instance")
        session.dataTask(with: request).resume()
        _ = done.wait(timeout: .now() + 6 * 3600 + 60)
        session.finishTasksAndInvalidate()
        if let failure { throw failure }
        guard statusCode == 200 else {
            throw NSError(domain: "LCDataTransfer", code: 7,
                          userInfo: [NSLocalizedDescriptionKey: "Téléchargement impossible (code \(statusCode))."])
        }
        if bytesWritten != expectedSize {
            throw NSError(domain: "LCDataTransfer", code: 7,
                          userInfo: [NSLocalizedDescriptionKey: "Téléchargement incomplet (\(bytesWritten) / \(expectedSize) octets)."])
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        if statusCode != 200 {
            let message: String
            if statusCode == 401 {
                message = "L'autre instance a refusé le transfert. Mets-la à jour en 3.9.5 (import entre deux Apple ID différents), ouvre-la, puis réessaie."
            } else if statusCode == 403 {
                message = "L'autre instance n'a pas autorisé l'import : relance l'import pour redemander l'autorisation."
            } else if statusCode == 404 {
                message = "Fichier introuvable sur l'autre instance."
            } else {
                message = "Téléchargement impossible (code \(statusCode))."
            }
            let code = statusCode == 404 ? 404 : (statusCode == 401 ? 401 : 7)
            failure = NSError(domain: "LCDataTransfer", code: code, userInfo: [NSLocalizedDescriptionKey: message])
            completionHandler(.cancel)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if isCancelled() {
            failure = NSError(domain: "LCDataTransfer", code: 9,
                              userInfo: [NSLocalizedDescriptionKey: "Import annulé."])
            dataTask.cancel()
            return
        }
        var writeCode: Int32 = 0
        var written = 0
        data.withUnsafeBytes { raw -> Void in
            guard let base = raw.baseAddress else { return }
            while written < raw.count {
                let n = write(fd, base + written, raw.count - written)
                if n < 0 {
                    if errno == EINTR { continue }
                    writeCode = errno
                    break
                }
                written += n
            }
        }
        if writeCode != 0 {
            let code = writeCode
            failure = NSError(domain: NSPOSIXErrorDomain, code: Int(code),
                              userInfo: [NSLocalizedDescriptionKey: "Écriture impossible : \(String(cString: strerror(code)))."])
            dataTask.cancel()
            return
        }
        bytesWritten += Int64(written)
        progress.completedUnitCount += Int64(written)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if failure == nil, let error {
            failure = error
        }
        done.signal()
    }
}

struct LCDataTransferSection: View {
    @ObservedObject private var engine = LCDataTransferEngine.shared

    @State private var confirmSharedImport = false
    @State private var sharedCandidate: URL?
    @State private var importing = false
    @State private var infoText = ""
    @State private var errorShow = false
    @State private var successShow = false
    @State private var confirmCancel = false
    @State private var searchingInstances = false
    @State private var foundInstances: [LCLiveTransferInstance] = []
    @State private var showInstances = false
    @State private var pendingLiveImport: LCLiveTransferInstance?
    @State private var noInstanceAlert = false
    @State private var noInstanceText = ""

    var body: some View {
        Section("Données") {

            Button {
                engine.startExport()
            } label: {
                Label("Exporter toutes les données", systemImage: "square.and.arrow.up")
            }
            .disabled(engine.busy)

            Button {
                Task { @MainActor in
                    if await notesRequireParentalAuthorization(for: .importData) {
                        importing = true
                    }
                }
            } label: {
                Label("Importer depuis Fichiers", systemImage: "square.and.arrow.down")
            }
            .disabled(engine.busy)

            Button {
                Task { @MainActor in
                    if await notesRequireParentalAuthorization(for: .importData) {
                        searchOtherInstances()
                    }
                }
            } label: {
                if searchingInstances {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Recherche des autres instances…")
                    }
                } else {
                    Label("Importer directement depuis une autre instance", systemImage: "arrow.triangle.2.circlepath")
                }
            }
            .disabled(engine.busy || searchingInstances)
            Text("Sans export : copie TOUTES les données d'une autre Note's ou de LiveContainer ouverte sur cet iPhone (apps invitées, leurs données, tweaks, sauvegardes, notes locales…). Si l'autre instance a été signée avec un autre Apple ID, accepte une fois sa demande d'autorisation (code à vérifier).")
                .font(.footnote)
                .foregroundColor(.secondary)
            .alert("Annuler l'opération ?", isPresented: $confirmCancel) {
                Button("Continuer l'opération", role: .cancel) {}
                Button("Annuler l'opération", role: .destructive) {
                    engine.cancelOperation()
                }
            } message: {
                Text("L'opération en cours va s'arrêter et ses fichiers temporaires seront supprimés. Tu pourras la relancer ensuite.")
            }
            .confirmationDialog("Quelle instance veux-tu importer ?", isPresented: $showInstances, titleVisibility: .visible) {
                ForEach(foundInstances) { instance in
                    Button(instanceTitle(instance)) {
                        pendingLiveImport = instance
                    }
                }
                Button("Annuler", role: .cancel) {}
            } message: {
                Text("Toutes ses données seront copiées dans cette instance. L'autre instance doit rester ouverte en arrière-plan.")
            }
            .alert("Importer toutes les données ?", isPresented: Binding(get: { pendingLiveImport != nil }, set: { if !$0 { pendingLiveImport = nil } }), presenting: pendingLiveImport) { instance in
                Button("Importer tout") {
                    pendingLiveImport = nil
                    Task { @MainActor in
                        if await notesRequireParentalAuthorization(for: .importData) {
                            engine.startLiveImport(from: instance)
                        }
                    }
                }
                Button("Annuler", role: .cancel) { pendingLiveImport = nil }
            } message: { instance in
                Text("Toutes les données de \(instance.label) seront copiées directement depuis l'autre instance : apps invitées et leurs données, dossier partagé, tweaks, notes locales, fonds d'écran, cartes hors ligne, données de sécurité. Les fichiers identiques sont ignorés ; les autres sont remplacés. Redémarre l'app après l'import.")
            }
            .alert("Aucune autre instance", isPresented: $noInstanceAlert) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(noInstanceText)
            }
            .alert("Autorisation nécessaire", isPresented: Binding(get: { engine.approvalNotice != nil }, set: { if !$0 { engine.approvalNotice = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(engine.approvalNotice ?? "")
            }

            if let sharedCandidate = sharedCandidate {
                Button {
                    confirmSharedImport = true
                } label: {
                    Label("Importer la sauvegarde partagée par l'autre app", systemImage: "square.stack.3d.up")
                }
                .disabled(engine.busy)
                Text("Sauvegarde trouvée : \(sharedCandidate.lastPathComponent)")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }

            if engine.busy {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(engine.operationLabel.isEmpty
                             ? "Opération en cours…"
                             : "\(engine.operationLabel) — \(Int(((engine.progressFraction ?? 0) * 100).rounded())) %")
                            .foregroundColor(.secondary)
                    }
                    if let fraction = engine.progressFraction {
                        ProgressView(value: min(max(fraction, 0), 1))
                    }
                    Button(role: .destructive) {
                        confirmCancel = true
                    } label: {
                        Label("Annuler", systemImage: "xmark.circle")
                            .font(.footnote)
                    }
                }
            }
        }
        .onAppear {
            sharedCandidate = engine.sharedImportCandidate()
            engine.resumeIfNeeded()
        }
        .onChange(of: engine.busy) { isBusy in
            if !isBusy { sharedCandidate = engine.sharedImportCandidate() }
        }
        .onChange(of: engine.lastMessage) { message in
            guard let message, !message.isEmpty else { return }
            infoText = message
            if engine.lastMessageIsError {
                errorShow = true
            } else {
                successShow = true
            }
        }
        .alert("Importer la sauvegarde partagée ?", isPresented: $confirmSharedImport) {
            Button("Importer") {
                Task { @MainActor in
                    if await notesRequireParentalAuthorization(for: .importData) {
                        engine.startImportFromShared()
                    }
                }
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("La dernière sauvegarde créée par l'autre version de l'app (\(sharedCandidate?.lastPathComponent ?? "")) sera fusionnée avec les données actuelles. Redémarre l'app après l'import.")
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.zip], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                engine.startImport(from: url)
            }
        }
        .alert("Erreur", isPresented: $errorShow) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(infoText)
        }
        .alert("Succès", isPresented: $successShow) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(infoText)
        }
    }

    private func instanceTitle(_ instance: LCLiveTransferInstance) -> String {
        var title = instance.version.isEmpty ? instance.label : "\(instance.label) — version \(instance.version)"
        let sameName = foundInstances.filter { $0.label == instance.label && $0.version == instance.version }.count
        if sameName > 1 { title += " (port \(instance.port))" }
        return title
    }

    /// Cherche les autres instances qui tournent sur cet iPhone (serveur local
    /// sur 127.0.0.1). Sans résultat, explique qu'il faut ouvrir l'autre app et
    /// la laisser en arrière-plan.
    private func searchOtherInstances() {
        guard !engine.busy, !searchingInstances else { return }
        searchingInstances = true
        DispatchQueue.global(qos: .userInitiated).async {
            let all = LCDataTransferEngine.discoverLiveInstances()
            DispatchQueue.main.async {
                searchingInstances = false
                let usable = all.filter { $0.canTransfer }
                foundInstances = usable
                if !usable.isEmpty {
                    showInstances = true
                } else if let old = all.first {
                    noInstanceText = "\(old.label)\(old.version.isEmpty ? "" : " (version \(old.version))") est ouverte mais ne sait pas encore transférer directement. Mets-la à jour (3.9.4 ou plus), ouvre-la, puis reviens ici."
                    noInstanceAlert = true
                } else {
                    noInstanceText = "Aucune autre instance active trouvée. Ouvre l'autre Note's (ou LiveContainer) sur cet iPhone, laisse-le ouvert en arrière-plan (ne le ferme pas), puis reviens ici et relance la recherche."
                    noInstanceAlert = true
                }
            }
        }
    }
}
