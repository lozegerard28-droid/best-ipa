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
//  Depuis 3.7.0, un titre peut devenir une « app partagée » : son fichier
//  (APK/XAPK/OBB) et sa fiche passent dans <groupe d'apps>/LiveContainer/Android,
//  le dossier commun à Note's, Note's 2 et Note's 3. L'app est alors visible
//  et lançable depuis les trois, comme une app iOS partagée.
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
    /// PNG file name inside the Android folder's Icons directory, extracted from
    /// the APK. Optional so libraries saved by older versions still decode.
    var iconFileName: String? = nil
    /// Noms des fichiers OBB rattachés (dans le dossier du titre). Optionnel pour
    /// décoder les bibliothèques enregistrées par les versions précédentes ;
    /// permet à la suppression unique de retirer aussi les OBB devenus orphelins.
    var obbFileNames: [String]? = nil
    /// Vrai si le titre vit dans la bibliothèque partagée (groupe d'apps) :
    /// visible et lançable depuis Note's, Note's 2 et Note's 3. Optionnel pour
    /// décoder les bibliothèques enregistrées avant la 3.7.0 ; toujours recalculé
    /// à la lecture (dossier privé → false, dossier partagé → true).
    var shared: Bool? = nil

    init(id: UUID, name: String, package: String, fileName: String, format: String,
         addedAt: Date, hasOBB: Bool, iconFileName: String? = nil,
         obbFileNames: [String]? = nil, shared: Bool? = nil) {
        self.id = id
        self.name = name
        self.package = package
        self.fileName = fileName
        self.format = format
        self.addedAt = addedAt
        self.hasOBB = hasOBB
        self.iconFileName = iconFileName
        self.obbFileNames = obbFileNames
        self.shared = shared
    }
}

// MARK: - Bibliothèque (privée : Documents/Android ; partagée : <groupe>/LiveContainer/Android)

final class AndroidLibrary: ObservableObject {
    static let shared = AndroidLibrary()

    @Published private(set) var entries: [AndroidLibraryEntry] = []

    /// Dossier privé : Documents/Android (la bibliothèque de cette app).
    private let fileURL: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Android", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("library.json")
    }()

    /// Dossier partagé : <groupe d'apps>/LiveContainer/Android. Note's, Note's 2
    /// et Note's 3 partagent le même groupe d'apps : un titre converti en app
    /// partagée y est déplacé et devient visible et lançable dans les trois.
    /// nil si aucun groupe d'apps n'est accessible (pas de partage possible).
    let sharedDirectory: URL? = {
        let fm = FileManager.default
        guard let group = AndroidLibrary.sharedGroupContainer() else { return nil }
        let dir = group.appendingPathComponent("LiveContainer/Android", isDirectory: true)
        guard (try? fm.createDirectory(at: dir, withIntermediateDirectories: true)) != nil else { return nil }
        return dir
    }()

    /// Conteneur du groupe d'apps commun aux trois Note's (même équipe de
    /// signature) : groupes du profil de provisionnement embarqué, puis
    /// conventions SideStore/AltStore avec l'équipe du profil, puis sans suffixe.
    /// `containerURL(forSecurityApplicationGroupIdentifier:)` ne renvoie un
    /// conteneur que pour un groupe réellement autorisé.
    private static func sharedGroupContainer() -> URL? {
        let fileManager = FileManager.default
        for groupID in appGroupIdentifiers() {
            if let container = fileManager.containerURL(forSecurityApplicationGroupIdentifier: groupID) {
                return container
            }
        }
        return nil
    }

    /// Plist du profil de provisionnement embarqué (`embedded.mobileprovision`).
    private static func profilePlist() -> [String: Any]? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), options: .backwards),
              start.lowerBound < end.upperBound else {
            return nil
        }
        let plistData = data.subdata(in: start.lowerBound..<end.upperBound)
        return try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any]
    }

    /// Identifiants du groupe d'apps candidats (groupes du profil embarqué, puis
    /// conventions SideStore/AltStore avec l'équipe du profil, puis sans suffixe).
    private static func appGroupIdentifiers() -> [String] {
        let profile = profilePlist()
        let entitlements = profile?["Entitlements"] as? [String: Any]
        var groups: [String] = []
        if let list = entitlements?["com.apple.security.application-groups"] as? [String] {
            groups.append(contentsOf: list)
        }
        var teamID: String?
        if let appID = entitlements?["application-identifier"] as? String, let dot = appID.firstIndex(of: ".") {
            teamID = String(appID[..<dot])
        }
        if teamID == nil, let teams = profile?["TeamIdentifier"] as? [String] {
            teamID = teams.first
        }
        if let teamID, !teamID.isEmpty {
            groups.append("group.com.SideStore.SideStore." + teamID)
            groups.append("group.com.rileytestut.AltStore." + teamID)
        }
        groups.append("group.com.SideStore.SideStore")
        groups.append("group.com.rileytestut.AltStore")
        var seen = Set<String>()
        return groups.filter { seen.insert($0).inserted }
    }

    private var sharedFileURL: URL? { sharedDirectory?.appendingPathComponent("library.json") }

    /// Vrai si le partage entre Note's est possible (groupe d'apps accessible).
    var canShare: Bool { sharedDirectory != nil }

    private var iconJobs = Set<UUID>()
    private var iconFailures = Set<UUID>()

    private init() {
        Self.removeLegacyEmulationFiles()
        loadEntries()
        DispatchQueue.main.async { [weak self] in
            self?.prepareMissingIcons()
        }
        // Note's 2 ou Note's 3 (autre copie de Note's) peut modifier la bibliothèque partagée
        // pendant que cette app est en arrière-plan : on la relit au retour au premier plan.
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.reload()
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

    private func iconsDirectory(in directory: URL) -> URL {
        let dir = directory.appendingPathComponent("Icons", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Dossier qui contient le fichier d'un titre : partagé s'il l'est, privé sinon.
    func directory(for entry: AndroidLibraryEntry) -> URL {
        if entry.shared == true, let shared = sharedDirectory { return shared }
        return importDirectory
    }

    /// URL du fichier importé d'un titre (APK, XAPK, …, ou OBB) dans son dossier.
    func url(for entry: AndroidLibraryEntry) -> URL {
        directory(for: entry).appendingPathComponent(entry.fileName)
    }

    func iconURL(for entry: AndroidLibraryEntry) -> URL? {
        guard let name = entry.iconFileName, !name.isEmpty else { return nil }
        return iconsDirectory(in: directory(for: entry)).appendingPathComponent(name)
    }

    func entry(withID id: UUID) -> AndroidLibraryEntry? {
        entries.first(where: { $0.id == id })
    }

    /// URL d'un fichier du dossier privé (nom simple uniquement : ni chemin ni « .. »).
    func fileURL(named fileName: String) -> URL? {
        let name = (fileName as NSString).lastPathComponent
        guard !name.isEmpty, name == fileName, name != ".", name != ".." else { return nil }
        return importDirectory.appendingPathComponent(name)
    }

    // MARK: Lecture / écriture des deux bibliothèques

    private func readLibrary(at url: URL?) -> [AndroidLibraryEntry] {
        guard let url, let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([AndroidLibraryEntry].self, from: data) else { return [] }
        return decoded
    }

    /// Bibliothèque privée d'abord relue, puis la partagée : les titres partagés
    /// sont en tête, marqués `shared = true` ; un même fichier n'apparaît qu'une fois.
    private func loadEntries() {
        var result: [AndroidLibraryEntry] = []
        var seen = Set<String>()
        for var entry in readLibrary(at: sharedFileURL) {
            entry.shared = true
            guard seen.insert(entry.fileName.lowercased()).inserted else { continue }
            result.append(entry)
        }
        for var entry in readLibrary(at: fileURL) {
            entry.shared = false
            guard seen.insert(entry.fileName.lowercased()).inserted else { continue }
            result.append(entry)
        }
        entries = result
    }

    /// Relit la bibliothèque privée et la bibliothèque partagée (par exemple
    /// après un changement fait depuis Note's 2 ou Note's 3).
    func reload() {
        loadEntries()
        prepareMissingIcons()
    }

    /// N'écrit que la bibliothèque privée (les titres partagés sont écrits par
    /// `updateSharedLibrary`, après relecture du fichier partagé).
    private func persist() {
        let mine = entries.filter { $0.shared != true }
        if let data = try? JSONEncoder().encode(mine) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    /// Relit le fichier partagé, applique `change`, puis le réécrit avec tous les
    /// titres marqués `shared = true` (on ne perd pas ce que Note's 2 a ajouté).
    private func updateSharedLibrary(_ change: (inout [AndroidLibraryEntry]) -> Void) {
        guard let sharedFile = sharedFileURL, let sharedDir = sharedDirectory else { return }
        var list = readLibrary(at: sharedFile)
        change(&list)
        for i in list.indices { list[i].shared = true }
        try? FileManager.default.createDirectory(at: sharedDir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(list) {
            try? data.write(to: sharedFile, options: .atomic)
        }
    }

    // MARK: Ajout / OBB / suppression

    /// Ajoute le titre à la bibliothèque privée. Un fichier déjà présent (même
    /// nom) met à jour la fiche existante au lieu de créer un doublon.
    func add(entry: AndroidLibraryEntry) {
        var newEntry = entry
        newEntry.shared = false
        if let index = entries.firstIndex(where: { $0.shared != true && $0.fileName.lowercased() == entry.fileName.lowercased() }) {
            let old = entries.remove(at: index)
            var updated = newEntry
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
            if let existingIcon = iconURL(for: updated),
               FileManager.default.fileExists(atPath: existingIcon.path) {
                return
            }
            iconFailures.remove(updated.id)
            prepareIconIfNeeded(for: updated.id)
            return
        }
        entries.insert(newEntry, at: 0)
        persist()
        prepareIconIfNeeded(for: newEntry.id)
    }

    /// Rattache un fichier OBB (copié dans le dossier privé) à l'app qui lui
    /// correspond (par package, puis par nom de fichier, sinon la seule app sans
    /// OBB). Seuls les titres privés sont candidats : un titre partagé reçoit
    /// ses OBB à la conversion (`makeShared`) ou à l'import dans son dossier.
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
        let candidates = entries.indices.filter { entries[$0].shared != true }
        var index = packageHint.flatMap { pkg in candidates.first(where: { entries[$0].package.lowercased() == pkg }) }
        if index == nil, let hint = packageHint {
            index = candidates.first(where: { i in
                let base = (entries[i].fileName.lowercased() as NSString).deletingPathExtension
                return !hint.isEmpty && (base.contains(hint) || hint.contains(base))
            })
        }
        if index == nil {
            index = candidates.first(where: { i in
                let base = (entries[i].fileName.lowercased() as NSString).deletingPathExtension
                return !stem.isEmpty && stem.contains(base)
            })
        }
        if index == nil, candidates.filter({ !entries[$0].hasOBB }).count == 1 {
            index = candidates.first(where: { !entries[$0].hasOBB })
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
        let dir = directory(for: entry)
        try? fm.removeItem(at: dir.appendingPathComponent(entry.fileName))
        if let obbs = entry.obbFileNames {
            let others = entries.filter { $0.id != id }
            let stillUsed = Set(others.flatMap { ($0.obbFileNames ?? []).map { $0.lowercased() } })
            for name in obbs where !stillUsed.contains(name.lowercased()) {
                try? fm.removeItem(at: dir.appendingPathComponent(name))
            }
        }
        iconJobs.remove(id)
        iconFailures.remove(id)
        entries.removeAll { $0.id == id }
        if entry.shared == true {
            updateSharedLibrary { list in list.removeAll { $0.id == id } }
        }
        persist()
    }

    // MARK: App partagée (Note's, Note's 2, Note's 3)

    enum ShareError: LocalizedError {
        case noGroup
        case notFound(String)

        var errorDescription: String? {
            switch self {
            case .noGroup:
                return "Le groupe d'apps de Note's est inaccessible : le partage entre Note's, Note's 2 et Note's 3 est impossible."
            case .notFound(let name):
                return "Fichier introuvable : \(name)."
            }
        }
    }

    /// Déplace les fichiers d'un titre (APK/XAPK, OBB, icône) d'un dossier à
    /// l'autre ; en cas d'échec, remet ceux déjà déplacés à leur place.
    private func moveFiles(of entry: AndroidLibraryEntry, from sourceDir: URL, to destDir: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
        var pairs: [(URL, URL)] = [(sourceDir.appendingPathComponent(entry.fileName), destDir.appendingPathComponent(entry.fileName))]
        for name in entry.obbFileNames ?? [] {
            pairs.append((sourceDir.appendingPathComponent(name), destDir.appendingPathComponent(name)))
        }
        if let icon = entry.iconFileName, !icon.isEmpty {
            pairs.append((iconsDirectory(in: sourceDir).appendingPathComponent(icon), iconsDirectory(in: destDir).appendingPathComponent(icon)))
        }
        guard pairs.contains(where: { fm.fileExists(atPath: $0.0.path) }) else { throw ShareError.notFound(entry.fileName) }
        var moved: [(URL, URL)] = []
        do {
            for (src, dst) in pairs where fm.fileExists(atPath: src.path) {
                if fm.fileExists(atPath: dst.path) {
                    try fm.removeItem(at: dst)
                }
                try fm.moveItem(at: src, to: dst)
                moved.append((src, dst))
            }
        } catch {
            for (src, dst) in moved.reversed() {
                try? fm.moveItem(at: dst, to: src)
            }
            throw error
        }
    }

    /// Convertit un titre privé en app partagée : son fichier, ses OBB et son
    /// icône passent dans <groupe d'apps>/LiveContainer/Android, sa fiche dans
    /// la bibliothèque partagée. Note's, Note's 2 et Note's 3 voient et lancent
    /// alors la même app.
    func makeShared(id: UUID) throws {
        guard sharedDirectory != nil, sharedFileURL != nil else { throw ShareError.noGroup }
        guard let index = entries.firstIndex(where: { $0.id == id }) else { throw ShareError.notFound("titre") }
        if entries[index].shared == true { return }
        guard let sharedDir = sharedDirectory else { throw ShareError.noGroup }
        var entry = entries[index]
        try moveFiles(of: entry, from: importDirectory, to: sharedDir)
        entry.shared = true
        entries[index] = entry
        updateSharedLibrary { list in
            list.removeAll { $0.id == entry.id || $0.fileName.lowercased() == entry.fileName.lowercased() }
            list.insert(entry, at: 0)
        }
        persist()
        LogManager.shared.addInfoLog("Android : « \(entry.name) » convertie en app partagée — visible et lançable dans Note's, Note's 2 et Note's 3.")
    }

    /// Rend privée une app partagée : ses fichiers et sa fiche reviennent dans
    /// la bibliothèque privée de cette app ; elle disparaît des autres Note's.
    func makePrivate(id: UUID) throws {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { throw ShareError.notFound("titre") }
        guard entries[index].shared == true, let sharedDir = sharedDirectory else { return }
        var entry = entries[index]
        try moveFiles(of: entry, from: sharedDir, to: importDirectory)
        entry.shared = false
        entries[index] = entry
        updateSharedLibrary { list in list.removeAll { $0.id == id } }
        persist()
        LogManager.shared.addInfoLog("Android : « \(entry.name) » rendue privée — retirée du dossier partagé.")
    }

    // MARK: Icônes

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
        if let existingIcon = iconURL(for: entry), FileManager.default.fileExists(atPath: existingIcon.path) {
            return
        }
        guard !iconJobs.contains(id), !iconFailures.contains(id) else { return }

        iconJobs.insert(id)
        let sourceURL = url(for: entry)
        let format = entry.format
        let destIconDirectory = iconsDirectory(in: directory(for: entry))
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
                    let url = destIconDirectory.appendingPathComponent(name)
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
                if self.entries[index].shared == true {
                    let entry = self.entries[index]
                    self.updateSharedLibrary { list in
                        if let i = list.firstIndex(where: { $0.id == id }) {
                            list[i].name = entry.name
                            list[i].package = entry.package
                            list[i].iconFileName = entry.iconFileName
                        }
                    }
                } else {
                    self.persist()
                }
            }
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
                Section(header: Text("Bibliothèque Android"), footer: Text("Formats pris en charge à l'import : .apk, .xapk, .apkm, .apks (+ OBB pour les jeux). Les apps sont lancées avec le translation layer natif ; un appui sur l'icône ouvre l'app. Une app peut être convertie en app partagée (ouvre sa fiche) pour être lancée aussi depuis Note's 2 et Note's 3.")) {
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
                                        Text("\(entry.package) · \(entry.format.uppercased())\(entry.hasOBB ? " · OBB" : "")\(entry.shared == true ? " · Partagée" : "")")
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

                Section(header: Text("Stockage"), footer: Text("Les APK importés restent dans Documents/Android (privé, partage de fichiers activé). Une app partagée vit dans le dossier du groupe d'apps, commun à Note's, Note's 2 et Note's 3 (LiveContainer/Android).")) {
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
            .onAppear { library.reload() }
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
