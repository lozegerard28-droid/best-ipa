//
//  AndroidEngineManager.swift
//  Note's (StikKit)
//
//  Gestion du moteur APK (disque invité Android/LineageOS, 2,06 Go) depuis
//  Réglages › Android : télécharger, mettre en pause, reprendre, vérifier,
//  supprimer. Le téléchargement passe par PrismDownloader (multi-connexions,
//  vol de travail, reprise après interruption, SHA-256 vérifié) depuis notre
//  propre hébergement (D7). Le translation layer n'utilise pas ce disque.
//
//  Fin de téléchargement protégée : le disque est écrit dans un fichier
//  partiel + état de reprise, vérifié puis déplacé atomiquement. Si Note's
//  s'arrête en cours de route, le prochain lancement reprend ou finalise sans
//  retélécharger (fini le crash de fin de téléchargement).
//
//  Marqueur CI : notes.android.engine.manager
//

import Combine
import Foundation

final class AndroidEngineManager: ObservableObject {
    static let shared = AndroidEngineManager()
    static let logMarker = "notes.android.engine.manager"
    /// Manifeste du disque invité, servi sur notre domaine (D7).
    static let defaultGuestManifestURL = "https://anonymousdev-1.pages.dev/guest/manifest.json"

    enum State: Equatable {
        case notInstalled
        case preparing
        case downloading(bytes: Int64, total: Int64)
        case verifying
        case paused(bytes: Int64, total: Int64)
        case ready
        case failed(String)

        var isBusy: Bool {
            switch self {
            case .preparing, .downloading, .verifying:
                return true
            default:
                return false
            }
        }

        var isDownloading: Bool {
            if case .downloading = self { return true }
            return false
        }
    }

    struct InstallResult {
        /// Vrai quand le disque vient d'être installé pendant cet appel.
        let freshlyInstalled: Bool
    }

    private struct GuestManifest: Codable {
        struct Image: Codable {
            let file: String
            let sha256: String
            let size: Int64?
        }
        let image: Image
    }

    private final class ResultBox {
        private let lock = NSLock()
        private var value: Result<InstallResult, Error>?

        func set(_ result: Result<InstallResult, Error>) {
            lock.lock()
            value = result
            lock.unlock()
        }

        func get() -> Result<InstallResult, Error> {
            lock.lock()
            defer { lock.unlock() }
            return value ?? .failure(CancellationError())
        }
    }

    @Published private(set) var state: State = .notInstalled
    @Published private(set) var progress: Double = 0
    @Published private(set) var detail: String = ""
    @Published private(set) var installedBytes: Int64 = 0
    @Published private(set) var expectedBytes: Int64 = 0

    private let lock = NSLock()
    private var installTask: Task<InstallResult, Error>?
    private var phaseObserver: ((String) -> Void)?

    private init() {
        refresh()
    }

    // MARK: Chemins

    var workDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("NotesAndroid", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    var diskURL: URL {
        workDirectory.appendingPathComponent("lineage-vda.qcow2")
    }

    /// Fichier partiel écrit par PrismDownloader.
    var partURL: URL {
        URL(fileURLWithPath: diskURL.path + ".prismpart")
    }

    /// État de reprise écrit par PrismDownloader.
    var prismStateURL: URL {
        URL(fileURLWithPath: diskURL.path + ".prismstate")
    }

    /// Ancien fichier partiel de la version 2.7.x (migration).
    var legacyPartURL: URL {
        workDirectory.appendingPathComponent("lineage-vda.qcow2.part")
    }

    var hasValidDisk: Bool {
        Self.isDiskValid(diskURL)
    }

    // MARK: Vérification du disque

    static func fileSize(_ url: URL) -> Int64 {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
    }

    static func qcow2HeaderOK(_ url: URL) -> Bool {
        guard let handle = FileHandle(forReadingAtPath: url.path) else { return false }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 4), head.count == 4 else { return false }
        return Array(head) == [0x51, 0x46, 0x49, 0xFB]
    }

    static func isDiskValid(_ url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path),
              fileSize(url) >= 64 * 1024 * 1024 else { return false }
        return qcow2HeaderOK(url)
    }

    private func guestManifestURL() -> URL? {
        let info = Bundle.main.object(forInfoDictionaryKey: "NotesGuestManifestURL") as? String
        let defaults = UserDefaults.standard.string(forKey: "notes.guestManifestURL")
        let raw = (defaults?.isEmpty == false ? defaults : info)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if raw.isEmpty {
            return URL(string: Self.defaultGuestManifestURL)
        }
        return URL(string: raw)
    }

    // MARK: État publié

    func refresh() {
        lock.lock()
        let busy = installTask != nil
        lock.unlock()
        if busy { return }

        let fm = FileManager.default
        if hasValidDisk {
            let size = Self.fileSize(diskURL)
            DispatchQueue.main.async {
                self.state = .ready
                self.progress = 1
                self.installedBytes = size
                self.expectedBytes = size
                self.detail = "Installé · \(Self.formatBytes(size))"
            }
        } else if fm.fileExists(atPath: partURL.path) || fm.fileExists(atPath: legacyPartURL.path) {
            let bytes = fm.fileExists(atPath: partURL.path) ? Self.fileSize(partURL) : Self.fileSize(legacyPartURL)
            DispatchQueue.main.async {
                let total = self.expectedBytes
                self.state = .paused(bytes: bytes, total: total)
                self.progress = total > 0 ? min(1, Double(bytes) / Double(total)) : 0
                self.installedBytes = bytes
                self.detail = "Téléchargement en pause (\(Self.formatBytes(bytes)) reçus)"
            }
        } else {
            DispatchQueue.main.async {
                self.state = .notInstalled
                self.progress = 0
                self.installedBytes = 0
                self.detail = "Disque Android non téléchargé."
            }
        }
    }

    private func publish(_ newState: State, progress newProgress: Double, detail newDetail: String) {
        DispatchQueue.main.async {
            self.state = newState
            self.progress = max(0, min(1, newProgress))
            self.detail = newDetail
            switch newState {
            case .downloading(let bytes, let total):
                self.installedBytes = bytes
                if total > 0 { self.expectedBytes = total }
            case .paused(let bytes, let total):
                self.installedBytes = bytes
                if total > 0 { self.expectedBytes = total }
            case .ready:
                let size = Self.fileSize(self.diskURL)
                self.installedBytes = size
                self.expectedBytes = size
            case .notInstalled:
                self.installedBytes = 0
            default:
                break
            }
            self.lock.lock()
            let observer = self.phaseObserver
            self.lock.unlock()
            observer?(newDetail)
        }
    }

    private func publishReady() {
        let size = Self.fileSize(diskURL)
        publish(.ready, progress: 1, detail: "Installé · \(Self.formatBytes(size))")
    }

    /// Callback branché par le moteur QEMU pendant un lancement (fil principal).
    func setPhaseObserver(_ observer: ((String) -> Void)?) {
        lock.lock()
        phaseObserver = observer
        lock.unlock()
    }

    // MARK: Commandes

    /// Démarre (ou poursuit) le téléchargement du disque en arrière-plan.
    func startDownload() {
        let task = sharedInstallTask(create: true)
        guard let task else { return }
        Task { [weak self] in
            _ = try? await task.value
            self?.refresh()
        }
    }

    /// Met en pause : Prism enregistre l'état de reprise puis s'arrête.
    func pauseDownload() {
        lock.lock()
        let task = installTask
        lock.unlock()
        guard let task else { return }
        DispatchQueue.main.async { self.detail = "Mise en pause…" }
        task.cancel()
    }

    /// Supprime le disque (ou le partiel) et libère l'espace.
    func deleteEngine() async {
        lock.lock()
        let task = installTask
        lock.unlock()
        if let task {
            task.cancel()
            _ = try? await task.value
        }
        let fm = FileManager.default
        try? fm.removeItem(at: diskURL)
        try? fm.removeItem(at: partURL)
        try? fm.removeItem(at: prismStateURL)
        try? fm.removeItem(at: legacyPartURL)
        publish(.notInstalled, progress: 0, detail: "Disque Android supprimé.")
        LogManager.shared.addInfoLog("Moteur APK : disque invité supprimé par l'utilisateur")
    }

    /// Bloquant (appelé hors du fil principal) : installe le disque si besoin.
    func installSynchronously() -> Result<InstallResult, Error> {
        guard let task = sharedInstallTask(create: true) else {
            return .failure(CancellationError())
        }
        let semaphore = DispatchSemaphore(value: 0)
        let box = ResultBox()
        Task.detached(priority: .userInitiated) {
            let outcome: Result<InstallResult, Error>
            do {
                outcome = .success(try await task.value)
            } catch {
                outcome = .failure(error)
            }
            box.set(outcome)
            semaphore.signal()
        }
        semaphore.wait()
        return box.get()
    }

    private func sharedInstallTask(create: Bool) -> Task<InstallResult, Error>? {
        lock.lock()
        defer { lock.unlock() }
        if let existing = installTask { return existing }
        guard create else { return nil }
        let task = Task.detached(priority: .userInitiated) { [weak self] () -> InstallResult in
            guard let self else { throw CancellationError() }
            return try await self.performInstall()
        }
        installTask = task
        return task
    }

    // MARK: Téléchargement

    private func handleDownloadProgress(_ progress: PrismDownloadProgress) {
        let bytes = progress.bytesReceived
        let total = progress.totalBytes
        var text: String
        if total > 0 {
            let pct = Int((Double(bytes) * 100 / Double(total)).rounded())
            text = "Téléchargement du disque Android : \(pct) % (\(Self.formatMB(bytes)) / \(Self.formatMB(total)))"
        } else {
            text = "Téléchargement du disque Android : \(Self.formatMB(bytes))"
        }
        if progress.bytesPerSecond > 0 {
            text += " · \(Self.formatMB(Int64(progress.bytesPerSecond)))/s"
        }
        publish(.downloading(bytes: bytes, total: total), progress: progress.fraction, detail: text)
    }

    private func performInstall() async throws -> InstallResult {
        defer {
            lock.lock()
            installTask = nil
            lock.unlock()
        }
        let fm = FileManager.default
        if hasValidDisk {
            publishReady()
            return InstallResult(freshlyInstalled: false)
        }
        let expectedSize: Int64
        let expectedSHA: String
        let imageURL: URL

        do {
            publish(.preparing, progress: 0, detail: "Lecture du manifeste du disque Android…")
            guard let manifestURL = guestManifestURL() else {
                throw Self.engineError("Disque invité Android pas encore hébergé : téléchargement automatique indisponible.")
            }
            LogManager.shared.addInfoLog("Moteur APK : lecture du manifeste invité \(manifestURL.absoluteString)")
            let manifestData: Data
            do {
                manifestData = try await PrismDownloader.shared.fetchData(from: manifestURL)
            } catch {
                throw Self.engineError("Manifeste du disque invité injoignable (Internet requis au premier lancement) : \(error.localizedDescription)")
            }
            let manifest: GuestManifest
            do {
                manifest = try JSONDecoder().decode(GuestManifest.self, from: manifestData)
            } catch {
                throw Self.engineError("Manifeste du disque invité illisible.")
            }
            let base = manifestURL.deletingLastPathComponent()
            guard let resolved = URL(string: manifest.image.file, relativeTo: base)?.absoluteURL else {
                throw Self.engineError("Manifeste invité : URL d'image invalide.")
            }
            let size = manifest.image.size ?? 0
            imageURL = resolved
            expectedSize = size
            expectedSHA = manifest.image.sha256
            if size > 0 {
                DispatchQueue.main.async { self.expectedBytes = size }
            }
        } catch {
            throw error
        }

        do {
            // Récupère un ancien partiel 2.7.x s'il est complet et valide.
            if fm.fileExists(atPath: legacyPartURL.path) {
                publish(.verifying, progress: 0, detail: "Vérification d'un ancien téléchargement…")
                let legacySize = Self.fileSize(legacyPartURL)
                let digest = try? PrismDownloader.sha256Hex(of: legacyPartURL)
                if expectedSize > 0, legacySize == expectedSize,
                   let digest, digest.lowercased() == expectedSHA.lowercased(),
                   Self.isDiskValid(legacyPartURL) {
                    try? fm.removeItem(at: diskURL)
                    try? fm.moveItem(at: legacyPartURL, to: diskURL)
                    publishReady()
                    LogManager.shared.addInfoLog("Moteur APK : ancien téléchargement récupéré et vérifié (SHA-256)")
                    return InstallResult(freshlyInstalled: true)
                } else {
                    try? fm.removeItem(at: legacyPartURL)
                }
            }

            publish(.preparing, progress: 0, detail: "Téléchargement du disque Android via Prism (6 connexions)…")
            LogManager.shared.addInfoLog("Moteur APK : téléchargement Prism du disque invité \(imageURL.absoluteString)")
            let result: PrismDownloadResult
            do {
                result = try await PrismDownloader.shared.download(
                    url: imageURL,
                    to: diskURL,
                    expectedSize: expectedSize > 0 ? expectedSize : nil,
                    expectedSHA256: expectedSHA,
                    maxConnections: 6,
                    overwrite: true
                ) { [weak self] progress in
                    self?.handleDownloadProgress(progress)
                }
            } catch is CancellationError {
                let bytes = Self.fileSize(partURL)
                let fraction = expectedSize > 0 ? min(1, Double(bytes) / Double(expectedSize)) : 0
                publish(.paused(bytes: bytes, total: expectedSize),
                        progress: fraction,
                        detail: "Téléchargement en pause — reprends quand tu veux.")
                LogManager.shared.addInfoLog("Prism : disque Android mis en pause à \(bytes) octets")
                throw CancellationError()
            } catch {
                throw Self.engineError("Téléchargement du disque invité interrompu : \(error.localizedDescription)")
            }

            publish(.verifying, progress: 1, detail: "Vérification de l'intégrité du disque invité…")
            let size = result.bytes
            guard size >= 64 * 1024 * 1024, Self.isDiskValid(diskURL) else {
                try? fm.removeItem(at: diskURL)
                throw Self.engineError("Disque invité : fichier qcow2 invalide.")
            }
            if expectedSize > 0, size != expectedSize {
                try? fm.removeItem(at: diskURL)
                throw Self.engineError("Disque invité : taille \(size) au lieu de \(expectedSize).")
            }
            publishReady()
            LogManager.shared.addInfoLog("Moteur APK : disque invité installé via Prism (\(size) octets, SHA-256 vérifié)")
            return InstallResult(freshlyInstalled: true)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            let message = (error as NSError).localizedDescription
            publish(.failed(message), progress: 0, detail: message)
            LogManager.shared.addErrorLog("Moteur APK : \(message)")
            throw error
        }
    }

    // MARK: Aides

    private static func engineError(_ message: String) -> NSError {
        NSError(domain: "NotesAndroidEngine", code: -40, userInfo: [NSLocalizedDescriptionKey: message])
    }

    static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    static func formatMB(_ bytes: Int64) -> String {
        "\(max(0, bytes / 1_048_576)) Mo"
    }
}
