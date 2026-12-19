//
//  ModernAndroidView.swift
//  Note's (StikKit)
//
//  Bibliothèque Android intégrée à Note's : APK/XAPK/APKM/APKS + OBB, import
//  réel, stockage persistant, choix de la méthode de lancement (Moteur APK /
//  Translation layer, comme Husk) et vraie icône extraite de l'APK.
//

import SwiftUI
import UniformTypeIdentifiers
import UIKit

// MARK: - Drapeau de l'exécution Android (T20, ruling médiateur R4c)

/// Le choix « Moteur APK / Translation layer » est TOUJOURS visible dans Note's
/// (à l'import et dans la fiche de l'app) : toutes les fonctions de Husk vivent
/// dans Note's, sans interface Husk séparée et sans téléchargement d'IPA Husk.
/// Depuis 2.6.0, le moteur APK (QEMU embarqué, M3/M4) démarre réellement dans
/// Note's ; depuis 2.7.0, le translation layer (M6, runtime natif de Husk 3.4 :
/// le code ARM64 de l'app tourne nativement, sans invité) démarre lui aussi.
enum AndroidEngineFeature {
    static let isExecutionEnabled = true
}

// MARK: - Méthode de lancement (les deux solutions de Husk)

enum AndroidRuntime: String, Codable, CaseIterable, Identifiable {
    /// Android complet émulé sous QEMU (LineageOS + ART), comme Husk.
    case emulation
    /// Le code ARM64 de l'app tourne nativement, avec des couches Android à la place d'Android.
    case translation

    var id: String { rawValue }

    var shortName: String {
        switch self {
        case .emulation: return "Moteur APK"
        case .translation: return "Translation layer"
        }
    }

    var displayName: String {
        switch self {
        case .emulation: return "Moteur APK (émulation QEMU)"
        case .translation: return "Translation layer (natif)"
        }
    }

    var systemImage: String {
        switch self {
        case .emulation: return "cpu"
        case .translation: return "bolt.horizontal.circle"
        }
    }

    var detail: String {
        switch self {
        case .emulation:
            return "Android complet (LineageOS) émulé sous QEMU. Compatible avec le plus d'apps ; démarrage plus lent et gourmand en mémoire."
        case .translation:
            return "Le code ARM64 64 bits de l'app tourne nativement sur l'iPhone, avec des couches Android à la place d'Android (bibliothèque C, Java, GL/Vulkan, audio, entrées). Démarrage en quelques secondes ; expérimental."
        }
    }
}

struct AndroidLibraryEntry: Identifiable, Codable {
    var id: UUID
    var name: String
    var package: String
    var fileName: String
    var format: String       // apk / xapk / apkm / apks
    var addedAt: Date
    var hasOBB: Bool
    /// PNG file name inside Documents/Android/Icons, extracted from the APK.
    /// Optional so libraries saved by older versions still decode.
    var iconFileName: String? = nil
    /// Méthode choisie à l'import (`AndroidRuntime.rawValue`). Optionnelle pour
    /// décoder les bibliothèques enregistrées par les versions précédentes.
    var runtimeRaw: String? = nil
    /// Noms des fichiers OBB rattachés (dans Documents/Android). Optionnel pour
    /// décoder les bibliothèques enregistrées par les versions précédentes ;
    /// permet à la suppression unique de retirer aussi les OBB devenus orphelins.
    var obbFileNames: [String]? = nil

    var runtime: AndroidRuntime {
        get { runtimeRaw.flatMap(AndroidRuntime.init(rawValue:)) ?? .emulation }
        set { runtimeRaw = newValue.rawValue }
    }

    init(id: UUID, name: String, package: String, fileName: String, format: String,
         addedAt: Date, hasOBB: Bool, iconFileName: String? = nil, runtime: AndroidRuntime = .emulation,
         obbFileNames: [String]? = nil) {
        self.id = id
        self.name = name
        self.package = package
        self.fileName = fileName
        self.format = format
        self.addedAt = addedAt
        self.hasOBB = hasOBB
        self.iconFileName = iconFileName
        self.runtimeRaw = runtime.rawValue
        self.obbFileNames = obbFileNames
    }
}

// MARK: - Bibliothèque (persistée dans Documents/Android/library.json)

final class AndroidLibrary: ObservableObject {
    static let shared = AndroidLibrary()

    @Published private(set) var entries: [AndroidLibraryEntry] = []

    private let fileURL: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Android", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("library.json")
    }()

    private var iconJobs = Set<UUID>()
    private var iconFailures = Set<UUID>()

    private init() {
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([AndroidLibraryEntry].self, from: data) {
            entries = decoded
        }
        DispatchQueue.main.async { [weak self] in
            self?.prepareMissingIcons()
        }
    }

    var importDirectory: URL {
        fileURL.deletingLastPathComponent()
    }

    var iconsDirectory: URL {
        let dir = importDirectory.appendingPathComponent("Icons", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func iconURL(for entry: AndroidLibraryEntry) -> URL? {
        guard let name = entry.iconFileName, !name.isEmpty else { return nil }
        return iconsDirectory.appendingPathComponent(name)
    }

    func entry(withID id: UUID) -> AndroidLibraryEntry? {
        entries.first(where: { $0.id == id })
    }

    /// URL d'un fichier importé (nom simple uniquement : ni chemin ni « .. »).
    func fileURL(named fileName: String) -> URL? {
        let name = (fileName as NSString).lastPathComponent
        guard !name.isEmpty, name == fileName, name != ".", name != ".." else { return nil }
        return importDirectory.appendingPathComponent(name)
    }

    /// Ajoute le titre. Un fichier déjà présent (même nom) met à jour la fiche
    /// existante au lieu de créer un doublon.
    func add(entry: AndroidLibraryEntry) {
        if let index = entries.firstIndex(where: { $0.fileName.lowercased() == entry.fileName.lowercased() }) {
            let old = entries.remove(at: index)
            var updated = entry
            updated.id = old.id
            updated.addedAt = old.addedAt
            updated.iconFileName = old.iconFileName
            updated.hasOBB = updated.hasOBB || old.hasOBB
            let oldOBBs = old.obbFileNames ?? []
            let mergedOBBs = oldOBBs + (entry.obbFileNames ?? []).filter { name in
                !oldOBBs.contains { $0.caseInsensitiveCompare(name) == .orderedSame }
            }
            updated.obbFileNames = mergedOBBs.isEmpty ? nil : mergedOBBs
            entries.insert(updated, at: 0)
            persist()
            if let name = updated.iconFileName,
               FileManager.default.fileExists(atPath: iconsDirectory.appendingPathComponent(name).path) {
                return
            }
            iconFailures.remove(updated.id)
            prepareIconIfNeeded(for: updated.id)
            return
        }
        entries.insert(entry, at: 0)
        persist()
        prepareIconIfNeeded(for: entry.id)
    }

    func setRuntime(_ runtime: AndroidRuntime, for id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].runtime = runtime
        persist()
    }

    /// Rattache un fichier OBB à l'app qui lui correspond (par package, puis par
    /// nom de fichier, sinon la seule app sans OBB).
    @discardableResult
    func attachOBB(named obbFileName: String) -> Bool {
        let lower = obbFileName.lowercased()
        var packageHint: String?
        let parts = lower.components(separatedBy: ".")
        if parts.count >= 3, lower.hasSuffix(".obb") {
            // main.<version>.<package>.obb / patch.<version>.<package>.obb
            let candidate = parts.dropFirst(2).joined(separator: ".")
            packageHint = String(candidate.dropLast(4)) // retire ".obb"
        }
        let stem = (lower as NSString).deletingPathExtension
        var index = packageHint.flatMap { pkg in entries.firstIndex(where: { $0.package.lowercased() == pkg }) }
        if index == nil, let hint = packageHint {
            index = entries.firstIndex(where: {
                let base = ($0.fileName.lowercased() as NSString).deletingPathExtension
                return !hint.isEmpty && (base.contains(hint) || hint.contains(base))
            })
        }
        if index == nil {
            index = entries.firstIndex(where: { !stem.isEmpty && stem.contains(($0.fileName.lowercased() as NSString).deletingPathExtension) })
        }
        if index == nil, entries.filter({ !$0.hasOBB }).count == 1 {
            index = entries.firstIndex(where: { !$0.hasOBB })
        }
        guard let index else { return false }
        var names = entries[index].obbFileNames ?? []
        if !names.contains(where: { $0.caseInsensitiveCompare(obbFileName) == .orderedSame }) {
            names.append(obbFileName)
        }
        entries[index].obbFileNames = names
        entries[index].hasOBB = true
        persist()
        return true
    }

    /// Suppression unique : retire la fiche, son icône, le fichier importé et
    /// les OBB qui ne sont plus référencés par aucune autre fiche.
    func remove(id: UUID) {
        guard let entry = entries.first(where: { $0.id == id }) else { return }
        let fm = FileManager.default
        if let url = iconURL(for: entry) {
            try? fm.removeItem(at: url)
        }
        if let packageURL = fileURL(named: entry.fileName) {
            try? fm.removeItem(at: packageURL)
        }
        if let obbs = entry.obbFileNames {
            let others = entries.filter { $0.id != id }
            let stillUsed = Set(others.flatMap { ($0.obbFileNames ?? []).map { $0.lowercased() } })
            for name in obbs where !stillUsed.contains(name.lowercased()) {
                if let url = fileURL(named: name) {
                    try? fm.removeItem(at: url)
                }
            }
        }
        iconJobs.remove(id)
        iconFailures.remove(id)
        entries.removeAll { $0.id == id }
        persist()
    }

    /// Extracts the real icon (and label/package) when an entry has none yet.
    func ensureIcon(for id: UUID) {
        prepareIconIfNeeded(for: id)
    }

    private func prepareMissingIcons() {
        for entry in entries {
            prepareIconIfNeeded(for: entry.id)
        }
    }

    private func prepareIconIfNeeded(for id: UUID) {
        guard let entry = entries.first(where: { $0.id == id }) else { return }
        if let name = entry.iconFileName, !name.isEmpty,
           FileManager.default.fileExists(atPath: iconsDirectory.appendingPathComponent(name).path) {
            return
        }
        guard !iconJobs.contains(id), !iconFailures.contains(id) else { return }

        iconJobs.insert(id)
        let sourceURL = importDirectory.appendingPathComponent(entry.fileName)
        let format = entry.format
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let meta = AndroidIconExtractor.extract(for: sourceURL, format: format)
            DispatchQueue.main.async {
                guard let self else { return }
                self.iconJobs.remove(id)
                guard let index = self.entries.firstIndex(where: { $0.id == id }) else { return }

                if let label = meta?.label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
                    self.entries[index].name = label
                }
                if let package = meta?.packageName, !package.isEmpty {
                    self.entries[index].package = package
                }

                var wroteIcon = false
                if let png = meta?.iconPNG {
                    let name = id.uuidString + ".png"
                    let url = self.iconsDirectory.appendingPathComponent(name)
                    do {
                        try png.write(to: url, options: .atomic)
                        self.entries[index].iconFileName = name
                        wroteIcon = true
                    } catch {
                        LogManager.shared.addErrorLog("Android : impossible d'enregistrer l'icône de \(self.entries[index].name) — \(error.localizedDescription)")
                    }
                }
                if !wroteIcon {
                    self.entries[index].iconFileName = nil
                    self.iconFailures.insert(id)
                }
                self.persist()
            }
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(entries) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

// MARK: - Import partagé (grille d'accueil + Réglages › Android)

enum AndroidImporter {
    struct Prepared {
        var packages: [AndroidLibraryEntry] = []
        var obbs: [String] = []
        var errors: [String] = []
    }

    static let packageExtensions: Set<String> = ["apk", "xapk", "apkm", "apks"]

    /// Copie les fichiers choisis dans Documents/Android et prépare les fiches,
    /// sans les ajouter : l'utilisateur choisit d'abord la méthode de lancement.
    /// Chaque copie passe par un fichier « .part » puis un déplacement atomique :
    /// un fichier déjà présent (même nom) n'est remplacé qu'une fois la copie finie.
    static func prepare(urls: [URL], into library: AndroidLibrary,
                        onProgress: ((String) -> Void)? = nil) -> Prepared {
        var result = Prepared()
        let fm = FileManager.default
        for url in urls {
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            let ext = url.pathExtension.lowercased()
            guard packageExtensions.contains(ext) || ext == "obb" else { continue }
            let name = url.lastPathComponent
            onProgress?(name)
            guard let dest = library.fileURL(named: name) else {
                result.errors.append("\(name) : nom de fichier refusé")
                continue
            }
            let partial = dest.appendingPathExtension("part")
            do {
                if fm.fileExists(atPath: partial.path) {
                    try fm.removeItem(at: partial)
                }
                try fm.copyItem(at: url, to: partial)
                if fm.fileExists(atPath: dest.path) {
                    try fm.removeItem(at: dest)
                }
                try fm.moveItem(at: partial, to: dest)
                if ext == "obb" {
                    result.obbs.append(name)
                } else {
                    result.packages.append(AndroidLibraryEntry(
                        id: UUID(),
                        name: (name as NSString).deletingPathExtension,
                        package: "—",
                        fileName: name,
                        format: ext,
                        addedAt: Date(),
                        hasOBB: false
                    ))
                }
            } catch {
                try? fm.removeItem(at: partial)
                result.errors.append("\(name) : \(error.localizedDescription)")
            }
        }
        return result
    }

    /// Copie en arrière-plan (APK/XAPK/OBB volumineux) : la progression et la
    /// suite (`commit`, choix de la méthode) sont renvoyées sur le fil principal.
    static func prepareInBackground(urls: [URL], into library: AndroidLibrary,
                                    onProgress: @escaping (String) -> Void,
                                    completion: @escaping (Prepared) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let prepared = prepare(urls: urls, into: library) { name in
                DispatchQueue.main.async { onProgress(name) }
            }
            DispatchQueue.main.async { completion(prepared) }
        }
    }

    /// Ajoute les fiches avec la méthode choisie et rattache les OBB.
    static func commit(_ prepared: Prepared, runtimes: [UUID: AndroidRuntime], into library: AndroidLibrary) {
        for var entry in prepared.packages {
            entry.runtime = runtimes[entry.id] ?? .emulation
            library.add(entry: entry)
        }
        for obb in prepared.obbs {
            library.attachOBB(named: obb)
        }
    }
}

// MARK: - Choix de la méthode à l'installation

struct AndroidRuntimeChoiceSheet: View {
    let entries: [AndroidLibraryEntry]
    let onConfirm: ([UUID: AndroidRuntime]) -> Void
    let onCancel: () -> Void

    @State private var selection: [UUID: AndroidRuntime]
    @Environment(\.presentationMode) private var presentationMode
    @Environment(\.colorScheme) private var colorScheme

    init(entries: [AndroidLibraryEntry],
         onConfirm: @escaping ([UUID: AndroidRuntime]) -> Void,
         onCancel: @escaping () -> Void) {
        self.entries = entries
        self.onConfirm = onConfirm
        self.onCancel = onCancel
        var initial: [UUID: AndroidRuntime] = [:]
        for entry in entries { initial[entry.id] = .emulation }
        _selection = State(initialValue: initial)
    }

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text(entries.count == 1 ? "Méthode de lancement" : "Méthode pour chaque app"),
                        footer: Text("Tu choisis comment l'APK sera lancé. Tu pourras changer de méthode plus tard dans la fiche de l'app (appui long sur l'icône).")) {
                    ForEach(entries) { entry in
                        VStack(alignment: .leading, spacing: 10) {
                            if entries.count > 1 {
                                Text(entry.name)
                                    .font(.headline)
                            }
                            ForEach(AndroidRuntime.allCases) { runtime in
                                runtimeOption(runtime, selected: (selection[entry.id] ?? .emulation) == runtime) {
                                    selection[entry.id] = runtime
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle(entries.count == 1 ? "Installer \(entries.first?.name ?? "l'APK")" : "Installer les APK")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { onCancel() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Installer") { onConfirm(selection) }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func runtimeOption(_ runtime: AndroidRuntime, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundColor(selected ? .accentColor : .secondary)
                    .font(.system(size: 20))
                VStack(alignment: .leading, spacing: 2) {
                    Label(runtime.displayName, systemImage: runtime.systemImage)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.primary)
                    Text(runtime.detail)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(selected
                          ? Color.accentColor.opacity(colorScheme == .dark ? 0.22 : 0.12)
                          : Color.secondary.opacity(colorScheme == .dark ? 0.16 : 0.08))
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Écran Réglages › Android

struct ModernAndroidView: View {
    @StateObject private var library = AndroidLibrary.shared
    @ObservedObject private var engineManager = AndroidEngineManager.shared
    @State private var showImporter = false
    @State private var status: String = ""
    @State private var preparedImport: AndroidImporter.Prepared?
    @State private var showRuntimeChoice = false
    @State private var detailEntry: AndroidLibraryEntry?
    @State private var launchEntry: AndroidLibraryEntry?
    @State private var isImporting = false
    @State private var showDeleteEngineConfirm = false

    var body: some View {
        NavigationView {
            List {
                Section(header: Text("Bibliothèque Android"), footer: Text("Formats pris en charge à l'import : .apk, .xapk, .apkm, .apks (+ OBB pour les jeux). Tu choisis à l'import entre le moteur APK et le translation layer, puis un appui sur l'icône lance l'app avec la méthode choisie.")) {
                    if library.entries.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Aucun titre importé", systemImage: "square.stack.3d.up.slash")
                                .foregroundColor(.secondary)
                            Text("Importe un APK pour commencer ta bibliothèque Android — elle vit dans celle de Note's.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    } else {
                        ForEach(library.entries) { entry in
                            Button {
                                detailEntry = library.entry(withID: entry.id) ?? entry
                            } label: {
                                HStack(spacing: 12) {
                                    AndroidAppIconArtwork(entry: entry, size: 44)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(entry.name)
                                            .font(.headline)
                                            .foregroundColor(.primary)
                                        Text("\(entry.package) · \(entry.format.uppercased())\(entry.hasOBB ? " · OBB" : "") · \(entry.runtime.shortName)")
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                        .onDelete { offsets in
                            let ids = offsets.map { library.entries[$0].id }
                            for id in ids { library.remove(id: id) }
                        }
                    }
                    Button {
                        showImporter = true
                    } label: {
                        if isImporting {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("Copie en cours…")
                            }
                        } else {
                            Label("Importer un APK / XAPK / APKM / APKS", systemImage: "square.and.arrow.down.fill")
                        }
                    }
                    .disabled(isImporting)
                    if !status.isEmpty {
                        Text(status).font(.caption).foregroundColor(.secondary)
                    }
                }

                // MARK: Moteur APK (disque Android) — télécharger, gérer, supprimer
                Section(header: Text("Moteur APK (disque Android)"), footer: Text("Le moteur APK (LineageOS sous QEMU) utilise un disque invité de 2,06 Go. Téléchargement par Prism (multi-connexions, reprise après interruption) depuis notre stockage, vérifié par SHA-256. Le translation layer n'a pas besoin de ce disque.")) {
                    HStack(spacing: 12) {
                        Image(systemName: "internaldrive.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 29, height: 29)
                            .background(Color.gray, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Disque Android (LineageOS)")
                            Text(engineStatusText)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        if engineManager.state.isBusy {
                            ProgressView().controlSize(.small)
                        }
                    }
                    if engineManager.state.isBusy || engineManager.state.isDownloading {
                        ProgressView(value: max(0, min(1, engineManager.progress)))
                    }
                    if !engineManager.detail.isEmpty {
                        Text(engineManager.detail)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    engineActions
                }

                Section(header: Text("Stockage"), footer: Text("Les APK importés restent dans Documents/Android (partage de fichiers activé).")) {
                    HStack {
                        Text("Dossier d'import")
                        Spacer()
                        Text("Documents/Android/")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .navigationTitle("Android")
        }
        .navigationViewStyle(.stack)
        .onAppear { engineManager.refresh() }
        .alert("Supprimer le moteur APK ?", isPresented: $showDeleteEngineConfirm) {
            Button("Supprimer", role: .destructive) {
                Task { await engineManager.deleteEngine() }
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Le disque Android (2,06 Go) sera supprimé de Note's. Tu pourras le retélécharger ici. Tes APK et le translation layer ne sont pas touchés.")
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.apkUTType, .xapkUTType, .apkmUTType, .apksUTType, .archive, .data],
            allowsMultipleSelection: true
        ) { result in
            handleImport(result)
        }
        .sheet(isPresented: $showRuntimeChoice, onDismiss: { preparedImport = nil }) {
            if let prepared = preparedImport {
                AndroidRuntimeChoiceSheet(entries: prepared.packages) { runtimes in
                    AndroidImporter.commit(prepared, runtimes: runtimes, into: library)
                    showRuntimeChoice = false
                    showStatus(prepared, runtimes: runtimes)
                } onCancel: {
                    showRuntimeChoice = false
                }
            }
        }
        .sheet(item: $detailEntry) { entry in
            AndroidAppDetailSheet(entry: entry) {
                detailEntry = nil
            }
        }
    }

    private var engineStatusText: String {
        switch engineManager.state {
        case .notInstalled:
            return "Non téléchargé"
        case .preparing:
            return "Préparation…"
        case .downloading(let bytes, let total):
            if total > 0 {
                let pct = Int((Double(bytes) * 100 / Double(total)).rounded())
                return "Téléchargement : \(pct) % (\(AndroidEngineManager.formatMB(bytes)) / \(AndroidEngineManager.formatMB(total)))"
            }
            return "Téléchargement : \(AndroidEngineManager.formatMB(bytes))"
        case .verifying:
            return "Vérification…"
        case .paused(let bytes, _):
            return "En pause (\(AndroidEngineManager.formatMB(bytes)) reçus)"
        case .ready:
            return "Installé (\(AndroidEngineManager.formatMB(engineManager.installedBytes)))"
        case .failed(let message):
            return "Échec : \(message)"
        }
    }

    @ViewBuilder
    private var engineActions: some View {
        switch engineManager.state {
        case .preparing, .downloading:
            Button("Mettre en pause") {
                engineManager.pauseDownload()
            }
        case .verifying:
            EmptyView()
        case .paused:
            Button {
                engineManager.startDownload()
            } label: {
                Label("Reprendre le téléchargement", systemImage: "arrow.clockwise.circle.fill")
            }
            Button(role: .destructive) {
                Task { await engineManager.deleteEngine() }
            } label: {
                Label("Supprimer le téléchargement partiel", systemImage: "trash")
            }
        case .notInstalled, .failed:
            Button {
                engineManager.startDownload()
            } label: {
                Label("Télécharger le moteur APK (2,06 Go)", systemImage: "arrow.down.circle.fill")
            }
        case .ready:
            Button(role: .destructive) {
                showDeleteEngineConfirm = true
            } label: {
                Label("Supprimer le moteur APK (libère 2,06 Go)", systemImage: "trash.fill")
            }
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            status = "Import impossible : \(error.localizedDescription)"
        case .success(let urls):
            guard !isImporting else { return }
            isImporting = true
            status = "Copie en cours…"
            AndroidImporter.prepareInBackground(
                urls: urls,
                into: library,
                onProgress: { name in
                    status = "Copie de \(name)…"
                },
                completion: { prepared in
                    isImporting = false
                    finishImport(prepared)
                }
            )
        }
    }

    private func finishImport(_ prepared: AndroidImporter.Prepared) {
        status = ""
        if !prepared.errors.isEmpty {
            status = "Copie impossible : \(prepared.errors.joined(separator: " ; "))"
        }
        if !prepared.packages.isEmpty {
            preparedImport = prepared
            showRuntimeChoice = true
        } else if !prepared.obbs.isEmpty {
            var attached = 0
            for obb in prepared.obbs where library.attachOBB(named: obb) { attached += 1 }
            status = attached > 0
                ? "OBB rattaché à \(attached) app(s)."
                : "OBB copié, mais aucune app correspondante dans la bibliothèque."
            LogManager.shared.addInfoLog("Android : \(status)")
        } else if prepared.errors.isEmpty {
            status = "Aucun APK reconnu dans la sélection."
        }
    }

    private func showStatus(_ prepared: AndroidImporter.Prepared, runtimes: [UUID: AndroidRuntime]) {
        let count = prepared.packages.count
        let translation = prepared.packages.filter { (runtimes[$0.id] ?? .emulation) == .translation }.count
        var text = "\(count) titre(s) importé(s)"
        if translation > 0 {
            text += " — \(translation) en translation layer, \(count - translation) en moteur APK"
        }
        if !prepared.obbs.isEmpty {
            text += " · OBB rattaché(s)"
        }
        status = text + "."
        LogManager.shared.addInfoLog("Android : \(text).")
    }
}

extension UTType {
    static let apkUTType = UTType(filenameExtension: "apk") ?? .data
    static let xapkUTType = UTType(filenameExtension: "xapk") ?? .archive
    static let apkmUTType = UTType(filenameExtension: "apkm") ?? .archive
    static let apksUTType = UTType(filenameExtension: "apks") ?? .archive
}
