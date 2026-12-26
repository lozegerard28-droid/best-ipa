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
                let sources: [URL]
                let prefixes: [String]
                if LCPath.lcGroupDocPath.standardizedFileURL == LCPath.docPath.standardizedFileURL {
                    sources = [LCPath.docPath]
                    prefixes = ["Documents"]
                } else {
                    sources = [LCPath.docPath, LCPath.lcGroupDocPath]
                    prefixes = ["Documents", "Group/Documents"]
                }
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
                let targets: [(String, URL)] = [
                    ("Documents", LCPath.docPath),
                    ("Group/Documents", LCPath.lcGroupDocPath),
                ]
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
                let relative = String(fileURL.path.dropFirst(url.path.count))
                let components = (relative as NSString).pathComponents
                let excluded = components.first == "Sauvegardes"
                    || components.contains(where: { $0 == "Caches" || $0 == "tmp" || $0 == ".DS_Store" })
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
}

struct LCDataTransferSection: View {
    @ObservedObject private var engine = LCDataTransferEngine.shared

    @State private var confirmSharedImport = false
    @State private var sharedCandidate: URL?
    @State private var importing = false
    @State private var infoText = ""
    @State private var errorShow = false
    @State private var successShow = false

    var body: some View {
        Section("Données") {

            Button {
                engine.startExport()
            } label: {
                Label("Exporter toutes les données", systemImage: "square.and.arrow.up")
            }
            .disabled(engine.busy)

            Button {
                importing = true
            } label: {
                Label("Importer depuis Fichiers", systemImage: "square.and.arrow.down")
            }
            .disabled(engine.busy)

            if let sharedCandidate = sharedCandidate {
                Button {
                    confirmSharedImport = true
                } label: {
                    Label("Importer depuis un autre LiveContainer", systemImage: "arrow.triangle.2.circlepath")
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
                        engine.cancelOperation()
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
        .alert("Importer depuis l'autre app ?", isPresented: $confirmSharedImport) {
            Button("Importer") {
                engine.startImportFromShared()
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
}
