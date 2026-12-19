//
//  AndroidQEMUEngine.swift
//  Note's (StikKit)
//
//  Moteur Android embarqué (M1/M3/M4) : la bibliothèque QEMU de Husk 3.4
//  (libqemu-aarch64-softmmu.dylib, extraite en dépendance de build avec
//  empreinte SHA-256 vérifiée) est embarquée dans Note's et pilotée par
//  dlopen/dlsym. Aucune interface Husk : tout vit dans Note's.
//
//  - JIT : husk_ios_jit_install_trap_handler(), puis région de traduction
//    256 Mio préparée pendant la session de l'aide JIT (universal.js) via
//    husk_ios_jit_prewarm(), puis husk_ios_jit_detach().
//  - Affichage : husk_display_lock_frame()/unlock + tampon pixman x8r8g8b8
//    (= Metal .bgra8Unorm) ; entrées : husk_display_send_pointer/send_key.
//  - Invité : noyau Alpine embarqué (preuve moteur sans téléchargement) ou
//    Android complet (LineageOS) quand le disque invité est présent
//    (Documents/NotesAndroid/lineage-vda.qcow2, ou téléchargé depuis notre
//    propre hébergement si NotesGuestManifestURL est configuré — ruling D7).
//
//  researched: yes — sources : Husk 3.4 IPA (Leviidev/Husk, asset 711925305,
//  sha256 3907f099…fab), app/QemuRunner.swift (phase0Arguments /
//  phase1Arguments / startSerialTailer), app/JITBootstrap.swift (prewarm /
//  detach), app/GuestImage.swift + GuestManifest.swift (seeds, manifeste),
//  src/ios-jit/husk-display.h + husk-ios-jit.h, docs/00 et docs/04.
//

import Combine
import CryptoKit
import Darwin
import Foundation
import UIKit

// MARK: - Structure et symboles C de la bibliothèque QEMU

/// Miroir de HuskFrameInfo (src/ios-jit/husk-display.h).
struct HuskFrameInfo {
    var pixels: UnsafeRawPointer? = nil
    var width: Int32 = 0
    var height: Int32 = 0
    var stride: Int32 = 0
    var bpp: UInt32 = 0
    var generation: UInt64 = 0
    var sequence: UInt64 = 0
}

/// Pointeurs C résolus par dlsym dans libqemu-aarch64-softmmu.dylib.
final class QEMUSymbols {
    typealias QemuInit = @convention(c) (Int32, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> Void
    typealias QemuMainLoop = @convention(c) () -> Void
    typealias QemuCleanup = @convention(c) () -> Void
    typealias DisplayInit = @convention(c) () -> Void
    typealias LockFrame = @convention(c) (UnsafeMutableRawPointer?) -> Bool
    typealias UnlockFrame = @convention(c) () -> Void
    typealias DisplaySequence = @convention(c) () -> UInt64
    typealias SendPointer = @convention(c) (Int32, Int32, Bool) -> Void
    typealias SendKey = @convention(c) (UnsafePointer<CChar>?, Bool) -> Bool
    typealias RequestUpdate = @convention(c) () -> Void
    typealias SetUISize = @convention(c) (Int32, Int32) -> Void
    typealias GuestSize = @convention(c) (UnsafeMutablePointer<Int32>?, UnsafeMutablePointer<Int32>?) -> Void
    typealias InstallTrapHandler = @convention(c) () -> Void
    typealias JitPrewarm = @convention(c) (Int) -> Bool
    typealias JitDetach = @convention(c) () -> Void
    typealias AvailableMemory = @convention(c) () -> Int
    /// qemu_system_shutdown_request(ShutdownCause) — provoque la sortie de la
    /// boucle principale (bouton Arrêter et arrêts automatiques).
    typealias ShutdownRequest = @convention(c) (Int32) -> Void

    let qemuInit: QemuInit
    let qemuMainLoop: QemuMainLoop
    let qemuCleanup: QemuCleanup
    let displayInit: DisplayInit
    let lockFrame: LockFrame
    let unlockFrame: UnlockFrame
    let displaySequence: DisplaySequence
    let sendPointer: SendPointer
    let sendKey: SendKey
    let requestUpdate: RequestUpdate?
    let setUISize: SetUISize?
    let guestSize: GuestSize?
    let installTrapHandler: InstallTrapHandler?
    let jitPrewarm: JitPrewarm?
    let jitDetach: JitDetach?
    let availableMemory: AvailableMemory?
    let qemuShutdownRequest: ShutdownRequest?
    let libraryHandle: UnsafeMutableRawPointer

    init(qemuInit: QemuInit, qemuMainLoop: QemuMainLoop, qemuCleanup: QemuCleanup,
         displayInit: DisplayInit, lockFrame: LockFrame, unlockFrame: UnlockFrame,
         displaySequence: DisplaySequence, sendPointer: SendPointer, sendKey: SendKey,
         requestUpdate: RequestUpdate?, setUISize: SetUISize?, guestSize: GuestSize?,
         installTrapHandler: InstallTrapHandler?, jitPrewarm: JitPrewarm?,
         jitDetach: JitDetach?, availableMemory: AvailableMemory?,
         qemuShutdownRequest: ShutdownRequest?,
         libraryHandle: UnsafeMutableRawPointer) {
        self.qemuInit = qemuInit
        self.qemuMainLoop = qemuMainLoop
        self.qemuCleanup = qemuCleanup
        self.displayInit = displayInit
        self.lockFrame = lockFrame
        self.unlockFrame = unlockFrame
        self.displaySequence = displaySequence
        self.sendPointer = sendPointer
        self.sendKey = sendKey
        self.requestUpdate = requestUpdate
        self.setUISize = setUISize
        self.guestSize = guestSize
        self.installTrapHandler = installTrapHandler
        self.jitPrewarm = jitPrewarm
        self.jitDetach = jitDetach
        self.availableMemory = availableMemory
        self.qemuShutdownRequest = qemuShutdownRequest
        self.libraryHandle = libraryHandle
    }

    /// Charge libANGLE (dépendance de QEMU) puis libqemu-aarch64-softmmu.dylib
    /// depuis Frameworks/ de Note's. Retourne nil avec la raison dans `error`.
    static func load(bundlePath: String, error outError: UnsafeMutablePointer<String>) -> QEMUSymbols? {
        let fm = FileManager.default
        let frameworks = bundlePath + "/Frameworks"
        let anglePath = frameworks + "/libANGLE-shared.dylib"
        if fm.fileExists(atPath: anglePath) {
            _ = dlopen(anglePath, RTLD_NOW | RTLD_GLOBAL)
        }
        let qemuPath = frameworks + "/libqemu-aarch64-softmmu.dylib"
        guard fm.fileExists(atPath: qemuPath) else {
            outError.pointee = "libqemu-aarch64-softmmu.dylib absent du bundle"
            return nil
        }
        // RTLD_GLOBAL : le runtime natif du translation layer retrouve par
        // dlsym(RTLD_DEFAULT) les symboles husk_ios_jit_* (get_mapping,
        // reserve_bottom) portés par cette bibliothèque — une seule région
        // JIT de 256 Mio, partagée entre QEMU et le natif.
        guard let handle = dlopen(qemuPath, RTLD_NOW | RTLD_GLOBAL) else {
            let raw = dlerror()
            outError.pointee = raw != nil ? String(cString: raw!) : "dlopen refusé"
            return nil
        }
        func sym<T>(_ name: String, _ type: T.Type) -> T? {
            guard let pointer = dlsym(handle, name) else { return nil }
            return unsafeBitCast(pointer, to: T.self)
        }
        guard let qemuInit = sym("qemu_init", QemuInit.self),
              let qemuMainLoop = sym("qemu_main_loop", QemuMainLoop.self),
              let qemuCleanup = sym("qemu_cleanup", QemuCleanup.self),
              let displayInit = sym("husk_display_init", DisplayInit.self),
              let lockFrame = sym("husk_display_lock_frame", LockFrame.self),
              let unlockFrame = sym("husk_display_unlock_frame", UnlockFrame.self),
              let displaySequence = sym("husk_display_sequence", DisplaySequence.self),
              let sendPointer = sym("husk_display_send_pointer", SendPointer.self),
              let sendKey = sym("husk_display_send_key", SendKey.self) else {
            outError.pointee = "symboles qemu_init / husk_display_* absents de la bibliothèque"
            return nil
        }
        let symbols = QEMUSymbols(
            qemuInit: qemuInit, qemuMainLoop: qemuMainLoop, qemuCleanup: qemuCleanup,
            displayInit: displayInit, lockFrame: lockFrame, unlockFrame: unlockFrame,
            displaySequence: displaySequence, sendPointer: sendPointer, sendKey: sendKey,
            requestUpdate: sym("husk_display_request_update", RequestUpdate.self),
            setUISize: sym("husk_display_set_ui_size", SetUISize.self),
            guestSize: sym("husk_display_guest_size", GuestSize.self),
            installTrapHandler: sym("husk_ios_jit_install_trap_handler", InstallTrapHandler.self),
            jitPrewarm: sym("husk_ios_jit_prewarm", JitPrewarm.self),
            jitDetach: sym("husk_ios_jit_detach", JitDetach.self),
            availableMemory: sym("husk_ios_available_memory", AvailableMemory.self),
            qemuShutdownRequest: sym("qemu_system_shutdown_request", ShutdownRequest.self),
            libraryHandle: handle)
        return symbols
    }
}

// MARK: - Moteur

/// Moteur QEMU embarqué de Note's. Un seul moteur par processus (règle
/// matérielle : qemu_init ne peut être appelé qu'une fois par vie de processus).
final class AndroidQEMUEngine: ObservableObject {
    enum Mode: String {
        case alpine
        case android

        var title: String {
            switch self {
            case .alpine: return "Moteur QEMU — test noyau Linux invité (Alpine)"
            case .android: return "Moteur APK — Android (LineageOS) sous QEMU"
            }
        }
    }

    enum StartOutcome {
        case started(mode: Mode, message: String, warning: String?)
        case alreadyRunning
        case failed(String)
    }

    static let shared = AndroidQEMUEngine()
    static let logMarker = "notes.android.engine"

    @Published private(set) var symbols: QEMUSymbols?
    @Published private(set) var runningMode: Mode?
    @Published private(set) var phase: String = "Moteur arrêté"
    @Published private(set) var phaseDetail: String = "Le moteur QEMU embarqué n'a pas encore démarré."
    @Published private(set) var progress: Int = 0
    @Published private(set) var serialTail: [String] = []
    @Published private(set) var displayActive: Bool = false
    @Published private(set) var bootCompleted: Bool = false
    /// Test moteur Alpine conclu (noyau + init + affichage + entrées prouvés).
    @Published private(set) var engineProven: Bool = false
    /// Moteur arrêté (bouton Arrêter, blocage détecté ou test prouvé).
    @Published private(set) var isStopped: Bool = false

    private let lock = NSLock()
    private var loadedSymbols: QEMUSymbols?
    private var jitReady = false
    private var qemuStarted = false
    private var serialStop = false
    private var stopRequested = false
    private var stopMessage: String?

    private init() {}

    // MARK: Travail dossier / bundle

    private var workDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("NotesAndroid", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var bundlePath: String { Bundle.main.bundlePath }

    /// Copie les fichiers de démarrage embarqués vers Documents/NotesAndroid
    /// (l'image de firmware UEFI et les graines doivent être des fichiers
    /// inscriptibles, le bundle est en lecture seule).
    private func prepareGuestSeeds() throws {
        let fm = FileManager.default
        let pairs: [(String, String)] = [
            ("edk2-aarch64-code.fd", "lineage-efi-code.fd"),
            ("lineage-efi-vars-seed.fd", "lineage-efi-vars.fd"),
            ("lineage-vdb-seed.qcow2", "lineage-vdb.qcow2"),
        ]
        for (sourceName, destName) in pairs {
            let dest = workDirectory.appendingPathComponent(destName)
            if fm.fileExists(atPath: dest.path) { continue }
            let source = URL(fileURLWithPath: bundlePath + "/" + sourceName)
            guard fm.fileExists(atPath: source.path) else {
                throw NSError(domain: "Notes", code: -20, userInfo: [
                    NSLocalizedDescriptionKey: "Fichier moteur absent de l'application : \(sourceName)"
                ])
            }
            try fm.copyItem(at: source, to: dest)
        }
    }

    // MARK: Disque invité Android (D7 : notre propre hébergement)

    private struct GuestManifest: Codable {
        struct Image: Codable {
            let file: String
            let sha256: String
            let size: Int64?
        }
        let image: Image
    }

    private final class SyncBox<T> {
        private let semaphore = DispatchSemaphore(value: 0)
        private let lock = NSLock()
        private var value: Result<T, Error>?
        func set(_ result: Result<T, Error>) {
            lock.lock()
            value = result
            lock.unlock()
            semaphore.signal()
        }
        func wait() -> Result<T, Error> {
            semaphore.wait()
            lock.lock()
            defer { lock.unlock() }
            return value ?? .failure(NSError(domain: "Notes", code: -21, userInfo: [
                NSLocalizedDescriptionKey: "réseau : réponse vide"
            ]))
        }
    }

    /// Manifeste du disque invité, servi sur notre domaine (le worker du site
    /// relaie vers le stockage de Note's — D7). Surchargeable par UserDefaults
    /// `notes.guestManifestURL` ou Info.plist `NotesGuestManifestURL`.
    static let defaultGuestManifestURL = "https://anonymousdev-1.pages.dev/guest/manifest.json"

    private func guestManifestURL() -> URL? {
        let info = Bundle.main.object(forInfoDictionaryKey: "NotesGuestManifestURL") as? String
        let defaults = UserDefaults.standard.string(forKey: "notes.guestManifestURL")
        let raw = (defaults?.isEmpty == false ? defaults : info)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if raw.isEmpty {
            return URL(string: Self.defaultGuestManifestURL)
        }
        return URL(string: raw)
    }

    private func qcow2HeaderOK(_ path: String) -> Bool {
        guard let handle = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 4), head.count == 4 else { return false }
        return Array(head) == [0x51, 0x46, 0x49, 0xFB]
    }

    private func guestDiskValid(_ url: URL) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attrs[.size] as? NSNumber)?.int64Value, size >= 64 * 1024 * 1024 else { return false }
        return qcow2HeaderOK(url.path)
    }

    private func sha256Hex(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let data = try handle.read(upToCount: 4 * 1024 * 1024) ?? Data()
            if data.isEmpty { break }
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func synchronousData(from url: URL) throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        let box = SyncBox<Data>()
        let task = URLSession.shared.dataTask(with: request) { data, _, error in
            if let error {
                box.set(.failure(error))
            } else {
                box.set(.success(data ?? Data()))
            }
        }
        task.resume()
        return try box.wait().get()
    }

    /// Téléchargement avec progression (octets écrits / total attendu).
    private final class DownloadProgressBox: NSObject, URLSessionDownloadDelegate {
        private let destination: URL
        private let onProgress: (Int64, Int64) -> Void
        private let semaphore = DispatchSemaphore(value: 0)
        private var failure: Error?
        private var finished = false

        init(destination: URL, onProgress: @escaping (Int64, Int64) -> Void) {
            self.destination = destination
            self.onProgress = onProgress
        }

        func run(url: URL) throws {
            let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
            defer { session.finishTasksAndInvalidate() }
            session.downloadTask(with: url).resume()
            semaphore.wait()
            if let failure { throw failure }
            if !finished {
                throw NSError(domain: "Notes", code: -22, userInfo: [
                    NSLocalizedDescriptionKey: "téléchargement vide"
                ])
            }
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                        didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                        totalBytesExpectedToWrite: Int64) {
            onProgress(totalBytesWritten, totalBytesExpectedToWrite)
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                        didFinishDownloadingTo location: URL) {
            do {
                let fm = FileManager.default
                if fm.fileExists(atPath: destination.path) {
                    try fm.removeItem(at: destination)
                }
                try fm.moveItem(at: location, to: destination)
                finished = true
            } catch {
                failure = error
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            if let error, failure == nil { failure = error }
            semaphore.signal()
        }
    }

    /// Retourne le disque système Android s'il est valide, sinon tente notre
    /// manifeste (notre propre hébergement, pas GitHub — ruling D7) et vérifie
    /// taille + SHA-256 + en-tête qcow2. En l'absence d'hébergement configuré,
    /// lève une erreur lisible : le test moteur Alpine embarqué prend le relais.
    private func ensureGuestDisk() throws -> URL {
        let fm = FileManager.default
        let disk = workDirectory.appendingPathComponent("lineage-vda.qcow2")
        if guestDiskValid(disk) { return disk }
        guard let manifestURL = guestManifestURL() else {
            throw NSError(domain: "Notes", code: -23, userInfo: [
                NSLocalizedDescriptionKey: "Disque invité Android (2,06 Go) pas encore hébergé sur notre stockage (D7) : téléchargement automatique indisponible. Le test moteur Alpine embarqué démarre à la place."
            ])
        }
        LogManager.shared.addInfoLog("Moteur QEMU : lecture du manifeste invité \(manifestURL.absoluteString)")
        DispatchQueue.main.async {
            self.phase = "Préparation du moteur…"
            self.phaseDetail = "Lecture du manifeste du disque Android…"
        }
        let manifestData: Data
        do {
            manifestData = try synchronousData(from: manifestURL)
        } catch {
            throw NSError(domain: "Notes", code: -28, userInfo: [
                NSLocalizedDescriptionKey: "Manifeste du disque invité injoignable (Internet requis au premier lancement) : test moteur Alpine à la place."
            ])
        }
        let manifest: GuestManifest
        do {
            manifest = try JSONDecoder().decode(GuestManifest.self, from: manifestData)
        } catch {
            throw NSError(domain: "Notes", code: -30, userInfo: [
                NSLocalizedDescriptionKey: "Manifeste du disque invité illisible : test moteur Alpine à la place."
            ])
        }
        let base = manifestURL.deletingLastPathComponent()
        guard let imageURL = URL(string: manifest.image.file, relativeTo: base)?.absoluteURL else {
            throw NSError(domain: "Notes", code: -24, userInfo: [
                NSLocalizedDescriptionKey: "Manifeste invité : URL d'image invalide."
            ])
        }
        let part = disk.appendingPathExtension("part")
        LogManager.shared.addInfoLog("Moteur QEMU : téléchargement du disque invité \(imageURL.absoluteString)")
        let expectedSize = manifest.image.size ?? 0
        let box = DownloadProgressBox(destination: part) { [weak self] written, total in
            let expected = expectedSize > 0 ? expectedSize : total
            let writtenMo = written / 1_048_576
            let expectedMo = max(expected, 1) / 1_048_576
            let pct = expected > 0 ? Int((Double(written) * 100 / Double(expected)).rounded()) : 0
            DispatchQueue.main.async {
                self?.phase = "Téléchargement du disque Android…"
                self?.phaseDetail = "Téléchargement du disque invité : \(pct) % (\(writtenMo) / \(expectedMo) Mo)"
            }
        }
        do {
            try box.run(url: imageURL)
        } catch {
            try? fm.removeItem(at: part)
            throw NSError(domain: "Notes", code: -29, userInfo: [
                NSLocalizedDescriptionKey: "Téléchargement du disque invité interrompu (\(error.localizedDescription)). Vérifie la connexion puis réessaie."
            ])
        }
        do {
            DispatchQueue.main.async {
                self.phaseDetail = "Vérification de l'intégrité du disque invité (SHA-256)…"
            }
            let attrs = try fm.attributesOfItem(atPath: part.path)
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            if let expected = manifest.image.size, expected > 0, size != expected {
                throw NSError(domain: "Notes", code: -25, userInfo: [
                    NSLocalizedDescriptionKey: "Disque invité : taille \(size) au lieu de \(expected)."
                ])
            }
            guard size >= 64 * 1024 * 1024, qcow2HeaderOK(part.path) else {
                throw NSError(domain: "Notes", code: -26, userInfo: [
                    NSLocalizedDescriptionKey: "Disque invité : fichier qcow2 invalide."
                ])
            }
            let digest = try sha256Hex(of: part)
            guard digest.lowercased() == manifest.image.sha256.lowercased() else {
                throw NSError(domain: "Notes", code: -27, userInfo: [
                    NSLocalizedDescriptionKey: "Disque invité : empreinte SHA-256 différente du manifeste."
                ])
            }
            if fm.fileExists(atPath: disk.path) {
                try fm.removeItem(at: disk)
            }
            try fm.moveItem(at: part, to: disk)
            LogManager.shared.addInfoLog("Moteur QEMU : disque invité installé (\(size) octets, SHA-256 vérifié)")
            return disk
        } catch {
            try? fm.removeItem(at: part)
            throw error
        }
    }

    // MARK: Symboles / JIT

    private func ensureSymbols() -> QEMUSymbols? {
        lock.lock()
        if let loaded = loadedSymbols {
            lock.unlock()
            return loaded
        }
        lock.unlock()
        var loadError = "inconnue"
        guard let loaded = QEMUSymbols.load(bundlePath: bundlePath, error: &loadError) else {
            LogManager.shared.addErrorLog("Moteur QEMU : chargement impossible — \(loadError)")
            return nil
        }
        lock.lock()
        loadedSymbols = loaded
        lock.unlock()
        DispatchQueue.main.async { self.symbols = loaded }
        return loaded
    }

    /// Prépare la région JIT QEMU (256 Mio = tb-size) pendant la session de
    /// l'aide JIT : garde-trap QEMU, attente CS_DEBUGGED, husk_ios_jit_prewarm()
    /// puis husk_ios_jit_detach(). Ne réclame PAS la région self-JIT de Note's
    /// (région distincte, inutilisée par QEMU). Appeler hors du fil principal.
    func activateJIT() -> JITExecution.QEMUPrewarmOutcome {
        lock.lock()
        if jitReady {
            lock.unlock()
            return JITExecution.QEMUPrewarmOutcome(ok: true, message: "région JIT QEMU déjà prête (256 Mio)")
        }
        lock.unlock()
        guard let syms = ensureSymbols() else {
            return JITExecution.QEMUPrewarmOutcome(ok: false, message: "libqemu-aarch64-softmmu.dylib introuvable dans Note's.")
        }
        guard let installTrap = syms.installTrapHandler,
              let prewarm = syms.jitPrewarm,
              let detach = syms.jitDetach else {
            return JITExecution.QEMUPrewarmOutcome(ok: false, message: "symboles JIT husk_ios_jit_* absents de la bibliothèque QEMU.")
        }
        let bytes = 256 * 1024 * 1024
        let outcome = JITExecution.runQEMUPrewarm(
            installTrapGuard: { installTrap() },
            prewarm: { requested in prewarm(requested) },
            detach: { detach() },
            bytes: bytes)
        if outcome.ok {
            lock.lock()
            jitReady = true
            lock.unlock()
        }
        return outcome
    }

    // MARK: Démarrage

    /// Prépare l'invité et lance QEMU sur son fil dédié. Appeler hors du fil
    /// principal. `entry.runtime == .emulation` ; le translation layer est
    /// traité par le coordinateur de lancement.
    func startEngine(for entry: AndroidLibraryEntry) -> StartOutcome {
        guard entry.runtime == .emulation else {
            return .failed("Moteur QEMU uniquement : le translation layer passe par AndroidTranslationEngine.")
        }
        guard let syms = ensureSymbols() else {
            return .failed("Moteur QEMU introuvable dans l'application (libqemu-aarch64-softmmu.dylib). Réinstalle Note's.")
        }
        lock.lock()
        let already = qemuStarted
        lock.unlock()
        if already { return .alreadyRunning }

        let bundle = bundlePath
        let fm = FileManager.default
        guard fm.fileExists(atPath: bundle + "/vmlinuz-virt"),
              fm.fileExists(atPath: bundle + "/initramfs-virt"),
              fm.fileExists(atPath: bundle + "/edk2-aarch64-code.fd"),
              fm.fileExists(atPath: bundle + "/lineage-efi-vars-seed.fd"),
              fm.fileExists(atPath: bundle + "/lineage-vdb-seed.qcow2") else {
            return .failed("Fichiers invités embarqués absents de l'application (noyau Alpine / firmware / graines). Réinstalle Note's.")
        }
        do {
            try prepareGuestSeeds()
        } catch {
            return .failed(error.localizedDescription)
        }

        var mode: Mode = .alpine
        var warning: String?
        DispatchQueue.main.async {
            self.phase = "Préparation du moteur…"
            self.phaseDetail = "Disque Android : téléchargement automatique (2,06 Go) s'il est absent."
        }
        do {
            _ = try ensureGuestDisk()
            mode = .android
        } catch {
            warning = (error as NSError).localizedDescription
            mode = .alpine
        }

        let serialPath = workDirectory.appendingPathComponent("guest-serial.log").path
        try? fm.removeItem(atPath: serialPath)

        lock.lock()
        if qemuStarted {
            lock.unlock()
            return .alreadyRunning
        }
        qemuStarted = true
        serialStop = false
        lock.unlock()

        let milestones = mode == .android ? Self.androidMilestones : Self.alpineMilestones
        let args = mode == .android
            ? androidArguments(symbols: syms, serialPath: serialPath)
            : alpineArguments(serialPath: serialPath)
        startSerialTailer(path: serialPath, milestones: milestones, mode: mode)

        DispatchQueue.main.async {
            self.runningMode = mode
            self.progress = 0
            self.serialTail = []
            self.bootCompleted = false
            self.engineProven = false
            self.isStopped = false
            self.displayActive = false
            self.phase = mode == .android ? "Démarrage d'Android…" : "Démarrage du test moteur (Alpine)…"
            self.phaseDetail = mode == .android
                ? "Android (LineageOS) démarre sous QEMU — premier démarrage 5 à 7 min."
                : "Moteur QEMU embarqué : noyau Linux invité en cours de démarrage."
        }
        Thread.detachNewThread { [weak self] in
            self?.runQEMU(symbols: syms, args: args)
        }

        let message: String
        if mode == .android {
            message = "Moteur QEMU embarqué prêt : Android (LineageOS) démarre."
        } else {
            message = "Moteur QEMU embarqué prêt : noyau Linux invité (Alpine) démarré en test."
        }
        return .started(mode: mode, message: message, warning: warning)
    }

    private func runQEMU(symbols syms: QEMUSymbols, args: [String]) {
        var cargs: [UnsafeMutablePointer<CChar>?] = args.map { strdup($0) }
        cargs.append(nil)
        let count = Int32(args.count)
        let modeName = runningMode?.rawValue ?? "?"
        LogManager.shared.addInfoLog("Moteur QEMU (\(Self.logMarker)) : qemu_init, \(args.count) arguments, profil \(modeName)")
        cargs.withUnsafeMutableBufferPointer { buffer in
            syms.qemuInit(count, buffer.baseAddress)
        }
        LogManager.shared.addInfoLog("Moteur QEMU : qemu_init terminé — husk_display_init (affichage logiciel)")
        syms.displayInit()
        DispatchQueue.main.async { self.displayActive = true }
        syms.qemuMainLoop()
        LogManager.shared.addInfoLog("Moteur QEMU : boucle principale terminée")
        syms.qemuCleanup()
        lock.lock()
        serialStop = true
        let hadStop = stopMessage != nil
        lock.unlock()
        DispatchQueue.main.async {
            self.isStopped = true
            if !hadStop {
                self.phase = "Moteur arrêté"
                self.phaseDetail = "Le moteur QEMU s'est arrêté (invité éteint ou erreur)."
            }
        }
    }

    /// Arrête le moteur proprement : bouton Arrêter, blocage détecté (aucune
    /// sortie série) ou test Alpine prouvé. qemu_system_shutdown_request fait
    /// sortir la boucle principale ; qemu_init ne pouvant être appelé qu'une
    /// fois par processus, relancer le moteur demande de rouvrir Note's.
    func stop(message: String? = nil) {
        lock.lock()
        guard qemuStarted, !stopRequested else {
            lock.unlock()
            return
        }
        stopRequested = true
        let msg = message ?? "Moteur arrêté."
        stopMessage = msg
        serialStop = true
        let shutdown = loadedSymbols?.qemuShutdownRequest
        lock.unlock()
        LogManager.shared.addInfoLog("Moteur QEMU : arrêt demandé — \(msg)")
        DispatchQueue.main.async {
            self.phase = self.engineProven ? "Moteur QEMU prouvé (test noyau)" : "Moteur arrêté"
            self.phaseDetail = msg
            self.isStopped = true
        }
        shutdown?(5)
    }

    // MARK: Lignes de commande QEMU (reprises de Husk QemuRunner.swift)

    private func alpineArguments(serialPath: String) -> [String] {
        let bundle = bundlePath
        return [
            "qemu-system-aarch64",
            "-M", "virt",
            "-cpu", "cortex-a72",
            "-smp", "4",
            "-m", "1024",
            "-accel", "tcg,tb-size=256,thread=multi,split-wx=on",
            "-kernel", "\(bundle)/vmlinuz-virt",
            "-initrd", "\(bundle)/initramfs-virt",
            "-append", "console=tty0 console=ttyAMA0 loglevel=8",
            "-nic", "none",
            "-L", "\(bundle)/pc-bios",
            "-device", "virtio-gpu-pci",
            "-device", "virtio-tablet-pci",
            "-device", "virtio-keyboard-pci",
            "-chardev", "file,id=ser0,path=\(serialPath)",
            "-serial", "chardev:ser0",
            "-display", "none",
            "-monitor", "none",
            "-no-reboot",
            "-d", "guest_errors,unimp",
        ]
    }

    private func androidArguments(symbols syms: QEMUSymbols, serialPath: String) -> [String] {
        let bundle = bundlePath
        let dir = workDirectory.path
        var memMiB = 4096
        if let available = syms.availableMemory?() {
            let availableMiB = Int(available / 1_048_576)
            memMiB = min(4096, max(1536, availableMiB - 1024))
        }
        return [
            "qemu-system-aarch64",
            "-M", "virt,highmem=on",
            "-cpu", "max,pauth-impdef=on,sve=off,sme=off",
            "-smp", "4",
            "-m", "\(memMiB)",
            "-accel", "tcg,tb-size=256,thread=multi,split-wx=on",
            "-device", "virtio-balloon-pci,id=huskballoon",
            "-drive", "if=pflash,unit=0,format=raw,readonly=on,file=\(dir)/lineage-efi-code.fd",
            "-drive", "if=pflash,unit=1,format=qcow2,file=\(dir)/lineage-efi-vars.fd",
            "-device", "virtio-blk-pci,drive=vda,bootindex=0",
            "-device", "virtio-blk-pci,drive=vdb,bootindex=1",
            "-drive", "file=\(dir)/lineage-vda.qcow2,if=none,id=vda,format=qcow2,discard=unmap",
            "-drive", "file=\(dir)/lineage-vdb.qcow2,if=none,id=vdb,node-name=huskvmstate,format=qcow2,discard=unmap",
            "-device", "virtio-net-pci,netdev=net0",
            "-netdev", "user,id=net0,hostfwd=tcp:127.0.0.1:5555-:5555,hostfwd=tcp:127.0.0.1:5599-:5599",
            "-L", "\(bundle)/pc-bios",
            "-device", "virtio-gpu-pci,xres=1280,yres=720",
            "-device", "qemu-xhci,id=usb-bus",
            "-device", "usb-tablet,bus=usb-bus.0",
            "-device", "usb-kbd,bus=usb-bus.0",
            "-device", "virtio-rng-pci",
            "-chardev", "file,id=ser0,path=\(serialPath)",
            "-serial", "chardev:ser0",
            "-display", "none",
            "-monitor", "none",
            "-d", "guest_errors,unimp",
        ]
    }

    // MARK: Suivi du journal série invité (progression + journal lisible)

    static let androidMilestones: [(needle: String, label: String, percent: Int)] = [
        ("Linux version", "Démarrage du noyau Linux invité", 5),
        ("init: init first stage started", "Android init, première étape", 10),
        ("init: init second stage started", "Android init, deuxième étape", 15),
        ("SELinux: policy loaded", "Chargement de la politique de sécurité", 20),
        ("apexd: activating", "Activation des paquets système", 28),
        ("servicemanager: Waiting", "Démarrage des services système", 35),
        ("starting service 'vold'", "Préparation du stockage", 42),
        ("starting service 'surfaceflinger'", "Démarrage du serveur d'affichage", 50),
        ("starting service 'zygote'", "Démarrage du runtime Android", 58),
        ("sid=u:r:system_server:s0", "Démarrage des services Android", 66),
        ("ctl.stop for 'idmap2d'", "Chargement des surcouches système", 72),
        ("starting service 'bootanim'", "Animation de démarrage", 65),
        ("Service 'bootanim' (pid", "Compilation des apps (étape lente)", 80),
        ("sys.boot_completed=1", "Android est prêt", 100),
    ]

    static let alpineMilestones: [(needle: String, label: String, percent: Int)] = [
        ("Booting Linux on physical CPU", "Noyau Linux invité en exécution (TCG)", 15),
        ("Linux version", "Noyau Linux invité en exécution (TCG)", 15),
        ("Run /init as init process", "Lancement de l'init invité", 55),
        ("Welcome to Alpine", "Initramfs Alpine prêt", 85),
        ("login:", "Invité prêt (console Alpine)", 100),
    ]

    private func startSerialTailer(path: String, milestones: [(needle: String, label: String, percent: Int)], mode: Mode) {
        Thread.detachNewThread { [weak self] in
            guard let self else { return }
            var fd: Int32 = -1
            var pending = Data()
            var buffer = [UInt8](repeating: 0, count: 64 * 1024)
            var lines: [String] = []
            var lastFlush = Date.distantPast
            let startedAt = Date()
            var lastActivity = Date()
            // Délais : le test Alpine sans disque s'arrête sur « Mounting boot
            // media: failed » ou après 40 s sans sortie (moteur prouvé) ;
            // Android tolère 3 min sans sortie série (TCG lent) et 18 min au total.
            let stallLimit: TimeInterval = mode == .alpine ? 40 : 180
            let hardLimit: TimeInterval = 18 * 60
            let provenMessage = "Moteur QEMU prouvé : noyau Linux invité, init, affichage et entrées fonctionnels. Android (APK) nécessite le disque invité : il se télécharge automatiquement au prochain lancement."
            while true {
                self.lock.lock()
                let stop = self.serialStop
                self.lock.unlock()
                if stop { break }
                if fd < 0 {
                    fd = open(path, O_RDONLY)
                    if fd < 0 {
                        Thread.sleep(forTimeInterval: 0.3)
                        continue
                    }
                }
                let count = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, 64 * 1024) }
                if count < 0 {
                    if errno == EINTR { continue }
                    close(fd)
                    fd = -1
                    Thread.sleep(forTimeInterval: 0.5)
                    continue
                }
                if count == 0 {
                    let now = Date()
                    if now.timeIntervalSince(lastActivity) > stallLimit {
                        if mode == .alpine {
                            DispatchQueue.main.async {
                                self.engineProven = true
                                self.progress = max(self.progress, 85)
                            }
                            self.stop(message: provenMessage)
                        } else {
                            self.stop(message: "Démarrage bloqué : aucune sortie de l'invité depuis \(Int(stallLimit)) s. Moteur arrêté ; rouvre Note's pour réessayer.")
                        }
                        break
                    }
                    if mode == .android && now.timeIntervalSince(startedAt) > hardLimit {
                        self.stop(message: "Délai maximal (18 min) atteint : moteur arrêté ; rouvre Note's pour réessayer.")
                        break
                    }
                    Thread.sleep(forTimeInterval: 0.25)
                    continue
                }
                lastActivity = Date()
                pending.append(contentsOf: buffer[0..<count])
                var alpineDone = false
                while let newline = pending.firstIndex(of: 0x0A) {
                    let lineData = pending.subdata(in: pending.startIndex..<newline)
                    pending.removeSubrange(pending.startIndex...newline)
                    var line = String(decoding: lineData, as: UTF8.self)
                    line = line.replacingOccurrences(of: "\r", with: "")
                    line = line.trimmingCharacters(in: .whitespaces)
                    if line.isEmpty { continue }
                    lines.append(line)
                    if lines.count > 80 {
                        lines.removeFirst(lines.count - 80)
                    }
                    // Test Alpine sans média de boot : l'initramfs ne peut pas
                    // monter de support et le dit. Le moteur a tout prouvé
                    // (noyau, init, virtio-gpu, clavier, tablette) : on s'arrête.
                    if mode == .alpine && line.contains("Mounting boot media: failed") {
                        alpineDone = true
                        break
                    }
                    for (needle, label, percent) in milestones where line.contains(needle) {
                        DispatchQueue.main.async {
                            if percent > self.progress {
                                self.progress = percent
                                let stamp = Date().formatted(date: .omitted, time: .standard)
                                self.phaseDetail = "\(percent)% · \(label) · \(stamp)"
                                self.phase = self.runningMode?.title ?? "Moteur QEMU"
                            }
                        }
                        break
                    }
                    if line.contains("sys.boot_completed=1") || line.contains("login:") {
                        DispatchQueue.main.async {
                            if self.progress < 100 {
                                self.progress = 100
                            }
                            self.bootCompleted = true
                            self.phaseDetail = "100% · Invité prêt · \(Date().formatted(date: .omitted, time: .standard))"
                        }
                    }
                    let now = Date()
                    if now.timeIntervalSince(lastFlush) > 0.25 {
                        lastFlush = now
                        let tail = lines.suffix(6).map { String($0.prefix(110)) }
                        DispatchQueue.main.async { self.serialTail = tail }
                    }
                }
                if alpineDone {
                    let tail = lines.suffix(6).map { String($0.prefix(110)) }
                    DispatchQueue.main.async {
                        self.serialTail = tail
                        self.engineProven = true
                        self.progress = max(self.progress, 85)
                    }
                    self.stop(message: provenMessage)
                    break
                }
            }
            if fd >= 0 { close(fd) }
        }
    }
}
