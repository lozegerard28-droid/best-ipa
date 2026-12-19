import Foundation
import SwiftUI

// MARK: - Lanceur Android : JIT + moteur, déclenché par un appui sur l'icône
//
// Chaîne : moteur présent ? (sinon téléchargement) → installation comme app
// invitée (une fois) → lancement avec JIT forcé. La méthode choisie à
// l'installation est mémorisée par titre ; l'appui suivant lance directement.

@MainActor
final class AndroidLauncher: ObservableObject {
    static let shared = AndroidLauncher()

    enum Phase: Equatable {
        case idle
        case downloadingEngine
        case installingEngine
        case launching
        case launched
        case failed(String)

        var isBusy: Bool {
            switch self {
            case .downloadingEngine, .installingEngine, .launching: return true
            default: return false
            }
        }

        var label: String {
            switch self {
            case .idle: return ""
            case .downloadingEngine: return "Téléchargement du moteur…"
            case .installingEngine: return "Préparation du moteur…"
            case .launching: return "Activation du JIT et lancement…"
            case .launched: return "Lancé."
            case .failed(let message): return "Échec : \(message)"
            }
        }
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var progress: Double = 0

    private static let engineGuestPathKey = "android.engineGuestBundlePath"

    private init() {}

    // MARK: Pipeline public

    func launch(entry: AndroidLibraryEntry) {
        guard phase.isBusy == false else { return }
        phase = .idle
        Task { await runPipeline(entry: entry) }
    }

    func reset() {
        guard !phase.isBusy else { return }
        phase = .idle
        progress = 0
    }

    private func runPipeline(entry: AndroidLibraryEntry) async {
        do {
            // 1. Moteur téléchargé ? (HuskEngine — le runtime Android complet)
            let engine = AndroidEngineManager.shared
            if engine.state == .notDownloaded {
                phase = .downloadingEngine
                progress = 0
                engine.startDownload()
                while engine.state == .downloading {
                    progress = engine.progress
                    try await Task.sleep(nanoseconds: 250_000_000)
                }
                guard engine.state == .downloaded else {
                    phase = .failed(engine.lastError ?? "Téléchargement du moteur impossible.")
                    return
                }
            }

            // 2. Installé comme app invitée ? (une seule fois)
            phase = .installingEngine
            let guestPath = try await installEngineGuestIfNeeded()

            // 3. Lancement avec JIT (la méthode choisie est déjà mémorisée ;
            //    le moteur ouvre le titre partagé si le transfert est accepté).
            phase = .launching
            let handoffURL = entry.fileURLInLibrary()
            try await launchGuest(guestPath: guestPath, openFile: handoffURL)

            phase = .launched
            LogManager.shared.addInfoLog("Android : « \(entry.name) » lancé avec le moteur (JIT demandé).")
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if phase == .launched { phase = .idle }
        } catch is CancellationError {
            phase = .idle
        } catch {
            LogManager.shared.addErrorLog("Android : lancement impossible — \(error.localizedDescription)")
            phase = .failed(error.localizedDescription)
        }
    }

    // MARK: Installation du moteur (app invitée, sans interface)

    private func engineGuestRelativePath() -> String? {
        guard let saved = UserDefaults.standard.string(forKey: Self.engineGuestPathKey) else { return nil }
        let model = DataManager.shared.model
        return model.apps.contains { $0.appInfo.relativeBundlePath == saved } ? saved : nil
    }

    private func installEngineGuestIfNeeded() async throws -> String {
        if let existing = engineGuestRelativePath() { return existing }

        let fm = FileManager.default
        let ipaURL = AndroidEngineManager.engineFileURL
        guard fm.fileExists(atPath: ipaURL.path) else {
            throw "Le moteur n'est pas téléchargé."
        }

        let workDir = fm.temporaryDirectory.appendingPathComponent("engine-install", isDirectory: true)
        if fm.fileExists(atPath: workDir.path) { try fm.removeItem(at: workDir) }
        try fm.createDirectory(at: workDir, withIntermediateDirectories: true)

        let progress = Progress.discreteProgress(totalUnitCount: 100)
        let extractResult = extract(ipaURL.path, workDir.path, progress)
        guard extractResult == 0 else {
            throw "Le moteur n'a pas pu être ouvert (IPA illisible)."
        }

        let payloadDir = workDir.appendingPathComponent("Payload", isDirectory: true)
        let contents = try fm.contentsOfDirectory(atPath: payloadDir.path)
        guard let appBundleName = contents.first(where: { $0.hasSuffix(".app") }) else {
            throw "Le moteur ne contient pas d'app."
        }

        let appFolder = payloadDir.appendingPathComponent(appBundleName)
        guard let newAppInfo = LCAppInfo(bundlePath: appFolder.path) else {
            throw "Impossible de lire les informations du moteur."
        }
        guard let bundleId = newAppInfo.bundleIdentifier() else {
            throw "Le moteur n'a pas d'identifiant valide."
        }

        // Réinstalle proprement si un ancien moteur traîne sur le disque.
        var relativePath = "\(bundleId.sanitizeNonACSII()).app"
        let outputFolder = LCPath.bundlePath.appendingPathComponent(relativePath)
        if fm.fileExists(atPath: outputFolder.path) {
            try fm.removeItem(at: outputFolder)
        }

        try fm.moveItem(at: appFolder, to: outputFolder)
        guard let installedInfo = LCAppInfo(bundlePath: outputFolder.path) else {
            throw "Le moteur a été installé mais reste illisible."
        }
        installedInfo.relativeBundlePath = relativePath

        // Signature (même chemin que l'installation classique de LiveContainer).
        let signError: String? = await withCheckedContinuation { continuation in
            installedInfo.patchExecAndSignIfNeed(completionHandler: { _, error in
                continuation.resume(returning: error)
            }, progressHandler: { _ in }, forceSign: false)
        }
        if let signError {
            LogManager.shared.addWarningLog("Moteur : signature signalée — \(signError)")
        }

        installedInfo.spoofSDKVersion = true
        installedInfo.installationDate = Date.now

        let model = DataManager.shared.model
        let newModel = LCAppModel(appInfo: installedInfo)
        model.apps.removeAll { $0.appInfo.relativeBundlePath == relativePath }
        model.apps.append(newModel)
        if let schemes = installedInfo.urlSchemes(), (schemes as NSArray).count > 0 {
            UserDefaults.lcShared().mutableArrayValue(forKey: "LCGuestURLSchemes")
                .addObjects(from: schemes as! [Any])
        }
        UserDefaults.standard.set(relativePath, forKey: Self.engineGuestPathKey)
        LogManager.shared.addInfoLog("Moteur Android installé (\(relativePath)).")
        return relativePath
    }

    // MARK: Lancement invité avec JIT

    private func launchGuest(guestPath: String, openFile: URL?) async throws {
        let model = DataManager.shared.model
        guard let app = model.apps.first(where: { $0.appInfo.relativeBundlePath == guestPath }) else {
            throw "Moteur introuvable dans la bibliothèque."
        }
        // file:// du titre : le moteur l'importe à l'ouverture si le transfert
        // est accepté ; sinon son ouverture classique se poursuit.
        try await app.runApp(multitask: nil, containerFolderName: nil, urlStr: openFile?.absoluteString, forceJIT: true)
    }
}

// MARK: - Extension bibliothèque (chemin du fichier importé)

extension AndroidLibraryEntry {
    func fileURLInLibrary() -> URL {
        AndroidLibrary.shared.importDirectory.appendingPathComponent(fileName)
    }
}

// MARK: - HUD d'état du lanceur (à présenter au-dessus de la grille)

struct AndroidLauncherStatusView: View {
    @ObservedObject var launcher = AndroidLauncher.shared
    let onRetry: () -> Void

    var body: some View {
        Group {
            if launcher.phase.isBusy || (launcher.phase != .idle) {
                HStack(spacing: 12) {
                    if launcher.phase.isBusy {
                        ProgressView(value: max(launcher.progress, 0.05))
                            .progressViewStyle(.linear)
                            .frame(maxWidth: 160)
                        Text(launcher.phase.label)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                            .lineLimit(2)
                    } else if case .failed(let message) = launcher.phase {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.orange)
                        Text(launcher.phase.label)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                            .lineLimit(3)
                        Button("Réessayer") {
                            launcher.reset()
                            onRetry()
                        }
                        .font(.footnote.bold())
                    } else {
                        Text(launcher.phase.label)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Capsule().fill(Color(.secondarySystemBackground)))
                .padding(.horizontal, 20)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: launcher.phase)
    }
}
