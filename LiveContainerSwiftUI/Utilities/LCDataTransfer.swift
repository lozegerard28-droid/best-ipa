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

final class LCDataTransferEngine: ObservableObject {
    static let shared = LCDataTransferEngine()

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
        let dest = beginOperation(label: "Export", type: "export", dest: nil)
        runExport(dest: dest)
    }

    // MARK: - Import

    func startImport(from url: URL) {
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
        guard attempts < 3 else {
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
            beginOperation(label: "Reprise — Export", type: "export", dest: destURL)
            runExport(dest: destURL ?? backupDir.appendingPathComponent("Notes-Sauvegarde-\(Self.backupStamp()).zip"))
        } else if type == "import" {
            let copyDone = (state[StateKey.copyDone] as? Bool)
                ?? ((state[StateKey.copyDone] as? NSNumber)?.boolValue ?? false)
            guard fm.fileExists(atPath: stagingURL.path), copyDone else {
                // Killed during the initial copy: the source file picker URL is
                // gone, so this one unfortunately cannot be resumed.
                clearOperationArtifacts()
                return
            }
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
            do {
                try fm.createDirectory(at: self.backupDir, withIntermediateDirectories: true)
                let total = Self.directorySize(LCPath.docPath) + Self.directorySize(LCPath.lcGroupDocPath)
                let progress = Progress(totalUnitCount: max(total, 1))
                DispatchQueue.main.async { self.liveProgress = progress }
                let sources: [URL] = [LCPath.docPath, LCPath.lcGroupDocPath]
                let rc = LCArchiveDirectoriesResumableCancellable(sources,
                                                                  ["Documents", "Group/Documents"],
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
                if rc != 0 {
                    errorText = "La création de la sauvegarde a échoué."
                } else {
                    // Mirror the backup into the shared App Group folder so the
                    // other Note's / LiveContainer variant can import it directly.
                    DispatchQueue.main.async { self.operationLabel = "Export — partage avec l'autre app" }
                    do {
                        try fm.createDirectory(at: self.sharedBackupDir, withIntermediateDirectories: true)
                        let mirror = self.sharedBackupDir.appendingPathComponent(dest.lastPathComponent)
                        if fm.fileExists(atPath: mirror.path) {
                            try fm.removeItem(at: mirror)
                        }
                        try fm.copyItem(at: dest, to: mirror)
                    } catch {
                        // Non-fatal: the local backup is fine; only the direct
                        // import from the other app won't see this backup.
                    }
                }
            } catch {
                errorText = error.localizedDescription
            }

            DispatchQueue.main.async {
                self.finishOperation(success: errorText == nil,
                                     outputPath: dest,
                                     successMessage: "Sauvegarde enregistrée : \(dest.lastPathComponent) (dossier « \(Self.backupFolderName) », aussi partagée avec l'autre app).",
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
                    let sourceSize = Int64((try? source.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
                    let copyProgress = Progress(totalUnitCount: max(sourceSize, 1))
                    DispatchQueue.main.async { self.liveProgress = copyProgress }

                    let input = try FileHandle(forReadingFrom: source)
                    defer { try? input.close() }
                    fm.createFile(atPath: staging.path, contents: nil, attributes: nil)
                    guard let output = FileHandle(forWritingAtPath: staging.path) else {
                        throw NSError(domain: "LCDataTransfer", code: 3,
                                      userInfo: [NSLocalizedDescriptionKey: "Création du fichier temporaire impossible."])
                    }
                    defer { try? output.close() }
                    while true {
                        let chunk = input.readData(ofLength: 4 * 1024 * 1024)
                        if chunk.isEmpty { break }
                        output.write(chunk)
                        copyProgress.completedUnitCount += Int64(chunk.count)
                    }
                    self.updateOperationState { $0[StateKey.copyDone] = true }
                } else {
                    self.updateOperationState { $0[StateKey.copyDone] = true }
                }

                // ---- Phase 2: extract (resumable, per entry).
                try fm.createDirectory(at: self.extractDirURL, withIntermediateDirectories: true)
                let progress = Progress()
                DispatchQueue.main.async { self.liveProgress = progress }
                DispatchQueue.main.async { self.operationLabel = "Import — extraction" }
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
                guard rc == 0 else {
                    throw NSError(domain: "LCDataTransfer", code: 1,
                                  userInfo: [NSLocalizedDescriptionKey: "Lecture de l'archive impossible (fichier invalide ?)."])
                }

                // ---- Phase 3: merge into the live data roots (resumable, per prefix).
                DispatchQueue.main.async { self.operationLabel = "Import — finalisation" }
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
                    }
                }
                if merged.isEmpty {
                    throw NSError(domain: "LCDataTransfer", code: 2,
                                  userInfo: [NSLocalizedDescriptionKey: "Aucune donnée connue trouvée dans ce fichier de sauvegarde."])
                }
            } catch {
                errorText = error.localizedDescription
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
            if let outputPath { try? FileManager.default.removeItem(at: outputPath) }
            liveProgress = nil
            busy = false
            lastMessageIsError = false
            lastMessage = "Opération annulée."
            return
        }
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
        for case let fileURL as URL in enumerator {
            let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey, .isSymbolicLinkKey])
            if values?.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            let relative = String(fileURL.path.dropFirst(url.path.count))
            let components = (relative as NSString).pathComponents
            let excluded = components.first == "Sauvegardes"
                || components.contains(where: { $0 == "Caches" || $0 == "tmp" || $0 == ".DS_Store" })
            if excluded {
                if values?.isDirectory == true { enumerator.skipDescendants() }
                continue
            }
            if values?.isDirectory != true, let size = values?.fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    /// Recursively copies `src` over `dst`, merging directory trees.
    /// - Files already identical (same size + mtime) are skipped untouched —
    ///   this avoids overwriting files in use by the app itself.
    /// - Files that fail to copy (permissions) are retried once after making
    ///   the target writable, then counted as skipped instead of failing
    ///   the whole import.
    /// - Returns the number of skipped files.
    @discardableResult
    static func mergeDirectory(from src: URL, to dst: URL, excludingTopLevel: Set<String> = []) throws -> Int {
        let fm = FileManager.default
        try fm.createDirectory(at: dst, withIntermediateDirectories: true)
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dst.path)

        var skipped = 0
        let items = (try? fm.contentsOfDirectory(
            at: src,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        )) ?? []

        for item in items {
            if excludingTopLevel.contains(item.lastPathComponent) { continue }
            let target = dst.appendingPathComponent(item.lastPathComponent)
            var itemIsDir: ObjCBool = false
            _ = fm.fileExists(atPath: item.path, isDirectory: &itemIsDir)

            let doCopy = {
                if itemIsDir.boolValue {
                    let nested = try Self.mergeDirectory(from: item, to: target)
                    skipped += nested
                } else {
                    if fm.fileExists(atPath: target.path) {
                        try fm.removeItem(at: target)
                    }
                    try fm.copyItem(at: item, to: target)
                }
            }

            // Skip files that are already identical: nothing to update, and it
            // avoids touching files the app itself uses (e.g. TweakLoader.dylib).
            if !itemIsDir.boolValue,
               let srcAttrs = try? fm.attributesOfItem(atPath: item.path),
               let dstAttrs = try? fm.attributesOfItem(atPath: target.path),
               let srcSize = srcAttrs[.size] as? NSNumber,
               let dstSize = dstAttrs[.size] as? NSNumber,
               srcSize == dstSize,
               let srcDate = srcAttrs[.modificationDate] as? Date,
               let dstDate = dstAttrs[.modificationDate] as? Date,
               abs(srcDate.timeIntervalSince(dstDate)) < 1.0 {
                continue
            }

            do {
                try doCopy()
            } catch {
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
                    try doCopy()
                } catch {
                    skipped += 1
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
