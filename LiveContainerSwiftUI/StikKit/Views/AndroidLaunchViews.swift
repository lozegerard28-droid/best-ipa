//
//  AndroidLaunchViews.swift
//  Note's (StikKit)
//
//  Fiche d'un titre Android (infos, suppression, lancement) et vue de lancement
//  direct. L'exécution réelle (moteur QEMU ou translation layer) n'est pas
//  encore reliée à Note's (T11) : le choix de méthode et le téléchargement du
//  moteur sont masqués derrière `AndroidEngineFeature` (ruling R4) et la vue de
//  lancement l'indique clairement. Quand le moteur sera relié : activer le JIT
//  si un fichier d'appairage existe, puis démarrer avec la méthode choisie.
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

    private var subtitle: String {
        var text = current.format.uppercased() + (current.hasOBB ? " · OBB" : "")
        if AndroidEngineFeature.isRuntimeChoiceEnabled {
            text += " · " + current.runtime.shortName
        }
        return text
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
                            Text(subtitle)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }

                if AndroidEngineFeature.isRuntimeChoiceEnabled {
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
                    if !AndroidEngineFeature.isExecutionEnabled {
                        Text("Le moteur d'exécution Android (Moteur APK / Translation layer) n'est pas encore intégré : le lancement réel arrive dans une prochaine version. L'import, la vraie icône et le badge APK fonctionnent déjà.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Button {
                        launchEntry = current
                    } label: {
                        Label(AndroidEngineFeature.isRuntimeChoiceEnabled
                              ? "Lancer (\(current.runtime.shortName))"
                              : "Lancer",
                              systemImage: "play.fill")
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

// MARK: - Vue de lancement direct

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

    /// Message honnête tant que le moteur n'est pas relié (T11).
    static let notWiredMessage = "Le moteur d'exécution Android (Moteur APK / Translation layer) n'est pas encore intégré à Note's : l'app ne peut pas encore démarrer. Ton APK, sa vraie icône et son badge sont prêts ; le lancement réel arrive dans une prochaine version."

    @Published var jitState: StepState = .pending
    @Published var engineState: StepState = .pending
    @Published var launchState: StepState = .pending
    @Published var entry: AndroidLibraryEntry

    init(entry: AndroidLibraryEntry) {
        self.entry = entry
    }

    /// Drapeau T11 désactivé : pas de démarrage réel et pas de JIT inutile.
    /// Quand le moteur sera relié : 1) JIT si fichier d'appairage,
    /// 2) moteur de la méthode choisie, 3) démarrage de l'app.
    func run() async {
        guard launchState != .running else { return }
        guard AndroidEngineFeature.isExecutionEnabled else {
            launchState = .warning(Self.notWiredMessage)
            return
        }
        launchState = .running
        await enableJITIfNeeded()
        engineState = .pending
        // T11 : lancer ici le moteur de la méthode choisie, puis l'app.
        launchState = .warning(Self.notWiredMessage)
    }

    /// Active le JIT pour Note's si un fichier d'appairage existe (le JIT n'est
    /// pas requis pour l'import, seulement pour exécuter le moteur).
    private func enableJITIfNeeded() async {
        jitState = .running
        let hasPairing = FileManager.default.fileExists(atPath: PairingFileStore.url.path)
        guard hasPairing else {
            jitState = .warning("Aucun fichier d'appairage : JIT non activé. Importe un fichier d'appairage dans Outils › Appairage.")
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
            jitState = .failed("JIT non activé : \(error.localizedDescription) · \(JITDiagnostics.summary(outcome))")
        } else {
            jitState = .ok("JIT activé pour Note's · \(JITDiagnostics.summary(outcome))")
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
                            if AndroidEngineFeature.isRuntimeChoiceEnabled {
                                Label(coordinator.entry.runtime.displayName, systemImage: coordinator.entry.runtime.systemImage)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            } else {
                                Text(coordinator.entry.format.uppercased() + (coordinator.entry.hasOBB ? " · OBB" : ""))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }

                Section(header: Text("Lancement")) {
                    if AndroidEngineFeature.isExecutionEnabled {
                        stepRow("JIT (si besoin)", state: coordinator.jitState)
                        stepRow("Moteur — \(coordinator.entry.runtime.shortName)", state: coordinator.engineState)
                    }
                    stepRow("Démarrage de l'app", state: coordinator.launchState)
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
