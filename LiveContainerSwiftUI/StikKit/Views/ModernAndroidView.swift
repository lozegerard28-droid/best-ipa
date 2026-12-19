//
//  ModernAndroidView.swift
//  Note's (StikKit)
//
//  Bibliothèque Android intégrée à Note's : APK/XAPK/APKM/APKS + OBB, import
//  réel, stockage persistant et vraie icône extraite de l'APK. Depuis 2.8.4,
//  le moteur APK (émulation) est retiré : les apps sont lancées uniquement
//  avec le translation layer natif. L'ancien disque invité éventuellement
//  téléchargé (Documents/NotesAndroid, 2,06 Go) est supprimé au lancement.
//

import SwiftUI
import UniformTypeIdentifiers
import UIKit

// MARK: - Fiche d'un titre Android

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
    /// Noms des fichiers OBB rattachés (dans Documents/Android). Optionnel pour
    /// décoder les bibliothèques enregistrées par les versions précédentes ;
    /// permet à la suppression unique de retirer aussi les OBB devenus orphelins.
    var obbFileNames: [String]? = nil

    init(id: UUID, name: String, package: String, fileName: String, format: String,
         addedAt: Date, hasOBB: Bool, iconFileName: String? = nil,
         obbFileNames: [String]? = nil) {
        self.id = id
        self.name = name
        self.package = package
        self.fileName = fileName
        self.format = format
        self.addedAt = addedAt
        self.hasOBB = hasOBB
        self.iconFileName = iconFileName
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
        Self.removeLegacyEmulationFiles()
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([AndroidLibraryEntry].self, from: data) {
            entries = decoded
        }
        DispatchQueue.main.async { [weak self] in
            self?.prepareMissingIcons()
        }
    }

    /// Retire les fichiers laissés par l'ancien moteur APK (disque invité
    /// 2,06 Go, fichiers partiels, état de reprise) et son réglage de manifeste.
    private static func removeLegacyEmulationFiles() {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("NotesAndroid", isDirectory: true)
        if fm.fileExists(atPath: dir.path) {
            do {
                try fm.removeItem(at: dir)
                LogManager.shared.addInfoLog("Android : ancien disque d'émulation supprimé (Documents/NotesAndroid).")
            } catch {
                LogManager.shared.addErrorLog("Android : impossible de supprimer l'ancien disque d'émulation — \(error.localizedDescription)")
            }
        }
        UserDefaults.standard.removeObject(forKey: "notes.guestManifestURL")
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
    /// sans les ajouter (l'appelant valide puis appelle `commit`).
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
    /// suite (`commit`) sont renvoyées sur le fil principal.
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

    /// Ajoute les fiches au translation layer et rattache les OBB.
    static func commit(_ prepared: Prepared, into library: AndroidLibrary) {
        for entry in prepared.packages {
            library.add(entry: entry)
        }
        for obb in prepared.obbs {
            library.attachOBB(named: obb)
        }
    }
}

// MARK: - Écran Réglages › Android

struct ModernAndroidView: View {
    @StateObject private var library = AndroidLibrary.shared
    /// Même réglage que le menu Qualité de la barre du translation layer (défaut Native).
    @AppStorage(TLRenderQuality.defaultsKey) private var renderQuality: String = TLRenderQuality.native.rawValue
    @State private var showImporter = false
    @State private var status: String = ""
    @State private var detailEntry: AndroidLibraryEntry?
    @State private var isImporting = false

    var body: some View {
        NavigationView {
            List {
                Section(header: Text("Bibliothèque Android"), footer: Text("Formats pris en charge à l'import : .apk, .xapk, .apkm, .apks (+ OBB pour les jeux). Les apps sont lancées avec le translation layer natif ; un appui sur l'icône ouvre l'app.")) {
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
                                        Text("\(entry.package) · \(entry.format.uppercased())\(entry.hasOBB ? " · OBB" : "")")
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

                Section(header: Text("Résolution de rendu"),
                        footer: Text("Netteté des apps Android (translation layer). « Native » rend avec tous les pixels de l'écran : le texte est net (recommandé — la base Husk 3.4 rend en 2×, plus flou sur écran 3×). Choisis 2×, 1,5× ou 1× si un jeu manque de fluidité. Même réglage que le menu Qualité dans la barre du translation layer ; pris en compte au prochain lancement.")) {
                    Picker("Résolution de rendu", selection: $renderQuality) {
                        ForEach(TLRenderQuality.allCases) { option in
                            Text(option.label).tag(option.rawValue)
                        }
                    }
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
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.apkUTType, .xapkUTType, .apkmUTType, .apksUTType, .archive, .data],
            allowsMultipleSelection: true
        ) { result in
            handleImport(result)
        }
        .sheet(item: $detailEntry) { entry in
            AndroidAppDetailSheet(entry: entry) {
                detailEntry = nil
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
            AndroidImporter.commit(prepared, into: library)
            var text = "\(prepared.packages.count) titre(s) importé(s)"
            if !prepared.obbs.isEmpty {
                text += " · OBB rattaché(s)"
            }
            status = text + "."
            LogManager.shared.addInfoLog("Android : \(text).")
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
}

extension UTType {
    static let apkUTType = UTType(filenameExtension: "apk") ?? .data
    static let xapkUTType = UTType(filenameExtension: "xapk") ?? .archive
    static let apkmUTType = UTType(filenameExtension: "apkm") ?? .archive
    static let apksUTType = UTType(filenameExtension: "apks") ?? .archive
}
