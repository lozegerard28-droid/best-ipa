//
//  AndroidLaunchViews.swift
//  Note's (StikKit)
//
//  Fiche d'un titre Android (méthode de lancement, infos, suppression, lancement)
//  et vue de lancement direct. Le choix « Moteur APK / Translation layer » vit
//  dans Note's (ruling R4c) ; aucun téléchargement séparé, aucune UI Husk.
//  Depuis 2.6.0 : JIT QEMU (préparation 256 Mio via l'aide JIT) puis démarrage
//  du moteur QEMU embarqué (Android/LineageOS si le disque invité est présent,
//  sinon test moteur du noyau Linux invité Alpine). Depuis 2.7.0 : le
//  translation layer (M6) démarre aussi réellement — le code ARM64 de l'app
//  tourne nativement dans Note's sur le runtime natif de Husk 3.4, avec la même
//  région JIT de 256 Mio (AndroidTranslationEngine / AndroidTranslationScreen).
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
        current.format.uppercased() + (current.hasOBB ? " · OBB" : "") + " · " + current.runtime.shortName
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
                    if !AndroidEngineFeature.isExecutionEnabled {
                        Text("Le moteur d'exécution Android (Moteur APK / Translation layer) n'est pas encore intégré : le lancement réel arrive dans une prochaine version. L'import, la vraie icône et le badge APK fonctionnent déjà.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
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
                    // Suppression unique : la fiche, l'icône, le fichier importé
                    // et les OBB orphelins sont retirés par AndroidLibrary.remove.
                    library.remove(id: current.id)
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
    @Published var showEngine = false
    @Published var translationPlan: AndroidTranslationPlan?
    @Published var entry: AndroidLibraryEntry

    init(entry: AndroidLibraryEntry) {
        self.entry = entry
    }

    /// Déroulé réel (2.7.0) : 1) JIT si fichier d'appairage (région de
    /// traduction 256 Mio via husk_ios_jit_prewarm, partagée par les deux
    /// moteurs), 2) selon la méthode choisie : moteur QEMU embarqué (Moteur
    /// APK : Android/LineageOS si disque invité présent, sinon test moteur
    /// Alpine) ou runtime natif (Translation layer : analyse de l'APK, choix
    /// du moteur, écran CAMetalLayer/ANGLE), 3) écran affiché.
    func run() async {
        guard launchState != .running else { return }
        guard AndroidEngineFeature.isExecutionEnabled else {
            launchState = .warning(Self.notWiredMessage)
            return
        }
        launchState = .running
        engineState = .pending
        // Les deux méthodes ont besoin de mémoire exécutable : la région JIT
        // de 256 Mio est préparée par l'aide JIT (universal.js) puis partagée
        // entre QEMU et le runtime natif (husk_ios_jit_get_mapping).
        await enableJITIfNeeded()
        guard case .ok = jitState else {
            engineState = .failed("JIT requis pour l'exécution Android (TXM).")
            launchState = .failed("Moteur non démarré : active le JIT (appairage + aide JIT) puis réessaie.")
            return
        }
        if entry.runtime == .translation {
            await runTranslation()
            return
        }
        engineState = .running
        let entryToLaunch = entry
        let result: AndroidQEMUEngine.StartOutcome = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let outcome = AndroidQEMUEngine.shared.startEngine(for: entryToLaunch)
                continuation.resume(returning: outcome)
            }
        }
        switch result {
        case .started(let mode, let message, let warning):
            engineState = .ok(message)
            showEngine = true
            if let warning {
                launchState = .warning(warning)
            } else {
                launchState = .ok(mode == .android
                    ? "Android démarre : l'écran de l'invité est affiché."
                    : "Moteur QEMU embarqué démarré : l'écran invité est affiché.")
            }
        case .downloaded(let message):
            engineState = .ok(message)
            launchState = .warning("Moteur APK téléchargé et prêt. Appuie sur « Réessayer » pour lancer l'app : Android démarrera sans re-télécharger.")
        case .alreadyRunning:
            engineState = .ok("Moteur QEMU déjà lancé dans cette session (un seul moteur par processus).")
            showEngine = true
            launchState = .warning("Le moteur tourne déjà : redémarre Note's pour le relancer depuis zéro.")
        case .failed(let message):
            engineState = .failed(message)
            launchState = .failed("Moteur non démarré.")
        }
    }

    /// Translation layer (M6) : prépare l'app (APK/splits/OBB, analyse
    /// husk_tl_scan, choix du moteur) hors du fil principal puis ouvre l'écran
    /// du runtime natif. Message honnête si l'APK n'est pas exécutable nativement.
    private func runTranslation() async {
        engineState = .running
        let entryToLaunch = entry
        let outcome: AndroidTranslationEngine.PrepareOutcome = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let result = AndroidTranslationEngine.shared.prepare(for: entryToLaunch)
                continuation.resume(returning: result)
            }
        }
        switch outcome {
        case .ready(let plan):
            engineState = .ok("Translation layer · \(plan.engineName) — \(plan.engine.displayName)")
            translationPlan = plan
            launchState = .ok("Translation layer : \(entryToLaunch.name) démarre nativement (\(plan.engineName)).")
        case .failed(let message):
            engineState = .failed(message)
            launchState = .failed("Translation layer non démarré.")
        }
    }

    /// Active le JIT si un fichier d'appairage existe : l'aide
    /// JIT (processus séparé) attache le débogueur, sert universal.js,
    /// husk_ios_jit_prewarm() prépare la région de traduction 256 Mio, puis
    /// husk_ios_jit_detach() détache. La région self-JIT de Note's n'est pas
    /// utilisée par QEMU (régions distinctes).
    private func enableJITIfNeeded() async {
        jitState = .running
        let hasPairing = FileManager.default.fileExists(atPath: PairingFileStore.url.path)
        guard hasPairing else {
            jitState = .warning("Aucun fichier d'appairage : JIT non activé. Importe un fichier d'appairage dans Outils › Appairage.")
            return
        }
        let outcome: JITExecution.QEMUPrewarmOutcome = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let result = AndroidQEMUEngine.shared.activateJIT()
                continuation.resume(returning: result)
            }
        }
        if outcome.ok {
            jitState = .ok("JIT activé · \(outcome.message)")
        } else {
            jitState = .failed("JIT non activé : \(outcome.message)")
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
    @ObservedObject private var engine = AndroidQEMUEngine.shared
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
                    if AndroidEngineFeature.isExecutionEnabled {
                        stepRow("JIT (si besoin)", state: coordinator.jitState)
                        stepRow("Moteur — \(coordinator.entry.runtime.shortName)", state: coordinator.engineState)
                        if coordinator.engineState.isBusy {
                            Text(engine.phaseDetail)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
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
        .fullScreenCover(isPresented: $coordinator.showEngine) {
            AndroidEngineScreen(engine: AndroidQEMUEngine.shared)
        }
        .fullScreenCover(item: $coordinator.translationPlan) { plan in
            AndroidTranslationScreen(plan: plan, title: coordinator.entry.name)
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
