//
//  AndroidLaunchViews.swift
//  Note's (StikKit)
//
//  Fiche d'un titre Android (infos, suppression, lancement) et vue de lancement
//  direct. Le moteur APK (émulation) est retiré depuis 2.8.4 : les apps
//  importées sont lancées uniquement avec le translation layer natif
//  (AndroidTranslationEngine / AndroidTranslationScreen). La région JIT de
//  256 Mio est préparée par AndroidTranslationJIT pendant la session de l'aide
//  JIT, puis le runtime natif démarre.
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
    @State private var confirmShare = false
    @State private var confirmPrivate = false
    @State private var shareError: String?

    /// Live copy so the extracted icon/name appear without reopening the sheet.
    private var current: AndroidLibraryEntry {
        library.entry(withID: entry.id) ?? entry
    }

    private var fileURL: URL {
        library.url(for: current)
    }

    /// Vrai si l'app est dans le dossier partagé (groupe d'apps).
    private var isShared: Bool { current.shared == true }

    private var shareFooter: String {
        if isShared {
            return "Cette app est dans le dossier partagé du groupe d'apps : elle est visible et lançable depuis Note's, Note's 2 et Note's 3. « Rendre privée » la remet dans la seule bibliothèque de cette app."
        }
        if library.canShare {
            return "« Convertir en app partagée » déplace l'APK (et ses OBB, son icône) dans le dossier partagé par Note's, Note's 2 et Note's 3 : l'app devient visible et lançable dans les trois, comme une app iOS partagée."
        }
        return "Le groupe d'apps de Note's est inaccessible : le partage entre Note's, Note's 2 et Note's 3 est impossible pour l'instant."
    }

    private var fileSizeText: String {
        let size = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }

    private var subtitle: String {
        current.format.uppercased() + (current.hasOBB ? " · OBB" : "") + " · Translation layer"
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

                Section(header: Text("Informations")) {
                    LabeledContentCompat("Fichier", value: current.fileName)
                    if current.package != "—" && !current.package.isEmpty {
                        LabeledContentCompat("Package", value: current.package)
                    }
                    LabeledContentCompat("Taille", value: fileSizeText)
                    LabeledContentCompat("Ajouté le", value: current.addedAt.formatted(date: .abbreviated, time: .shortened))
                    LabeledContentCompat("Stockage", value: isShared ? "Partagée (Note's, 2, 3)" : "Privée (cette app)")
                }

                Section(header: Text("Partage entre Note's"), footer: Text(shareFooter)) {
                    if isShared {
                        Button {
                            confirmPrivate = true
                        } label: {
                            Label("Rendre privée (cette app)", systemImage: "lock.fill")
                        }
                        .alert("Rendre privée ?", isPresented: $confirmPrivate) {
                            Button("Rendre privée") {
                                do {
                                    try library.makePrivate(id: current.id)
                                } catch {
                                    shareError = error.localizedDescription
                                }
                            }
                            Button("Annuler", role: .cancel) {}
                        } message: {
                            Text("\(current.name) revient dans la bibliothèque privée de cette app et disparaît de Note's, Note's 2 et Note's 3.")
                        }
                    } else if library.canShare {
                        Button {
                            confirmShare = true
                        } label: {
                            Label("Convertir en app partagée", systemImage: "person.2.fill")
                        }
                        .alert("Convertir en app partagée ?", isPresented: $confirmShare) {
                            Button("Convertir") {
                                do {
                                    try library.makeShared(id: current.id)
                                } catch {
                                    shareError = error.localizedDescription
                                }
                            }
                            Button("Annuler", role: .cancel) {}
                        } message: {
                            Text("\(current.fileName) passe dans le dossier partagé : l'app devient visible et lançable depuis Note's, Note's 2 et Note's 3.")
                        }
                    }
                }

                Section(footer: Text("Le code ARM64 64 bits de l'app tourne nativement dans Note's avec des couches Android à la place d'Android (bibliothèque C, Java, GL/Vulkan, audio, entrées).")) {
                    Button {
                        launchEntry = current
                    } label: {
                        Label("Lancer", systemImage: "play.fill")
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
            .alert("Partage impossible", isPresented: Binding(get: { shareError != nil }, set: { if !$0 { shareError = nil } })) {
                Button("OK", role: .cancel) { shareError = nil }
            } message: {
                Text(shareError ?? "")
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

    @Published var jitState: StepState = .pending
    @Published var engineState: StepState = .pending
    @Published var launchState: StepState = .pending
    @Published var translationPlan: AndroidTranslationPlan?
    /// Raison lisible quand l'APK n'est pas exécutable par le translation layer.
    @Published var unsupportedReason: String?
    @Published var entry: AndroidLibraryEntry

    init(entry: AndroidLibraryEntry) {
        self.entry = entry
    }

    /// Déroulé : 1) JIT si fichier d'appairage (région de traduction 256 Mio
    /// via husk_ios_jit_prewarm), 2) translation layer (analyse de l'APK, choix
    /// du moteur natif, écran CAMetalLayer/ANGLE), 3) écran affiché.
    func run() async {
        guard launchState != .running else { return }
        launchState = .running
        engineState = .pending
        unsupportedReason = nil
        // Version iOS 15 de Note's : libqemu et libANGLE (compilées pour iOS 15.5)
        // ne sont pas embarquées. On refuse proprement au lieu de lancer le TL.
        let frameworksDir = Bundle.main.privateFrameworksPath ?? (Bundle.main.bundlePath + "/Frameworks")
        let requiredLibs = ["libqemu-aarch64-softmmu.dylib", "libANGLE-shared.dylib"]
        if requiredLibs.contains(where: { !FileManager.default.fileExists(atPath: frameworksDir + "/" + $0) }) {
            let message = "Traduction Android indisponible dans cette version de Note's (bibliothèques iOS 15.5 ou plus absentes)."
            engineState = .failed(message)
            unsupportedReason = message
            launchState = .failed("Translation layer non démarré.")
            return
        }
        await enableJITIfNeeded()
        guard case .ok = jitState else {
            engineState = .failed("JIT requis pour l'exécution Android (TXM).")
            launchState = .failed("Translation layer non démarré : active le JIT (appairage + aide JIT) puis réessaie.")
            return
        }
        await runTranslation()
    }

    /// Translation layer : prépare l'app (APK/splits/OBB, analyse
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
            unsupportedReason = message
            launchState = .failed("Translation layer non démarré.")
        }
    }

    /// Active le JIT si un fichier d'appairage existe : l'aide JIT (processus
    /// séparé) attache le débogueur, sert universal.js, husk_ios_jit_prewarm()
    /// prépare la région 256 Mio du translation layer, puis husk_ios_jit_detach()
    /// détache. La région self-JIT de Note's n'est pas utilisée ici.
    private func enableJITIfNeeded() async {
        jitState = .running
        let hasPairing = FileManager.default.fileExists(atPath: PairingFileStore.url.path)
        guard hasPairing else {
            jitState = .warning("Aucun fichier d'appairage : JIT non activé. Importe un fichier d'appairage dans Outils › Appairage.")
            return
        }
        let outcome: AndroidTranslationJIT.Outcome = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let result = AndroidTranslationJIT.activate()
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
    @Environment(\.presentationMode) private var presentationMode

    init(entry: AndroidLibraryEntry) {
        self.entry = entry
        _coordinator = StateObject(wrappedValue: AndroidLaunchCoordinator(entry: entry))
    }

    private var launchDiagnosticText: String {
        var lines = ["Note's — lancement Android · \(coordinator.entry.name)"]
        lines.append("JIT : \(Self.stepText(coordinator.jitState))")
        lines.append("Translation layer : \(Self.stepText(coordinator.engineState))")
        lines.append("Démarrage : \(Self.stepText(coordinator.launchState))")
        if let why = coordinator.unsupportedReason { lines.append("Non pris en charge : \(why)") }
        return lines.joined(separator: "\n")
    }

    private static func stepText(_ state: AndroidLaunchCoordinator.StepState) -> String {
        switch state {
        case .pending: return "en attente"
        case .running: return "en cours…"
        case .ok(let message), .warning(let message), .failed(let message): return message
        }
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
                            Label("Translation layer (natif)", systemImage: "bolt.horizontal.circle")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }

                Section(header: Text("Lancement")) {
                    stepRow("JIT (si besoin)", state: coordinator.jitState)
                    stepRow("Translation layer", state: coordinator.engineState)
                    if coordinator.engineState.isBusy {
                        Text("Préparation de l'app (APK, analyse, moteur natif)…")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    stepRow("Démarrage de l'app", state: coordinator.launchState)
                }

                Section(header: Text("Diagnostic")) {
                    DiagnosticActionsRow(text: launchDiagnosticText, name: "lancement-android")
                }

                if let why = coordinator.unsupportedReason {
                    Section(header: Text("Non pris en charge")) {
                        Text(why)
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Le translation layer natif lance les APK à code ARM (64 bits, ou ARM 32 bits traduit) et les apps Java. L'ancien moteur APK (émulation) n'existe plus dans Note's depuis la 2.8.4.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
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
