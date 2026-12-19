//
//  AndroidLaunchViews.swift
//  Note's (StikKit)
//
//  Fiche d'un titre Android (méthode de lancement, infos, suppression),
//  paquet du moteur Husk (téléchargé et vérifié) et vue de lancement direct :
//  active le JIT si un fichier d'appairage existe, contrôle le paquet du
//  moteur pour la méthode choisie (Moteur APK / Translation layer) puis démarre.
//
//  Vit dans StikKit pour que Réglages › Android et la grille d'accueil
//  partagent les mêmes vues (et pour le type-check isolé de StikKit).
//

import SwiftUI
import UIKit

// MARK: - Fiche de détail

struct AndroidAppDetailSheet: View {
    let entry: AndroidLibraryEntry
    let onDelete: () -> Void
    @StateObject private var library = AndroidLibrary.shared
    @Environment(\.presentationMode) private var presentationMode
    @State private var showDeleteConfirm = false
    @State private var launchEntry: AndroidLibraryEntry?

    /// Live copy so the extracted icon/name/choice appear without reopening the sheet.
    private var current: AndroidLibraryEntry {
        library.entry(withID: entry.id) ?? entry
    }

    private var fileURL: URL {
        library.importDirectory.appendingPathComponent(current.fileName)
    }

    private var fileSizeText: String {
        let size = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }

    private var runtimeBinding: Binding<AndroidRuntime> {
        Binding(
            get: { current.runtime },
            set: { library.setRuntime($0, for: entry.id) }
        )
    }

    var body: some View {
        NavigationView {
            Form {
                Section {
                    HStack(spacing: 14) {
                        AndroidAppIconArtwork(entry: current, size: 64)
                            .shadow(color: Color.black.opacity(0.15), radius: 5, x: 0, y: 3)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(current.name).font(.headline)
                            Text(current.format.uppercased() + (current.hasOBB ? " · OBB" : "") + " · " + current.runtime.shortName)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }

                Section(header: Text("Méthode de lancement"),
                        footer: Text(current.runtime.detail)) {
                    Picker("Méthode", selection: runtimeBinding) {
                        ForEach(AndroidRuntime.allCases) { runtime in
                            Label(runtime.shortName, systemImage: runtime.systemImage).tag(runtime)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }

                Section(header: Text("Informations")) {
                    LabeledContentCompat("Fichier", value: current.fileName)
                    if current.package != "—" && !current.package.isEmpty {
                        LabeledContentCompat("Package", value: current.package)
                    }
                    LabeledContentCompat("Taille", value: fileSizeText)
                    LabeledContentCompat("Ajouté le", value: current.addedAt.formatted(date: .abbreviated, time: .shortened))
                }

                Section {
                    Button {
                        launchEntry = current
                    } label: {
                        Label("Lancer (\(current.runtime.shortName))", systemImage: "play.fill")
                    }
                    Button {
                        stikPresentShareSheet(items: [fileURL])
                    } label: {
                        Label("Partager le fichier", systemImage: "square.and.arrow.up")
                    }
                    Button(role: .destructive) {
                        showDeleteConfirm = true
                    } label: {
                        Label("Supprimer de la bibliothèque", systemImage: "trash")
                    }
                }
            }
            .navigationTitle("Android")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("OK") { presentationMode.wrappedValue.dismiss() }
                }
            }
            .alert("Supprimer ce titre ?", isPresented: $showDeleteConfirm) {
                Button("Supprimer", role: .destructive) {
                    try? FileManager.default.removeItem(at: fileURL)
                    onDelete()
                }
                Button("Annuler", role: .cancel) {}
            } message: {
                Text("Le fichier \(current.fileName) sera retiré de Note's.")
            }
            .fullScreenCover(item: $launchEntry) { entry in
                AndroidLaunchView(entry: entry)
            }
        }
        .navigationViewStyle(.stack)
    }
}

@available(iOS, introduced: 15.0, deprecated: 16.0)
fileprivate struct LabeledContentCompat: View {
    let label: String
    let value: String

    init(_ label: String, value: String) {
        self.label = label
        self.value = value
    }

    var body: some View {
        HStack {
            Text(label)
            Spacer()
            Text(value)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }
}

// MARK: - Paquet du moteur (téléchargement validé, à la demande)

final class AndroidEngineManager: ObservableObject {
    static let shared = AndroidEngineManager()

    enum EngineState {
        case notDownloaded
        case downloading
        case downloaded
    }

    @Published private(set) var state: EngineState
    @Published private(set) var progress: Double = 0
    @Published private(set) var statusText: String = ""
    @Published var lastError: String?

    private var downloadTask: URLSessionDownloadTask?
    private var engineObservation: NSKeyValueObservation?
    private static let engineAssetURL = URL(
        string: "https://api.github.com/repos/Leviidev/Husk/releases/assets/711925305"
    )!
    /// Taille officielle de Husk.ipa 3.4 (asset 711925305).
    private static let expectedMinimumSize: Int64 = 100_000_000

    private static var engineFileURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Android", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("HuskEngine.ipa")
    }

    private init() {
        state = Self.isValidEngine(at: Self.engineFileURL) ? .downloaded : .notDownloaded
    }

    var engineURL: URL { Self.engineFileURL }

    private static func isValidEngine(at url: URL) -> Bool {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        guard size >= expectedMinimumSize else { return false }
        // Un IPA est un ZIP : on vérifie qu'il contient bien le moteur Husk.
        guard let entries = LCZipListEntries(url.path) else { return false }
        return entries.contains { item in
            guard let name = item["name"] as? String else { return false }
            return name.contains("Husk.app/Frameworks/libqemu-aarch64-softmmu") ||
                name.contains("Husk.app/java-runtime/")
        }
    }

    func startDownload() {
        guard state != .downloading else { return }
        state = .downloading
        progress = 0
        statusText = "Connexion…"
        lastError = nil

        var request = URLRequest(url: Self.engineAssetURL, timeoutInterval: 60)
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        let task = URLSession.shared.downloadTask(with: request) { [weak self] location, response, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let error {
                    self.state = .notDownloaded
                    self.lastError = "Téléchargement impossible : \(error.localizedDescription)"
                    self.statusText = ""
                    return
                }
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                    let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                    self.state = .notDownloaded
                    self.lastError = "Le serveur a répondu \(code) au lieu du paquet du moteur."
                    self.statusText = ""
                    return
                }
                guard let location else {
                    self.state = .notDownloaded
                    self.lastError = "Réponse vide du serveur."
                    self.statusText = ""
                    return
                }
                do {
                    if FileManager.default.fileExists(atPath: Self.engineFileURL.path) {
                        try FileManager.default.removeItem(at: Self.engineFileURL)
                    }
                    try FileManager.default.moveItem(at: location, to: Self.engineFileURL)
                    guard Self.isValidEngine(at: Self.engineFileURL) else {
                        try? FileManager.default.removeItem(at: Self.engineFileURL)
                        self.state = .notDownloaded
                        self.lastError = "Le fichier téléchargé n'est pas un paquet moteur valide (ZIP incomplet ou corrompu)."
                        self.statusText = ""
                        return
                    }
                    self.state = .downloaded
                    self.statusText = "Paquet du moteur vérifié ✓"
                } catch {
                    self.state = .notDownloaded
                    self.lastError = error.localizedDescription
                    self.statusText = ""
                }
            }
        }
        let observation = task.progress.observe(\.fractionCompleted) { [weak self] p, _ in
            DispatchQueue.main.async {
                self?.progress = p.fractionCompleted
                self?.statusText = "Moteur : \(Int(p.fractionCompleted * 100)) %"
            }
        }
        engineObservation = observation
        downloadTask = task
        task.resume()
    }

    func cancelDownload() {
        downloadTask?.cancel()
        state = Self.isValidEngine(at: Self.engineFileURL) ? .downloaded : .notDownloaded
        statusText = ""
    }

    func deleteEngine() {
        try? FileManager.default.removeItem(at: Self.engineFileURL)
        state = .notDownloaded
        statusText = ""
    }

    var engineSizeText: String {
        let size = (try? FileManager.default.attributesOfItem(atPath: Self.engineFileURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }
}

// MARK: - Vue de lancement (méthode choisie + JIT si besoin)

@MainActor
final class AndroidLaunchCoordinator: ObservableObject {
    enum StepState: Equatable {
        case pending
        case running
        case ok(String)
        case warning(String)
        case failed(String)

        var isBusy: Bool { self == .running }
    }

    @Published var jitState: StepState = .pending
    @Published var engineState: StepState = .pending
    @Published var launchState: StepState = .pending
    @Published var entry: AndroidLibraryEntry

    init(entry: AndroidLibraryEntry) {
        self.entry = entry
    }

    /// 1) Active le JIT pour Note's si un fichier d'appairage existe (le JIT
    ///    n'est pas requis pour l'import, seulement pour exécuter le moteur).
    /// 2) Vérifie le paquet du moteur Husk pour la méthode choisie.
    func run() async {
        guard launchState != .running else { return }
        await enableJITIfNeeded()
        await checkEngine()
        switch entry.runtime {
        case .emulation:
            launchState = .warning("Le paquet du moteur (QEMU + LineageOS + ART) est prêt côté téléchargement, mais le moteur QEMU n'est pas encore relié à Note's dans cette version : l'app ne peut pas encore démarrer. L'icône réelle, le choix de la méthode et l'activation du JIT sont en place.")
        case .translation:
            launchState = .warning("Le translation layer (code ARM64 natif + couches Android) n'est pas encore embarqué dans Note's : l'app ne peut pas encore démarrer avec cette méthode. L'icône réelle, le choix de la méthode et l'activation du JIT sont en place.")
        }
    }

    private func enableJITIfNeeded() async {
        jitState = .running
        let hasPairing = FileManager.default.fileExists(atPath: PairingFileStore.url.path)
        guard hasPairing else {
            jitState = .warning("Aucun fichier d'appairage : JIT non activé. Importe un fichier d'appairage dans Outils › Fichier d'appairage.")
            return
        }
        let pid = Int(getpid())
        let bundleID = Bundle.main.bundleIdentifier
        let outcome: JITExecution.Outcome = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let result = JITExecution.run(
                    bundleID: bundleID,
                    pid: pid,
                    scriptData: nil,
                    scriptName: nil,
                    usesBackgroundRuntime: true,
                    onScriptReady: { _ in }
                )
                continuation.resume(returning: result)
            }
        }
        if let error = outcome.error {
            jitState = .failed("JIT non activé : \(error.localizedDescription)")
        } else {
            jitState = .ok("JIT activé pour Note's (débogueur attaché/détaché).")
        }
    }

    private func checkEngine() async {
        engineState = .running
        switch entry.runtime {
        case .emulation:
            let engine = AndroidEngineManager.shared
            switch engine.state {
            case .downloaded:
                engineState = .ok("Paquet du moteur 3.4 présent et vérifié (\(engine.engineSizeText)).")
            case .downloading:
                engineState = .warning("Téléchargement du moteur en cours (\(Int(engine.progress * 100)) %).")
            case .notDownloaded:
                engineState = .warning("Le paquet du moteur (~142 Mo) n'est pas encore téléchargé. Télécharge-le ci-dessous : il sera vérifié (taille + contenu ZIP).")
            }
        case .translation:
            engineState = .warning("Translation layer : aucun paquet à télécharger, le chargeur natif doit être intégré à Note's.")
        }
    }

    func retry() async {
        launchState = .pending
        await run()
    }
}

struct AndroidLaunchView: View {
    let entry: AndroidLibraryEntry
    @StateObject private var coordinator: AndroidLaunchCoordinator
    @StateObject private var engine = AndroidEngineManager.shared
    @Environment(\.presentationMode) private var presentationMode

    init(entry: AndroidLibraryEntry) {
        self.entry = entry
        _coordinator = StateObject(wrappedValue: AndroidLaunchCoordinator(entry: entry))
    }

    var body: some View {
        NavigationView {
            List {
                Section {
                    HStack(spacing: 14) {
                        AndroidAppIconArtwork(entry: entry, size: 64)
                            .shadow(color: Color.black.opacity(0.15), radius: 5, x: 0, y: 3)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(coordinator.entry.name).font(.headline)
                            Label(coordinator.entry.runtime.displayName, systemImage: coordinator.entry.runtime.systemImage)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }

                Section(header: Text("Lancement")) {
                    stepRow("JIT (si besoin)", state: coordinator.jitState)
                    stepRow("Moteur — \(coordinator.entry.runtime.shortName)", state: coordinator.engineState)
                    stepRow("Démarrage de l'app", state: coordinator.launchState)
                }

                if coordinator.entry.runtime == .emulation {
                    Section(header: Text("Paquet du moteur"),
                            footer: Text("Le paquet est contrôlé (réponse HTTP, taille, contenu ZIP) avant d'être accepté. Le moteur QEMU/LineageOS/ART sera relié à Note's dans une prochaine étape.")) {
                        HStack {
                            Label("Paquet du moteur 3.4 (QEMU + images invitées)",
                                  systemImage: engine.state == .downloaded ? "checkmark.seal.fill" : "arrow.down.circle")
                                .foregroundColor(engine.state == .downloaded ? .green : .secondary)
                            Spacer()
                            Text(engine.state == .downloaded ? engine.engineSizeText : (engine.state == .downloading ? "\(Int(engine.progress * 100)) %" : "Absent"))
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        if engine.state == .downloading {
                            ProgressView(value: engine.progress)
                            if !engine.statusText.isEmpty {
                                Text(engine.statusText).font(.caption).foregroundColor(.secondary)
                            }
                            Button(role: .cancel) {
                                engine.cancelDownload()
                            } label: {
                                Label("Annuler le téléchargement", systemImage: "xmark.circle")
                            }
                        } else if engine.state == .notDownloaded {
                            Button {
                                engine.startDownload()
                            } label: {
                                Label("Télécharger et vérifier le paquet (~142 Mo)", systemImage: "arrow.down.circle.fill")
                            }
                        } else {
                            Button {
                                Task { await coordinator.retry() }
                            } label: {
                                Label("Revérifier et réessayer", systemImage: "arrow.clockwise")
                            }
                        }
                        if let error = engine.lastError {
                            Text(error).font(.caption).foregroundColor(.red)
                        }
                    }
                }

                Section {
                    Button {
                        Task { await coordinator.retry() }
                    } label: {
                        Label("Réessayer", systemImage: "arrow.clockwise")
                    }
                    .disabled(coordinator.launchState.isBusy || coordinator.jitState.isBusy || coordinator.engineState.isBusy)
                }
            }
            .navigationTitle("Lancer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Fermer") { presentationMode.wrappedValue.dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
        .task {
            if coordinator.launchState == .pending {
                await coordinator.run()
            }
        }
    }

    @ViewBuilder
    private func stepRow(_ title: String, state: AndroidLaunchCoordinator.StepState) -> some View {
        HStack(alignment: .top, spacing: 10) {
            switch state {
            case .pending:
                Image(systemName: "circle").foregroundColor(.secondary)
            case .running:
                ProgressView().controlSize(.small)
            case .ok:
                Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
            case .warning:
                Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
            case .failed:
                Image(systemName: "xmark.octagon.fill").foregroundColor(.red)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                switch state {
                case .pending:
                    EmptyView()
                case .running:
                    Text("En cours…").font(.caption).foregroundColor(.secondary)
                case .ok(let message), .warning(let message), .failed(let message):
                    Text(message)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, 2)
    }
}
