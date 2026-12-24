import SwiftUI
import WebKit
import UIKit
import UserNotifications
import ImageIO

// 🔔 Rappel quotidien : une notification douce, programmée localement sur l'appareil.
enum RappelsQuotidiens {
    private static let cleActif = "notifications.daily"
    private static let cleHeure = "notifications.daily.hour"
    private static let identifiant = "qhm.rappel.quotidien"
    static var actif: Bool { UserDefaults.standard.bool(forKey: cleActif) }
    static var heure: Int {
        let h = UserDefaults.standard.integer(forKey: cleHeure)
        return (16...20).contains(h) ? h : 18
    }
    static func planifier(heure: Int) {
        let centre = UNUserNotificationCenter.current()
        centre.removePendingNotificationRequests(withIdentifiers: [identifiant])
        let contenu = UNMutableNotificationContent()
        contenu.title = "Quart d’Heure Maths 🎓"
        contenu.body = "C’est l’heure de ton quart d’heure de maths — 5 minutes suffisent !"
        contenu.sound = .default
        var composants = DateComponents()
        composants.hour = heure
        composants.minute = 0
        let declencheur = UNCalendarNotificationTrigger(dateMatching: composants, repeats: true)
        centre.add(UNNotificationRequest(identifier: identifiant, content: contenu, trigger: declencheur))
        UserDefaults.standard.set(true, forKey: cleActif)
        UserDefaults.standard.set(heure, forKey: cleHeure)
    }
    static func annuler() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifiant])
        UserDefaults.standard.set(false, forKey: cleActif)
    }
}

// Catalog comes from the same publicly published data as the website.
struct SiteData: Decodable { let videos: Videos; let exercices: [ExerciseFile] }
struct ExerciseFile: Decodable {
    let fichier: String
    let niveau: String
    let chapitre: String
    let sousParties: [ExerciseTopic]
    // Nombre d'exercices publiés pour cette notion (affiché par le site).
    let nb: Int
}
struct ExerciseTopic: Decodable { let label: String }
// ⚙️ Configuration ajustable à distance (API phase 1) : le défi du jour peut être
// remplacé ou enrichi sans nouvelle version de l'app (repli : banque intégrée).
struct DefiDistance: Decodable, Equatable {
    let enonce: String
    let reponse: String
    var indice: String = ""
    var explication: String = ""
    enum CodingKeys: String, CodingKey { case enonce, reponse, indice, explication }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enonce = try c.decode(String.self, forKey: .enonce)
        reponse = try c.decode(String.self, forKey: .reponse)
        indice = try c.decodeIfPresent(String.self, forKey: .indice) ?? ""
        explication = try c.decodeIfPresent(String.self, forKey: .explication) ?? ""
    }
}
struct SiteConfig: Decodable, Equatable {
    var version: Int = 1
    var defis: [String: [DefiDistance]] = [:]
    enum CodingKeys: String, CodingKey { case version, defis }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        defis = try c.decodeIfPresent([String: [DefiDistance]].self, forKey: .defis) ?? [:]
    }
}
struct ExerciseDocument: Decodable { let exercices: [Exercise] }
struct ExerciseRecord { let exercise: Exercise; let source: String; let identity: String; let alternatives: [Exercise]; var original: Exercise? = nil }
// Un automatisme : exercices d'un même titre dans un palier donné.
struct GroupeAutomatisme {
    let notion: String
    let palier: Int
    let titre: String
    var records: [ExerciseRecord] = []
}
// Un cours retrouvé par Réf pour un automatisme.
struct CoursTrouve {
    let niveau: String
    let notion: String
    let fichier: String
    let lignes: [Exercise]
}
struct ExerciseVariant: Decodable { let enonce, reponse, choix, aide, correction: String }
struct Exercise: Decodable {
    let sousPartie, type, enonce, reponse, choix, correction, image, variables, figure, aide: String
    let tolerance: String
    let ref: String?
    // Palier de l'exercice : « 1 », « 2 », « 3 » (je démarre, je progresse, je vais plus loin),
    // « C » (le cours pas à pas) ou « R » (renforcement). Absent = palier 1.
    var palier: String? = nil
    enum CodingKeys: String, CodingKey { case sousPartie, type, enonce, reponse, choix, correction, image, variables, figure, aide, tolerance, ref, palier }
    func applying(_ v: ExerciseVariant) -> Exercise {
        Exercise(sousPartie: sousPartie, type: type, enonce: v.enonce, reponse: v.reponse, choix: v.choix,
                 correction: v.correction, image: image, variables: "", figure: figure, aide: v.aide, tolerance: tolerance, ref: ref, palier: palier)
    }
    // Tirage appliqué : {a}, {a*b}… remplacés par leurs valeurs (moteur du site).
    func withVariables(_ env: [String: Double]) -> Exercise {
        guard !env.isEmpty else { return self }
        return Exercise(sousPartie: sousPartie, type: type, enonce: substituerMath(enonce, env: env),
                        reponse: substituerMath(reponse, env: env), choix: substituerMath(choix, env: env),
                        correction: substituerMath(correction, env: env), image: substituerMath(image, env: env),
                        variables: variables, figure: figure, aide: substituerMath(aide, env: env),
                        tolerance: substituerMath(tolerance, env: env), ref: ref, palier: palier)
    }
}
extension Exercise {
    // Le palier arrive en nombre (1, 2, 3) ou en lettre (« C », « R ») selon les données du site.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sousPartie = try c.decodeIfPresent(String.self, forKey: .sousPartie) ?? ""
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? ""
        enonce = try c.decodeIfPresent(String.self, forKey: .enonce) ?? ""
        reponse = try c.decodeIfPresent(String.self, forKey: .reponse) ?? ""
        choix = try c.decodeIfPresent(String.self, forKey: .choix) ?? ""
        correction = try c.decodeIfPresent(String.self, forKey: .correction) ?? ""
        image = try c.decodeIfPresent(String.self, forKey: .image) ?? ""
        variables = try c.decodeIfPresent(String.self, forKey: .variables) ?? ""
        figure = try c.decodeIfPresent(String.self, forKey: .figure) ?? ""
        aide = try c.decodeIfPresent(String.self, forKey: .aide) ?? ""
        tolerance = try c.decodeIfPresent(String.self, forKey: .tolerance) ?? ""
        ref = try c.decodeIfPresent(String.self, forKey: .ref)
        if let texte = try? c.decodeIfPresent(String.self, forKey: .palier) ?? nil { palier = texte }
        else if let nombre = try? c.decodeIfPresent(Int.self, forKey: .palier) ?? nil { palier = String(nombre) }
        else { palier = nil }
    }
}
func canonicalChapter(_ s: String) -> String {
    s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
        .replacingOccurrences(of: "[^a-z0-9]+", with: "", options: .regularExpression)
}

// Notions « ⚡ Automatismes » / « Questions flash » : comptées à part, comme sur le site.
func estNotionAuto(_ label: String) -> Bool {
    label.range(of: "^\\s*(⚡\\s*)?(automatismes?\\b|questions flash)", options: [.regularExpression, .caseInsensitive]) != nil
}
// Fichiers « Remédiation – … » : le site public ne les montre pas dans les pages.
func estRemediation(_ nom: String) -> Bool {
    canonicalChapter(nom).hasPrefix("remediation")
}
// Comme le site, n'entrent pas dans les compteurs d'exercices : le cours pas à pas
// (palier C), le renforcement (palier R) et les notions ⚡.
func horsCompte(_ ex: Exercise) -> Bool {
    ex.palier == "R" || ex.palier == "C" || estNotionAuto(ex.sousPartie)
}
// Chapitres « Mes automatismes de … » : les réflexes chapitre par chapitre, comme sur le site.
func estChapitreEntree(_ titre: String) -> Bool {
    titre.range(of: "^\\s*mes automatismes|automatismes?\\s*[-–:]\\s*en arrivant|à maîtriser en arrivant", options: [.regularExpression, .caseInsensitive]) != nil
}
// Titre d'un automatisme : première ligne de l'énoncé, sans la Réf de cours « [cours 3ac47404] ».
func titreAuto(_ ex: Exercise) -> String {
    guard let premiere = ex.enonce.components(separatedBy: "\n").first else { return "" }
    guard let regex = try? NSRegularExpression(pattern: "\\s*\\[cours\\s+[0-9a-f]{8}\\]\\s*$", options: [.caseInsensitive]) else {
        return premiere.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    let sans = regex.stringByReplacingMatches(in: premiere, range: NSRange(location: 0, length: (premiere as NSString).length), withTemplate: "")
    return sans.trimmingCharacters(in: .whitespacesAndNewlines)
}
func refCoursAuto(_ ex: Exercise) -> String? {
    guard let premiere = ex.enonce.components(separatedBy: "\n").first else { return nil }
    let ns = premiere as NSString
    guard let regex = try? NSRegularExpression(pattern: "\\[cours\\s+([0-9a-f]{8})\\]\\s*$", options: [.caseInsensitive]),
          let m = regex.firstMatch(in: premiere, range: NSRange(location: 0, length: ns.length)),
          m.range(at: 1).location != NSNotFound else { return nil }
    return ns.substring(with: m.range(at: 1))
}
// Consigne d'un automatisme : l'énoncé sans sa première ligne (le titre).
func consigneAuto(_ ex: Exercise) -> String {
    let lignes = ex.enonce.components(separatedBy: "\n")
    guard lignes.count > 1 else { return "" }
    return lignes[1...].joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
}
func titreAutomatismeAffiche(_ titre: String) -> String {
    titre.hasPrefix("⭐") ? titre.dropFirst().trimmingCharacters(in: .whitespaces) + " ⭐" : titre
}
// Énoncé d'une question d'automatisme : sans sa première ligne (le titre), nombres déjà tirés.
func avecConsigne(_ ex: Exercise) -> Exercise {
    let consigne = consigneAuto(ex)
    guard !consigne.isEmpty else { return ex }
    return Exercise(sousPartie: ex.sousPartie, type: ex.type, enonce: consigne, reponse: ex.reponse, choix: ex.choix,
                    correction: ex.correction, image: ex.image, variables: "", figure: ex.figure, aide: ex.aide,
                    tolerance: ex.tolerance, ref: ex.ref, palier: ex.palier)
}
// Ordre des notions de « Mes automatismes » : N1, N1 bis, N2… puis G, D, P, A (comme le site).
func rangAutoNotion(_ label: String) -> Int {
    let ns = label as NSString
    guard let regex = try? NSRegularExpression(pattern: "^\\s*([NGDPA])(\\d+)\\s*(bis)?", options: [.caseInsensitive]),
          let m = regex.firstMatch(in: label, range: NSRange(location: 0, length: ns.length)) else { return 99999 }
    let lettre = ns.substring(with: m.range(at: 1)).uppercased()
    let numero = Int(ns.substring(with: m.range(at: 2))) ?? 0
    let bis = m.range(at: 3).location != NSNotFound ? 5 : 0
    let ordre = lettre.first.flatMap { "NGDPA".firstIndex(of: $0) }.map { "NGDPA".distance(from: "NGDPA".startIndex, to: $0) } ?? 5
    return ordre * 1000 + numero * 10 + bis
}
// Libellé du niveau suivant (« Pour être prêt en 3e »).
func libelleNiveauSuivant(_ id: String) -> String {
    switch id {
    case "6e": return "5e"
    case "5e": return "4e"
    case "4e": return "3e"
    case "3e": return "2nde"
    default: return "l’année suivante"
    }
}
// Les trois colonnes d'automatismes d'un niveau, comme sur le site.
func colonnesAutomatismes(_ niveau: String) -> [(palier: Int, icone: String, nom: String, petit: String)] {
    return [
        (1, "✅", "Avant la " + niveau, "Je dois maîtriser"),
        (2, "🚀", "Programme de " + niveau, "Je consolide cette année"),
        (3, "🎯", "Je maîtrise la " + niveau, "Pour être prêt en " + libelleNiveauSuivant(niveau))
    ]
}
struct Videos: Decodable { let chapitres: [Chapter] }
struct Chapter: Decodable, Identifiable {
    let niveau: String
    let section: String
    let chapitre: String
    let sousParties: [Topic]
    var id: String { "\(niveau)|\(section)|\(chapitre)" }
}
struct Topic: Decodable, Identifiable {
    let label: String
    let videos: [String]
    var lien: String?
    var id: String { label }
}

// Lien d'une notion (MathALÉA, autre page du site…), format du site :
// « Nom | adresse » ou seulement l'adresse, un lien par ligne ou séparés par « ; ».
struct SiteLink: Identifiable {
    let id: Int
    let nom: String
    let adresse: String
    let interne: Bool
}

func lireLiens(_ brut: String?) -> [SiteLink] {
    guard let brut, !brut.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
    var liens: [SiteLink] = []
    let lignes = brut.components(separatedBy: .newlines).flatMap { $0.components(separatedBy: " ; ") }
    for ligne in lignes {
        let ligne = ligne.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ligne.isEmpty else { continue }
        // « Nom | adresse », « Nom : adresse » ou adresse seule.
        var nom = ""; var adresse = ligne
        if let range = ligne.range(of: "\\s*[|:]\\s*((?:https?://|www\\.|coopmaths\\.fr|/(?!/))\\S*)$", options: .regularExpression) {
            nom = String(ligne[ligne.startIndex..<range.lowerBound]).trimmingCharacters(in: CharacterSet(charactersIn: "|: "))
            adresse = String(ligne[range.upperBound...])
        }
        if adresse.hasPrefix("www.") || adresse.hasPrefix("coopmaths.fr") { adresse = "https://" + adresse }
        let interne = adresse.hasPrefix("/") || adresse.lowercased().range(of: "^https?://(www\\.)?lequartheuremaths\\.fr(/|$)", options: .regularExpression) != nil
        if nom.isEmpty {
            nom = adresse.range(of: "coopmaths|mathalea", options: [.regularExpression, .caseInsensitive]) != nil ? "S’entraîner sur Mathalea" : (interne ? "Voir aussi" : "Lien")
        }
        liens.append(SiteLink(id: liens.count, nom: nom, adresse: adresse, interne: interne))
    }
    return liens
}

func ouvrirLien(_ adresse: String) {
    var s = adresse.trimmingCharacters(in: .whitespacesAndNewlines)
    if s.hasPrefix("/") { s = "https://lequartheuremaths.fr" + s }
    guard let url = URL(string: s), url.scheme == "https" || url.scheme == "http" else { return }
    UIApplication.shared.open(url)
}

// Phase A : catalogue distant (fichiers JSON publics) avec cache local validé.
// Priorité : dernier catalogue distant validé → contenu embarqué. Une mise à jour
// défectueuse n'est jamais activée : les fichiers sont téléchargés et décodés dans
// une zone temporaire, puis basculés d'un bloc.
// Annonce du bandeau « Quoi de neuf ? » du site et documents par chapitre :
// servis tels quels par l'API, relus à chaque ouverture de l'application.
struct SiteAnnonce: Decodable, Equatable {
    let id: String
    let date: Int?
    let texte: String
    var lien: String?
    var lienTexte: String?
}
struct DocumentEntry: Decodable, Identifiable, Equatable {
    let id: String
    let niveau: String
    let chapitre: String
    var categorie: String?
    var nom: String
    var fichier: String
}

struct RemoteManifest: Decodable {
    let schema: Int?
    let version: String
    let site: String
    let exercices: [String]
    let variants: [String]
}

@MainActor final class CatalogStore: ObservableObject {
    static let shared = CatalogStore()
    // Hébergement statique vérifié ; les identifiants du manifest sont complétés
    // par l'app avec .json et les sous-dossiers exercices/ et variants/.
    static let apiBase = URL(string: "https://martinberranger8-eng.github.io/qhm-content-api/api/v1/")!
    @Published private(set) var contentVersion: String
    @Published private(set) var documents: [DocumentEntry] = []
    @Published private(set) var annonce: SiteAnnonce?
    private let cacheRoot: URL
    private let versionKey = "remote.catalog.version"
    private let etagKey = "remote.catalog.etag"

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        cacheRoot = support.appendingPathComponent("RemoteCatalog/v1", isDirectory: true)
        let defaults = UserDefaults.standard
        let fm = FileManager.default
        try? fm.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
        // Mises à jour interrompues : on nettoie les zones temporaires restantes.
        if let children = try? fm.contentsOfDirectory(at: support, includingPropertiesForKeys: nil) {
            for child in children where child.lastPathComponent.hasPrefix("staging-") {
                try? fm.removeItem(at: child)
            }
        }
        let saved = defaults.string(forKey: versionKey)
        if let saved, !Self.cacheIsValid(at: cacheRoot) {
            try? fm.removeItem(at: cacheRoot)
            try? fm.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
            defaults.removeObject(forKey: versionKey)
            contentVersion = "Embarquée"
        } else {
            contentVersion = saved.map { $0 + " (distant)" } ?? "Embarquée"
        }
    }

    private static func cacheIsValid(at root: URL) -> Bool {
        guard let data = try? Data(contentsOf: root.appendingPathComponent("site.json")) else { return false }
        return (try? JSONDecoder().decode(SiteData.self, from: data)) != nil
    }

    // Cache distant d'abord, puis contenu embarqué de l'app.
    func data(forResource name: String, subdirectory: String?) -> Data? {
        let directory = subdirectory.map { cacheRoot.appendingPathComponent($0, isDirectory: true) } ?? cacheRoot
        if let data = try? Data(contentsOf: directory.appendingPathComponent(name + ".json")) { return data }
        let bundleSub = subdirectory.map { "Content/" + $0 } ?? "Content"
        return Bundle.main.url(forResource: name, withExtension: "json", subdirectory: bundleSub).flatMap { try? Data(contentsOf: $0) }
    }
    func siteData() -> Data? { data(forResource: "site", subdirectory: nil) }
    func exerciseData(_ fichier: String) -> Data? { data(forResource: fichier, subdirectory: "exercices") }
    func variantData(_ fichier: String) -> Data? { data(forResource: fichier, subdirectory: "variants") }
    @Published var config = SiteConfig()
    private var documentsDecodes: [String: ExerciseDocument] = [:]
    // 🚀 Préchauffage dès le lancement : tous les fichiers d'exercices sont décodés en
    // arrière-plan (priorité basse), pour que chaque écran soit instantané, même la
    // première fois — et en particulier l'onglet « Mon espace ».
    func prechaufferExercices(fichiers: [ExerciseFile]) async {
        let manquants = fichiers.filter { documentsDecodes[$0.fichier] == nil }
        guard !manquants.isEmpty else { return }
        let donnees: [(String, Data?)] = manquants.map { ($0.fichier, exerciseData($0.fichier)) }
        let docs = await Task.detached(priority: .utility) { () -> [String: ExerciseDocument] in
            var d: [String: ExerciseDocument] = [:]
            for (fichier, donnee) in donnees {
                guard let donnee, let doc = try? JSONDecoder().decode(ExerciseDocument.self, from: donnee) else { continue }
                d[fichier] = doc
            }
            return d
        }.value
        for (fichier, doc) in docs { documentsDecodes[fichier] = doc }
    }
    // Décode et garde en mémoire un fichier d'exercices (les fichiers « Mes automatismes » font
    // plusieurs Mo et sont relus pour chaque notion, la recherche et les séries).
    func decodedExercise(_ fichier: String) -> ExerciseDocument? {
        if let memo = documentsDecodes[fichier] { return memo }
        guard let data = exerciseData(fichier), let doc = try? JSONDecoder().decode(ExerciseDocument.self, from: data) else { return nil }
        documentsDecodes[fichier] = doc
        return doc
    }

    // Extras du site (annonce, documents) : lus du cache pour l'ouverture hors ligne.
    func loadCachedExtras() {
        if let data = try? Data(contentsOf: cacheRoot.appendingPathComponent("documents.json")),
           let valeur = try? JSONDecoder().decode([DocumentEntry].self, from: data) { documents = valeur }
        if let data = try? Data(contentsOf: cacheRoot.appendingPathComponent("annonce.json")),
           let valeur = try? JSONDecoder().decode(SiteAnnonce.self, from: data) { annonce = valeur }
        if let data = try? Data(contentsOf: cacheRoot.appendingPathComponent("config.json")),
           let valeur = try? JSONDecoder().decode(SiteConfig.self, from: data) {
            config = valeur
            BanqueDefis.surcharge = valeur.defis
        }
    }

    // Relit l'annonce et les documents du site (fichiers légers, sans manifest) :
    // d'abord l'API miroir, puis le site lui-même. Retourne true si ça a changé.
    func fetchExtras() async -> Bool {
        func charger(_ cheminAPI: String, cheminSite: String) async -> Data? {
            if let data = try? await download(cheminAPI) { return data }
            return try? await downloadSite(cheminSite)
        }
        var change = false
        if let data = await charger("annonce.json", cheminSite: "donnees/publie/annonce.json"),
           let valeur = try? JSONDecoder().decode(SiteAnnonce.self, from: data), valeur != annonce {
            try? data.write(to: cacheRoot.appendingPathComponent("annonce.json"))
            annonce = valeur
            change = true
        }
        if let data = await charger("documents.json", cheminSite: "donnees/documents.json"),
           let valeur = try? JSONDecoder().decode([DocumentEntry].self, from: data), valeur != documents {
            try? data.write(to: cacheRoot.appendingPathComponent("documents.json"))
            documents = valeur
            change = true
        }
        // ⚙️ Configuration ajustable (phase 1) : défis du jour remplaçables à distance.
        if let data = try? await download("config.json"),
           let valeur = try? JSONDecoder().decode(SiteConfig.self, from: data), valeur != config {
            try? data.write(to: cacheRoot.appendingPathComponent("config.json"))
            config = valeur
            BanqueDefis.surcharge = valeur.defis
            change = true
        }
        return change
    }

    // Vérifie le manifest ; télécharge et valide une nouvelle version si nécessaire.
    // Retourne true si le catalogue local a été remplacé. Jamais d'exception propagée.
    func refresh() async -> Bool {
        guard let manifest = await fetchManifest() else { return false }
        if manifest.version == UserDefaults.standard.string(forKey: versionKey) { return false }
        let fm = FileManager.default
        let staging = cacheRoot.deletingLastPathComponent().appendingPathComponent("staging-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: staging.appendingPathComponent("exercices", isDirectory: true), withIntermediateDirectories: true)
            try fm.createDirectory(at: staging.appendingPathComponent("variants", isDirectory: true), withIntermediateDirectories: true)
            let site = try await download("site.json")
            _ = try JSONDecoder().decode(SiteData.self, from: site)
            try site.write(to: staging.appendingPathComponent("site.json"))
            // Téléchargements en parallèle (URLSession limite les connexions simultanées) :
            // la mise à jour du catalogue est bien plus rapide qu'en séquentiel.
            let telechargements: [(String, Data)] = try await withThrowingTaskGroup(of: (String, Data).self) { groupe in
                for id in manifest.exercices { groupe.addTask { ("ex:\(id)", try await self.download("exercices/\(id).json")) } }
                for id in manifest.variants { groupe.addTask { ("va:\(id)", try await self.download("variants/\(id).json")) } }
                var resultats: [(String, Data)] = []
                for try await paire in groupe { resultats.append(paire) }
                return resultats
            }
            for (cle, data) in telechargements {
                if cle.hasPrefix("va:") {
                    let id = String(cle.dropFirst(3))
                    _ = try JSONDecoder().decode([String: [ExerciseVariant]].self, from: data)
                    try data.write(to: staging.appendingPathComponent("variants").appendingPathComponent(id + ".json"))
                } else {
                    let id = String(cle.dropFirst(3))
                    _ = try JSONDecoder().decode(ExerciseDocument.self, from: data)
                    try data.write(to: staging.appendingPathComponent("exercices").appendingPathComponent(id + ".json"))
                }
            }
            if fm.fileExists(atPath: cacheRoot.path) { try fm.removeItem(at: cacheRoot) }
            try fm.moveItem(at: staging, to: cacheRoot)
            UserDefaults.standard.set(manifest.version, forKey: versionKey)
            documentsDecodes = [:]
            contentVersion = manifest.version + " (distant)"
            return true
        } catch {
            try? fm.removeItem(at: staging)
            return false
        }
    }

    private func fetchManifest() async -> RemoteManifest? {
        var request = URLRequest(url: Self.apiBase.appendingPathComponent("manifest.json"))
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let etag = UserDefaults.standard.string(forKey: etagKey) {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200, !data.isEmpty else { return nil }
            if let etag = http.value(forHTTPHeaderField: "ETag") {
                UserDefaults.standard.set(etag, forKey: etagKey)
            }
            let manifest = try JSONDecoder().decode(RemoteManifest.self, from: data)
            let validID = "^[A-Za-z0-9_-]+$"
            guard manifest.schema == nil || manifest.schema == 1,
                  manifest.version.range(of: validID, options: .regularExpression) != nil,
                  manifest.site == "site",
                  !manifest.exercices.isEmpty,
                  manifest.exercices.allSatisfy({ $0.range(of: validID, options: .regularExpression) != nil }),
                  manifest.variants.allSatisfy({ $0.range(of: validID, options: .regularExpression) != nil }) else { return nil }
            return manifest
        } catch {
            return nil
        }
    }

    private func download(_ path: String) async throws -> Data {
        var request = URLRequest(url: Self.apiBase.appendingPathComponent(path))
        request.timeoutInterval = 30
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, !data.isEmpty else { throw URLError(.badServerResponse) }
        return data
    }

    // Repli direct sur le site, comme le fait la page du site : certains fichiers
    // (documents) ne sont pas toujours servis à l'API miroir.
    private func downloadSite(_ chemin: String) async throws -> Data {
        var request = URLRequest(url: URL(string: "https://lequartheuremaths.fr/")!.appendingPathComponent(chemin))
        request.timeoutInterval = 30
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, !data.isEmpty else { throw URLError(.badServerResponse) }
        return data
    }
}

@MainActor final class Catalog: ObservableObject {
    @Published var chapters: [Chapter] = []
    @Published var exerciseFiles: [ExerciseFile] = []
    @Published var loading = false
    @Published var error: String?
    @Published private(set) var contentVersion = ""
    @Published private(set) var annonce: SiteAnnonce?
    @Published private(set) var documents: [DocumentEntry] = []

    func load() async {
        loading = true
        CatalogStore.shared.loadCachedExtras()
        decodeCatalog()
        loading = false
        await reloadRemote()
    }
    // Vérifie la source en ligne (catalogue, annonce, documents) : appelé à
    // l'ouverture et chaque retour dans l'application. Jamais bloquant.
    func reloadRemote() async {
        let catalogueChange = await CatalogStore.shared.refresh()
        let extrasChange = await CatalogStore.shared.fetchExtras()
        if catalogueChange || extrasChange { decodeCatalog() }
    }
    private func decodeCatalog() {
        do {
            guard let data = CatalogStore.shared.siteData() else { throw URLError(.fileDoesNotExist) }
            let site = try JSONDecoder().decode(SiteData.self, from: data)
            var allChapters = site.videos.chapitres
            for file in site.exercices {
                if estRemediation(file.chapitre) { continue }  // Comme le site : pas de chapitre remédiation.
                if !allChapters.contains(where: { $0.niveau == file.niveau && canonicalChapter($0.chapitre) == canonicalChapter(file.chapitre) }) {
                    allChapters.append(Chapter(niveau: file.niveau, section: "Exercices complémentaires", chapitre: file.chapitre,
                        sousParties: file.sousParties.map { Topic(label: $0.label, videos: [], lien: nil) }))
                }
            }
            chapters = allChapters
            exerciseFiles = site.exercices
            contentVersion = CatalogStore.shared.contentVersion
            annonce = CatalogStore.shared.annonce
            documents = CatalogStore.shared.documents
            error = nil
        } catch {
            self.error = "Impossible de charger les chapitres inclus dans l’application."
        }
    }
}

struct Level: Identifiable, Hashable {
    let id: String
    let name: String
    let symbol: String
    static let all = [
        Level(id: "6e", name: "6ème", symbol: "6.circle.fill"),
        Level(id: "5e", name: "5ème", symbol: "5.circle.fill"),
        Level(id: "4e", name: "4ème", symbol: "4.circle.fill"),
        Level(id: "3e", name: "3ème", symbol: "3.circle.fill"),
        Level(id: "2nd", name: "Seconde", symbol: "2.circle.fill"),
        Level(id: "1ere", name: "Première", symbol: "1.circle.fill"),
        Level(id: "Terminale", name: "Terminale", symbol: "graduationcap.circle.fill")
    ]
}

struct GlassHero: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: .rect(cornerRadius: 26))
        } else {
            content.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 26))
        }
    }
}

// Options de personnalisation : couleur, fond, icône et affichage.
struct AccentTheme: Identifiable {
    let id: String
    let name: String
    let light: (CGFloat, CGFloat, CGFloat)
    let dark: (CGFloat, CGFloat, CGFloat)
    let heroTop: (CGFloat, CGFloat, CGFloat)
    let heroBottom: (CGFloat, CGFloat, CGFloat)
    static let all: [AccentTheme] = [
        AccentTheme(id: "indigo", name: "Indigo", light: (67/255, 56/255, 202/255), dark: (165/255, 180/255, 252/255),
                    heroTop: (39/255, 35/255, 125/255), heroBottom: (91/255, 62/255, 190/255)),
        AccentTheme(id: "violet", name: "Violet", light: (109/255, 40/255, 217/255), dark: (196/255, 181/255, 253/255),
                    heroTop: (58/255, 16/255, 112/255), heroBottom: (124/255, 58/255, 237/255)),
        AccentTheme(id: "ocean", name: "Océan", light: (2/255, 132/255, 199/255), dark: (125/255, 211/255, 252/255),
                    heroTop: (12/255, 74/255, 110/255), heroBottom: (14/255, 116/255, 144/255)),
        AccentTheme(id: "forest", name: "Forêt", light: (5/255, 120/255, 85/255), dark: (110/255, 231/255, 183/255),
                    heroTop: (6/255, 78/255, 59/255), heroBottom: (5/255, 150/255, 105/255)),
        AccentTheme(id: "sunset", name: "Soleil", light: (194/255, 65/255, 12/255), dark: (253/255, 186/255, 116/255),
                    heroTop: (124/255, 45/255, 18/255), heroBottom: (220/255, 90/255, 18/255)),
        AccentTheme(id: "rose", name: "Rose", light: (190/255, 24/255, 93/255), dark: (249/255, 168/255, 212/255),
                    heroTop: (112/255, 11/255, 55/255), heroBottom: (200/255, 42/255, 100/255)),
        AccentTheme(id: "emeraude", name: "Émeraude", light: (13/255, 148/255, 136/255), dark: (94/255, 234/255, 212/255),
                    heroTop: (17/255, 94/255, 89/255), heroBottom: (16/255, 163/255, 127/255)),
        AccentTheme(id: "menthe", name: "Menthe", light: (22/255, 163/255, 74/255), dark: (134/255, 239/255, 172/255),
                    heroTop: (6/255, 78/255, 59/255), heroBottom: (34/255, 197/255, 94/255)),
        AccentTheme(id: "ambre", name: "Ambre", light: (202/255, 138/255, 4/255), dark: (253/255, 224/255, 71/255),
                    heroTop: (87/255, 60/255, 10/255), heroBottom: (234/255, 179/255, 8/255)),
        AccentTheme(id: "cerise", name: "Cerise", light: (220/255, 38/255, 38/255), dark: (252/255, 165/255, 165/255),
                    heroTop: (127/255, 29/255, 29/255), heroBottom: (220/255, 38/255, 38/255)),
        AccentTheme(id: "prune", name: "Prune", light: (162/255, 28/255, 175/255), dark: (240/255, 171/255, 252/255),
                    heroTop: (80/255, 7/255, 95/255), heroBottom: (168/255, 32/255, 180/255)),
        AccentTheme(id: "bleuroi", name: "Bleu roi", light: (37/255, 99/255, 235/255), dark: (147/255, 197/255, 253/255),
                    heroTop: (30/255, 58/255, 138/255), heroBottom: (59/255, 130/255, 246/255)),
        AccentTheme(id: "moka", name: "Moka", light: (146/255, 92/255, 44/255), dark: (217/255, 169/255, 122/255),
                    heroTop: (59/255, 37/255, 16/255), heroBottom: (146/255, 92/255, 44/255)),
        AccentTheme(id: "ardoise", name: "Ardoise", light: (71/255, 85/255, 105/255), dark: (178/255, 190/255, 205/255),
                    heroTop: (21/255, 32/255, 43/255), heroBottom: (71/255, 85/255, 105/255)),
        AccentTheme(id: "cyan", name: "Cyan", light: (8/255, 145/255, 178/255), dark: (165/255, 243/255, 252/255),
                    heroTop: (12/255, 74/255, 110/255), heroBottom: (6/255, 182/255, 212/255)),
        AccentTheme(id: "ciel", name: "Ciel", light: (12/255, 154/255, 214/255), dark: (186/255, 230/255, 253/255),
                    heroTop: (3/255, 105/255, 161/255), heroBottom: (56/255, 189/255, 248/255)),
        AccentTheme(id: "marine", name: "Marine", light: (30/255, 64/255, 175/255), dark: (147/255, 197/255, 253/255),
                    heroTop: (16/255, 36/255, 90/255), heroBottom: (37/255, 99/255, 235/255)),
        AccentTheme(id: "lavande", name: "Lavande", light: (139/255, 92/255, 246/255), dark: (221/255, 214/255, 254/255),
                    heroTop: (55/255, 26/255, 116/255), heroBottom: (167/255, 139/255, 250/255)),
        AccentTheme(id: "lilas", name: "Lilas", light: (140/255, 100/255, 225/255), dark: (226/255, 220/255, 255/255),
                    heroTop: (60/255, 34/255, 125/255), heroBottom: (180/255, 146/255, 252/255)),
        AccentTheme(id: "fuchsia", name: "Fuchsia", light: (192/255, 38/255, 211/255), dark: (240/255, 171/255, 252/255),
                    heroTop: (86/255, 11/255, 105/255), heroBottom: (217/255, 70/255, 239/255)),
        AccentTheme(id: "corail", name: "Corail", light: (244/255, 63/255, 94/255), dark: (253/255, 164/255, 175/255),
                    heroTop: (136/255, 19/255, 55/255), heroBottom: (244/255, 63/255, 94/255)),
        AccentTheme(id: "guimauve", name: "Guimauve", light: (219/255, 39/255, 119/255), dark: (251/255, 207/255, 232/255),
                    heroTop: (131/255, 24/255, 67/255), heroBottom: (236/255, 72/255, 153/255)),
        AccentTheme(id: "carmin", name: "Carmin", light: (153/255, 27/255, 27/255), dark: (252/255, 165/255, 165/255),
                    heroTop: (75/255, 10/255, 10/255), heroBottom: (185/255, 28/255, 28/255)),
        AccentTheme(id: "or", name: "Or", light: (217/255, 119/255, 6/255), dark: (252/255, 211/255, 77/255),
                    heroTop: (69/255, 26/255, 3/255), heroBottom: (245/255, 158/255, 11/255)),
        AccentTheme(id: "mandarine", name: "Mandarine", light: (234/255, 88/255, 12/255), dark: (253/255, 186/255, 116/255),
                    heroTop: (91/255, 33/255, 4/255), heroBottom: (249/255, 115/255, 22/255)),
        AccentTheme(id: "chocolat", name: "Chocolat", light: (124/255, 63/255, 32/255), dark: (214/255, 145/255, 96/255),
                    heroTop: (36/255, 17/255, 6/255), heroBottom: (124/255, 63/255, 32/255)),
        AccentTheme(id: "lime", name: "Lime", light: (77/255, 124/255, 15/255), dark: (190/255, 242/255, 100/255),
                    heroTop: (26/255, 46/255, 5/255), heroBottom: (101/255, 163/255, 13/255)),
        AccentTheme(id: "printemps", name: "Printemps", light: (16/255, 185/255, 129/255), dark: (167/255, 243/255, 208/255),
                    heroTop: (6/255, 90/255, 62/255), heroBottom: (16/255, 185/255, 129/255)),
        AccentTheme(id: "sauge", name: "Sauge", light: (74/255, 109/255, 76/255), dark: (183/255, 211/255, 186/255),
                    heroTop: (35/255, 54/255, 38/255), heroBottom: (94/255, 138/255, 100/255)),
        AccentTheme(id: "aubergine", name: "Aubergine", light: (113/255, 28/255, 99/255), dark: (226/255, 168/255, 200/255),
                    heroTop: (47/255, 13/255, 42/255), heroBottom: (147/255, 51/255, 130/255)),
    ]
    static func theme(id: String) -> AccentTheme { all.first { $0.id == id } ?? all[0] }
    func color(dark: Bool) -> Color {
        let c = dark ? self.dark : self.light
        return Color(red: c.0, green: c.1, blue: c.2)
    }
    var heroColors: [Color] {
        [Color(red: heroTop.0, green: heroTop.1, blue: heroTop.2), Color(red: heroBottom.0, green: heroBottom.1, blue: heroBottom.2)]
    }
    var uiColor: UIColor {
        UIColor { trait in
            let c = trait.userInterfaceStyle == .dark ? self.dark : self.light
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        }
    }
    var dynamicColor: Color { Color(uiColor: uiColor) }
}

// Le fond se compose : d'abord un motif, puis une couleur (combinés dans les réglages).
struct BackgroundPattern: Identifiable {
    let id: String
    let name: String
    let gradient: Bool          // dégradé doux de la couleur choisie
    let pattern: String?        // motif dessiné avec la couleur de l'app
    static let all: [BackgroundPattern] = [
        BackgroundPattern(id: "uni", name: "Uni", gradient: false, pattern: nil),
        BackgroundPattern(id: "degrade", name: "Dégradé", gradient: true, pattern: nil),
        BackgroundPattern(id: "grille", name: "Cahier", gradient: false, pattern: "grille"),
        BackgroundPattern(id: "points", name: "Points", gradient: false, pattern: "points"),
        BackgroundPattern(id: "millimetre", name: "Millimétré", gradient: false, pattern: "millimetre"),
        BackgroundPattern(id: "rayures", name: "Rayures", gradient: false, pattern: "rayures"),
        BackgroundPattern(id: "formules", name: "Formules", gradient: false, pattern: "formules"),
        BackgroundPattern(id: "etoiles", name: "Étoiles", gradient: false, pattern: "etoiles"),
        BackgroundPattern(id: "bulles", name: "Bulles", gradient: false, pattern: "bulles"),
        BackgroundPattern(id: "treillis", name: "Treillis", gradient: false, pattern: "treillis"),
        BackgroundPattern(id: "vague", name: "Vague", gradient: false, pattern: "vague"),
    ]
    static func theme(id: String) -> BackgroundPattern { all.first { $0.id == id } ?? all[0] }
}

// La couleur du fond : une teinte claire pour le jour, profonde pour la nuit.
struct BackgroundPalette: Identifiable {
    let id: String
    let name: String
    let light: (CGFloat, CGFloat, CGFloat)
    let dark: (CGFloat, CGFloat, CGFloat)
    static let all: [BackgroundPalette] = [
        BackgroundPalette(id: "neige", name: "Neige", light: (247/255, 248/255, 253/255), dark: (19/255, 19/255, 41/255)),
        BackgroundPalette(id: "violette", name: "Violette", light: (237/255, 233/255, 254/255), dark: (18/255, 18/255, 42/255)),
        BackgroundPalette(id: "ocean", name: "Océan", light: (224/255, 242/255, 254/255), dark: (8/255, 34/255, 55/255)),
        BackgroundPalette(id: "rosee", name: "Rosée", light: (253/255, 231/255, 255/255), dark: (27/255, 16/255, 54/255)),
        BackgroundPalette(id: "menthe", name: "Menthe", light: (217/255, 249/255, 231/255), dark: (6/255, 34/255, 24/255)),
        BackgroundPalette(id: "peche", name: "Pêche", light: (255/255, 237/255, 226/255), dark: (38/255, 20/255, 12/255)),
        BackgroundPalette(id: "lavande", name: "Lavande", light: (228/255, 231/255, 250/255), dark: (14/255, 16/255, 44/255)),
        BackgroundPalette(id: "sable", name: "Sable", light: (250/255, 244/255, 227/255), dark: (34/255, 28/255, 14/255)),
        BackgroundPalette(id: "fraise", name: "Fraise", light: (254/255, 226/255, 231/255), dark: (46/255, 14/255, 22/255)),
        BackgroundPalette(id: "citron", name: "Citron", light: (254/255, 249/255, 195/255), dark: (43/255, 35/255, 8/255)),
        BackgroundPalette(id: "kiwi", name: "Kiwi", light: (231/255, 250/255, 208/255), dark: (20/255, 40/255, 12/255)),
        BackgroundPalette(id: "turquoise", name: "Turquoise", light: (204/255, 251/255, 241/255), dark: (8/255, 42/255, 38/255)),
        BackgroundPalette(id: "nuit", name: "Nuit étoilée", light: (226/255, 232/255, 252/255), dark: (2/255, 6/255, 23/255)),
        BackgroundPalette(id: "cacao", name: "Cacao", light: (247/255, 235/255, 225/255), dark: (30/255, 20/255, 14/255)),
        BackgroundPalette(id: "argent", name: "Argent", light: (238/255, 242/255, 246/255), dark: (26/255, 30/255, 36/255)),
        BackgroundPalette(id: "braise", name: "Braise", light: (254/255, 226/255, 213/255), dark: (52/255, 14/255, 8/255)),
    ]
    static func theme(id: String) -> BackgroundPalette { all.first { $0.id == id } ?? all[0] }
    var baseColor: Color { Color(red: light.0, green: light.1, blue: light.2) }
    var darkColor: Color { Color(red: dark.0, green: dark.1, blue: dark.2) }
    // Second ton du dégradé : plus clair le jour, plus sombre la nuit.
    func tone2(dark: Bool) -> Color {
        func melange(_ a: (CGFloat, CGFloat, CGFloat), _ b: (CGFloat, CGFloat, CGFloat), _ t: CGFloat) -> (CGFloat, CGFloat, CGFloat) {
            (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t, a.2 + (b.2 - a.2) * t)
        }
        let base = dark ? self.dark : self.light
        let m = dark ? melange(base, (0, 0, 0), 0.30) : melange(base, (1, 1, 1), 0.35)
        return Color(red: m.0, green: m.1, blue: m.2)
    }
}

// Icône de l'app : saisonnière hivernale par défaut, ou classique.
struct IconOption: Identifiable {
    let id: String
    let name: String
    let alternateName: String?
    static let hivernale = IconOption(id: "hivernale", name: "Hivernale", alternateName: nil)
    static let classique = IconOption(id: "classique", name: "Classique", alternateName: "Hiver")
    static let all = [hivernale, classique]
    static func option(id: String) -> IconOption { all.first { $0.id == id } ?? hivernale }
}

// Shared across the UIKit tab controller and all SwiftUI hosting controllers.
@MainActor final class AppearanceController: ObservableObject {
    static let shared = AppearanceController()
    @Published private(set) var selection: String
    @Published private(set) var accentID: String
    @Published private(set) var backgroundPatternID: String
    @Published private(set) var backgroundPaletteID: String
    @Published private(set) var iconStyle: String
    @Published private(set) var decorations: Bool
    @Published private(set) var compactCards: Bool
    @Published private(set) var textSizeID: String
    @Published private(set) var roundedCards: Bool
    @Published private(set) var cardShadows: Bool
    @Published private(set) var haptics: Bool
    private let themeKey = "appearance.theme"
    private let accentKey = "appearance.accent"
    private let backgroundKey = "appearance.background"
    private let iconKey = "appearance.icon"
    private let decorationsKey = "appearance.decorations"
    private let compactKey = "appearance.compact"
    private let textSizeKey = "appearance.textsize"
    private let roundedKey = "appearance.rounded"
    private let shadowsKey = "appearance.shadows"
    private let hapticsKey = "appearance.haptics"
    private let patternKey = "appearance.bg.pattern"
    private let paletteKey = "appearance.bg.palette"
    private init() {
        let defaults = UserDefaults.standard
        let savedTheme = defaults.string(forKey: themeKey) ?? "automatic"
        selection = ["automatic", "light", "dark"].contains(savedTheme) ? savedTheme : "automatic"
        let savedAccent = defaults.string(forKey: accentKey) ?? AccentTheme.all[0].id
        accentID = AccentTheme.all.contains { $0.id == savedAccent } ? savedAccent : AccentTheme.all[0].id
        // Migration de l'ancien réglage unique vers le duo motif + couleur.
        if defaults.string(forKey: patternKey) == nil, let ancien = defaults.string(forKey: backgroundKey),
           let paire = Self.migrationFond[ancien] {
            defaults.set(paire.motif, forKey: patternKey)
            defaults.set(paire.couleur, forKey: paletteKey)
        }
        let savedPattern = defaults.string(forKey: patternKey) ?? BackgroundPattern.all[0].id
        backgroundPatternID = BackgroundPattern.all.contains { $0.id == savedPattern } ? savedPattern : BackgroundPattern.all[0].id
        let savedPalette = defaults.string(forKey: paletteKey) ?? BackgroundPalette.all[0].id
        backgroundPaletteID = BackgroundPalette.all.contains { $0.id == savedPalette } ? savedPalette : BackgroundPalette.all[0].id
        let savedIcon = defaults.string(forKey: iconKey) ?? IconOption.hivernale.id
        iconStyle = IconOption.all.contains { $0.id == savedIcon } ? savedIcon : IconOption.hivernale.id
        decorations = defaults.object(forKey: decorationsKey) as? Bool ?? true
        compactCards = defaults.object(forKey: compactKey) as? Bool ?? false
        let savedText = defaults.string(forKey: textSizeKey) ?? "system"
        textSizeID = ["system", "petit", "moyen", "grand", "tresgrand"].contains(savedText) ? savedText : "system"
        roundedCards = defaults.object(forKey: roundedKey) as? Bool ?? true
        cardShadows = defaults.object(forKey: shadowsKey) as? Bool ?? true
        haptics = defaults.object(forKey: hapticsKey) as? Bool ?? true
    }
    // Ancien fond → (motif, couleur).
    private struct MigrationFond { let motif: String; let couleur: String }
    private static let migrationFond: [String: MigrationFond] = [
        "aurora": .init(motif: "degrade", couleur: "violette"),
        "plain": .init(motif: "uni", couleur: "neige"),
        "ocean": .init(motif: "degrade", couleur: "ocean"),
        "dusk": .init(motif: "degrade", couleur: "rosee"),
        "foret": .init(motif: "degrade", couleur: "menthe"),
        "peche": .init(motif: "degrade", couleur: "peche"),
        "cahier": .init(motif: "grille", couleur: "neige"),
        "points": .init(motif: "points", couleur: "neige"),
        "millimetre": .init(motif: "millimetre", couleur: "neige"),
        "rayures": .init(motif: "rayures", couleur: "neige"),
        "formules": .init(motif: "formules", couleur: "neige"),
        "etoiles": .init(motif: "etoiles", couleur: "neige"),
        "bulles": .init(motif: "bulles", couleur: "neige")
    ]
    func select(_ value: String) {
        guard ["automatic", "light", "dark"].contains(value) else { return }
        UserDefaults.standard.set(value, forKey: themeKey)
        selection = value
    }
    func selectAccent(_ id: String) {
        guard AccentTheme.all.contains(where: { $0.id == id }) else { return }
        UserDefaults.standard.set(id, forKey: accentKey)
        accentID = id
    }
    func selectBackgroundPattern(_ id: String) {
        guard BackgroundPattern.all.contains(where: { $0.id == id }) else { return }
        UserDefaults.standard.set(id, forKey: patternKey)
        backgroundPatternID = id
    }
    func selectBackgroundPalette(_ id: String) {
        guard BackgroundPalette.all.contains(where: { $0.id == id }) else { return }
        UserDefaults.standard.set(id, forKey: paletteKey)
        backgroundPaletteID = id
    }
    func selectIcon(_ id: String) {
        guard let option = IconOption.all.first(where: { $0.id == id }) else { return }
        UserDefaults.standard.set(option.id, forKey: iconKey)
        iconStyle = option.id
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-qhm-preview") { return }
        #endif
        UIApplication.shared.setAlternateIconName(option.alternateName) { _ in }
    }
    func toggleDecorations() {
        decorations.toggle()
        UserDefaults.standard.set(decorations, forKey: decorationsKey)
    }
    func toggleCompact() {
        compactCards.toggle()
        UserDefaults.standard.set(compactCards, forKey: compactKey)
    }
    func selectTextSize(_ id: String) {
        guard ["system", "petit", "moyen", "grand", "tresgrand"].contains(id) else { return }
        UserDefaults.standard.set(id, forKey: textSizeKey)
        textSizeID = id
    }
    func toggleRoundedCards() {
        roundedCards.toggle()
        UserDefaults.standard.set(roundedCards, forKey: roundedKey)
    }
    func toggleCardShadows() {
        cardShadows.toggle()
        UserDefaults.standard.set(cardShadows, forKey: shadowsKey)
    }
    func toggleHaptics() {
        haptics.toggle()
        UserDefaults.standard.set(haptics, forKey: hapticsKey)
    }
    // Taille du texte appliquée à toute l'app : nil = suit le réglage de l'appareil.
    var dynamicTextSize: DynamicTypeSize? {
        switch textSizeID {
        case "petit": return .small
        case "moyen": return .medium
        case "grand": return .large
        case "tresgrand": return .xLarge
        default: return nil
        }
    }
    // L'icône choisie est conservée ; couleurs et options reviennent aux réglages d'origine.
    func resetAppearance() {
        select("automatic")
        selectAccent(AccentTheme.all[0].id)
        selectBackgroundPattern(BackgroundPattern.all[0].id)
        selectBackgroundPalette(BackgroundPalette.all[0].id)
        if decorations != true { toggleDecorations() }
        if compactCards != false { toggleCompact() }
        selectTextSize("system")
        if roundedCards != true { toggleRoundedCards() }
        if cardShadows != true { toggleCardShadows() }
        if haptics != true { toggleHaptics() }
    }
    var scheme: ColorScheme? {
        switch selection { case "light": return .light; case "dark": return .dark; default: return nil }
    }
    var uiStyle: UIUserInterfaceStyle {
        switch selection { case "light": return .light; case "dark": return .dark; default: return .unspecified }
    }
    var accent: Color {
        AccentTheme.theme(id: accentID).dynamicColor
    }
    var accentUIColor: UIColor {
        AccentTheme.theme(id: accentID).uiColor
    }
}
struct ThemedTabRoot<Content: View>: View {
    @ObservedObject var appearance: AppearanceController
    let progress: LocalProgress
    let content: Content
    var body: some View {
        let base = content.environmentObject(appearance).preferredColorScheme(appearance.scheme)
        Group {
            if let taille = appearance.dynamicTextSize { base.dynamicTypeSize(taille) }
            else { base }
        }
        .overlay(alignment: .topTrailing) { PastilleFlamme(progress: progress, appearance: appearance) }
    }
}

// 🔥 La flamme des jours d'entraînement d'affilée, toujours visible en haut à droite.
// Elle rebondit et s'entoure d'un halo à chaque fois que la série gagne un jour.
struct PastilleFlamme: View {
    @ObservedObject var progress: LocalProgress
    @ObservedObject var appearance: AppearanceController
    @Environment(\.accessibilityReduceMotion) private var mouvementReduit
    @State private var pulse = false
    @State private var halo = false
    @State private var dernier = -1
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "flame.fill")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Color(red: 0.95, green: 0.45, blue: 0.15))
                .scaleEffect(pulse ? 1.55 : 1)
                .offset(y: pulse ? -3 : 0)
            Text("\(progress.streakJours)")
                .font(.caption.bold()).monospacedDigit()
                .foregroundStyle(progress.streakJours > 0 ? Color.primary : Color.secondary)
        }
        .padding(.horizontal, 11).padding(.vertical, 7)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))
        .overlay {
            if halo {
                Capsule().strokeBorder(Color(red: 0.95, green: 0.45, blue: 0.15).opacity(0.55), lineWidth: 2.5)
                    .scaleEffect(1.2).blur(radius: 2)
            }
        }
        .scaleEffect(pulse ? 1.12 : 1)
        .scaleEffect(pop ? 1.18 : 1)
        .overlay { ForEach(etincelles) { VueEtincelle(etincelle: $0) } }
        .animation(.spring(response: 0.32, dampingFraction: 0.5), value: pulse)
        .animation(.spring(response: 0.3, dampingFraction: 0.5), value: pop)
        .animation(.easeOut(duration: 0.9), value: halo)
        .onAppear { dernier = progress.streakJours; dernierSolved = solvedTotal }
        .onChange(of: solvedTotal) { nouveau in
            let ancien = dernierSolved
            dernierSolved = nouveau
            guard ancien >= 0, nouveau > ancien else { return }
            guard !mouvementReduit else { return }
            // ⚡ Effet « Click Spark » : une gerbe d'étincelles à chaque exercice réussi.
            pop = true
            let teintes: [Color] = [
                Color(red: 0.98, green: 0.55, blue: 0.10), Color(red: 0.95, green: 0.45, blue: 0.15),
                Color(red: 1.0, green: 0.78, blue: 0.25), Color(red: 0.93, green: 0.32, blue: 0.10)]
            etincelles = (0..<12).map { i in
                let angle = Double(i) / 12.0 * 2 * .pi + Double.random(in: -0.15...0.15)
                let dist = CGFloat.random(in: 26...46)
                return Etincelle(dx: CGFloat(cos(angle)) * dist, dy: CGFloat(sin(angle)) * dist,
                                 taille: CGFloat.random(in: 5...9), couleur: teintes[i % teintes.count],
                                 delai: Double.random(in: 0...0.12))
            }
            Task { try? await Task.sleep(nanoseconds: 1_200_000_000); etincelles = [] }
            Task { try? await Task.sleep(nanoseconds: 380_000_000); pop = false }
        }
        .onChange(of: progress.streakJours) { nouveau in
            let ancien = dernier
            dernier = nouveau
            guard nouveau > ancien, ancien >= 0 else { return }
            if mouvementReduit {
                if appearance.haptics { UINotificationFeedbackGenerator().notificationOccurred(.success) }
                return
            }
            pulse = true
            halo = true
            if appearance.haptics { UINotificationFeedbackGenerator().notificationOccurred(.success) }
            Task {
                try? await Task.sleep(nanoseconds: 1_100_000_000)
                pulse = false
                halo = false
            }
        }
        .padding(.top, 4).padding(.trailing, 10)
        .accessibilityLabel("\(progress.streakJours) jours d’entraînement d’affilé")
        .accessibilityIdentifier("streak.badge")
    }
    // Le nombre total d'exercices réussis sur l'app : la flamme réagit à chaque nouveau succès.
    private var solvedTotal: Int { progress.solvedCount }
    @State private var pop = false
    @State private var etincelles: [Etincelle] = []
    @State private var dernierSolved = -1
    // Une étincelle qui vole hors de la flamme.
    private struct Etincelle: Identifiable {
        let id = UUID()
        let dx: CGFloat, dy: CGFloat, taille: CGFloat, couleur: Color, delai: Double
    }
    private struct VueEtincelle: View {
        let etincelle: Etincelle
        @State private var parti = false
        var body: some View {
            Capsule().fill(etincelle.couleur)
                .frame(width: etincelle.taille, height: etincelle.taille * 0.5)
                .scaleEffect(parti ? 0.15 : 1)
                .offset(x: parti ? etincelle.dx : 0, y: parti ? etincelle.dy : 0)
                .opacity(parti ? 0 : 1)
                .onAppear { withAnimation(.easeOut(duration: 0.75).delay(etincelle.delai)) { parti = true } }
                .allowsHitTesting(false)
        }
    }
}

// Native UIKit tab bar, as in Note's: iOS 26 supplies the system Liquid Glass;
// iOS 16–25 use the platform's standard translucent tab bar.
struct ContentView: View {
    @StateObject private var catalog = Catalog()
    @StateObject private var progress = LocalProgress()
    @State private var selectedTab: Int
    @StateObject private var appearance = AppearanceController.shared
    @Environment(\.scenePhase) private var scenePhase
    // LQHM-X : jeton d'accueil. Le changer reconstruit l'interface de premier
    // niveau (onglet Accueil, pile de navigation vide, recherche vidée).
    @State private var accueilJeton = UUID()
    @State private var retourAccueilEnAttente = false
    @State private var chargementLance = false
    init(initialTab: Int = 0) { _selectedTab = State(initialValue: initialTab) }
    var body: some View {
        NativeMathTabShell(selectedTab: $selectedTab, catalog: catalog, progress: progress, appearance: appearance)
            .id(accueilJeton)
            .ignoresSafeArea()
            .task {
                guard !chargementLance else { return }
                chargementLance = true
                await catalog.load()
                // 🚀 Le catalogue est prêt : on décode tout en arrière-plan maintenant,
                // pour qu'aucun écran n'ait à le faire pendant la navigation.
                await CatalogStore.shared.prechaufferExercices(fichiers: catalog.exerciseFiles)
            }
            .fullScreenCover(item: $progress.feteSerie) { fete in
                PleinEcranSucces(titre: fete.titre, sousTitre: "Continue comme ça, la flamme grandit !",
                                 symbole: "flame.fill", couleur: Color(red: 0.95, green: 0.45, blue: 0.15),
                                 onFermer: { progress.fermerFete() })
            }
            // LQHM-X : quitter l'app ou verrouiller l'iPhone → retour sur la page d'accueil.
            .onChange(of: scenePhase) { phase in
                if phase == .background { armerRetourAccueil() }
                else if phase == .active, retourAccueilEnAttente {
                    retourAccueilEnAttente = false
                    // Même rafraîchissement du catalogue qu'avant, au retour au premier plan.
                    Task { await catalog.reloadRemote() }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in
                armerRetourAccueil()
            }
            .onOpenURL { url in
                if url.scheme?.lowercased() == "lqhm" { revenirAccueil() }
            }
    }
    private func revenirAccueil() {
        progress.fermerFete()
        selectedTab = 0
        accueilJeton = UUID()
    }
    private func armerRetourAccueil() {
        retourAccueilEnAttente = true
        revenirAccueil()
    }
}
struct NativeMathTabShell: UIViewControllerRepresentable {
    @Binding var selectedTab: Int
    let catalog: Catalog
    let progress: LocalProgress
    @ObservedObject var appearance: AppearanceController
    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }
    func makeUIViewController(context: Context) -> UITabBarController {
        let controller = UITabBarController()
        controller.delegate = context.coordinator
        let home = UIHostingController(rootView: ThemedTabRoot(appearance: appearance, progress: progress, content: HomeTabView(catalog: catalog).environmentObject(progress)))
        let space = UIHostingController(rootView: ThemedTabRoot(appearance: appearance, progress: progress, content: MySpaceView(catalog: catalog).environmentObject(progress)))
        let settings = UIHostingController(rootView: ThemedTabRoot(appearance: appearance, progress: progress, content: SettingsView(catalog: catalog).environmentObject(progress)))
        home.tabBarItem = UITabBarItem(title: "Accueil", image: UIImage(systemName: "house"), selectedImage: UIImage(systemName: "house.fill"))
        space.tabBarItem = UITabBarItem(title: "Mon espace", image: UIImage(systemName: "person.crop.circle"), selectedImage: UIImage(systemName: "person.crop.circle.fill"))
        settings.tabBarItem = UITabBarItem(title: "Réglages", image: UIImage(systemName: "gearshape"), selectedImage: UIImage(systemName: "gearshape.fill"))
        [home, space, settings].forEach { $0.view.backgroundColor = .clear }
        controller.setViewControllers([home, space, settings], animated: false)
        let selected = AppearanceController.shared.accentUIColor
        if #unavailable(iOS 26.0) {
            let appearance = UITabBarAppearance()
            appearance.configureWithDefaultBackground()
            for item in [appearance.stackedLayoutAppearance, appearance.inlineLayoutAppearance, appearance.compactInlineLayoutAppearance] {
                item.selected.iconColor = selected
                item.selected.titleTextAttributes = [.foregroundColor: selected]
                item.normal.iconColor = .secondaryLabel
                item.normal.titleTextAttributes = [.foregroundColor: UIColor.secondaryLabel]
            }
            controller.tabBar.standardAppearance = appearance
            controller.tabBar.scrollEdgeAppearance = appearance
        }
        // On iOS 26 leave the system material untouched, allowing the actual Liquid Glass bar.
        controller.tabBar.tintColor = selected
        controller.tabBar.unselectedItemTintColor = .secondaryLabel
        controller.selectedIndex = min(max(selectedTab, 0), 2)
        updateAppearance(controller)
        return controller
    }
    func updateUIViewController(_ controller: UITabBarController, context: Context) {
        context.coordinator.parent = self
        if controller.selectedIndex != selectedTab { controller.selectedIndex = min(max(selectedTab, 0), 2) }
        updateAppearance(controller)
    }
    private func updateAppearance(_ controller: UITabBarController) {
        controller.tabBar.tintColor = appearance.accentUIColor
        let style = appearance.uiStyle
        if controller.overrideUserInterfaceStyle != style { controller.overrideUserInterfaceStyle = style }
        // UIHostingController instances have independent SwiftUI environments. Keep the
        // system bar, each tab, and any presented controller on the same selected style.
        for child in controller.viewControllers ?? [] where child.overrideUserInterfaceStyle != style {
            child.overrideUserInterfaceStyle = style
        }
    }
    final class Coordinator: NSObject, UITabBarControllerDelegate {
        var parent: NativeMathTabShell
        init(parent: NativeMathTabShell) { self.parent = parent }
        func tabBarController(_ tabBarController: UITabBarController, didSelect viewController: UIViewController) {
            parent.selectedTab = tabBarController.selectedIndex
        }
    }
}

// MARK: - Dérive LQHM-X (usage personnel, hors app officielle)

/// Deux ajouts seulement par rapport à l'app officielle :
///  1. le code secret (comparé exactement, majuscule comprise), tapé dans la
///     barre de recherche puis validé avec la touche Entrée du clavier, vide la
///     barre et ouvre Note's (avec la demande de retour one-shot) ;
///  2. au retour au premier plan (après avoir quitté l'app ou verrouillé
///     l'iPhone, ou par l'URL lqhm://), LQHM revient sur sa page d'accueil.
enum DriftLQHM {
    /// Code secret, comparé tel quel (majuscule comprise) après suppression des espaces
    /// autour, puis validé avec la touche Entrée (Rechercher) du clavier.
    static let codeSecret = "Mt8"
    /// MODE INTÉGRÉ (hôte Note's) : l'hôte pose cette closure au lancement ;
    /// le module l'appelle à la validation du code (Mt8) pour basculer
    /// in-process vers l'interface conteneur. Si nil → repli URL (mode standalone).
    static var demandeConteneur: (() -> Void)?
    /// Portes essayées dans l'ordre avec open() direct, SANS gate canOpenURL (le gate
    /// a bloqué toutes les ouvertures en 1.0.1 : open() n'exige pas la liste de queries,
    /// seul canOpenURL l'exige). Variantes Note's 1/2/3 avec demande de retour one-shot
    /// (`ret`), puis les schémas nus. Une Note's officielle ignore `ret` et s'ouvre.
    static let portes = [
        "livecontainer://open?ret=lqhm%3A%2F%2F",
        "notes2://open?ret=lqhm%3A%2F%2F",
        "notes3://open?ret=lqhm%3A%2F%2F",
        "notes://open?ret=lqhm%3A%2F%2F",
        "livecontainer://",
        "notes2://",
        "notes3://",
        "notes://"
    ]
    /// Ouvre la première porte qui répond ; sinon rapporte un diagnostic lisible
    /// (rapport vide si succès : Note's passe au premier plan, l'alerte serait inutile).
    static func ouvrirNotes(rapport: @escaping (String) -> Void) {
        var essais: [String] = []
        func tenter(_ i: Int) {
            guard i < portes.count else {
                rapport("Note's n'a pas répondu.\n" + essais.joined(separator: "\n")
                        + "\n\nVérifie : Note's installée (compte gratuit : 3 apps max) ;"
                        + " LQHM-X installée séparément, pas en invité dans Note's.")
                return
            }
            guard let url = URL(string: portes[i]) else { tenter(i + 1); return }
            let scheme = url.scheme ?? "?"
            let interrogeable = UIApplication.shared.canOpenURL(url)
            UIApplication.shared.open(url, options: [:]) { succes in
                if succes { rapport(""); return }
                essais.append("\(scheme) : échec (canOpenURL=\(interrogeable ? "oui" : "non"))")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { tenter(i + 1) }
            }
        }
        // Petit délai : laisse le clavier et la recherche se fermer avant le changement d'app.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { tenter(0) }
    }
}

struct HomeTabView: View {
    @ObservedObject var catalog: Catalog
    @EnvironmentObject private var appearance: AppearanceController
    @State private var globalSearch = ""
    @State private var diagnosticPortes = ""
    var body: some View {
        NavigationStack {
            Group {
                if catalog.loading && catalog.chapters.isEmpty { ProgressView("Chargement des chapitres…") }
                else if let error = catalog.error, catalog.chapters.isEmpty {
                    VStack(spacing: 16) {
                        Image(systemName: "exclamationmark.triangle").font(.largeTitle)
                        Text(error).multilineTextAlignment(.center)
                        Button("Réessayer") { Task { await catalog.load() } }.buttonStyle(.borderedProminent)
                    }.padding()
                } else if globalSearch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    SiteHomeView(catalog: catalog)
                        .refreshable { await catalog.reloadRemote() }
                } else { SiteSearchView(catalog: catalog, query: globalSearch) }
            }
            .navigationTitle("Quart d’Heure Maths").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $globalSearch, prompt: "Rechercher une notion, un chapitre")
            // LQHM-X : code secret exact (majuscule comprise) + touche Entrée → barre vidée, Note's s'ouvre.
            .onSubmit(of: .search) {
                guard globalSearch.trimmingCharacters(in: .whitespacesAndNewlines) == DriftLQHM.codeSecret else { return }
                globalSearch = ""
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                if let basculer = DriftLQHM.demandeConteneur { basculer() }
                else { DriftLQHM.ouvrirNotes { rapport in
                    diagnosticPortes = rapport
                } }
            }
            .alert("Porte vers Note's", isPresented: Binding(
                get: { !diagnosticPortes.isEmpty },
                set: { if !$0 { diagnosticPortes = "" } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(diagnosticPortes) }
            .navigationDestination(for: Level.self) { level in LevelView(level: level, chapters: catalog.chapters.filter { $0.niveau == level.id }, exerciseFiles: catalog.exerciseFiles) }
        }.tint(SitePalette.indigo)
    }
}

enum SitePalette {
    static let violet = Color(red: 109/255, green: 40/255, blue: 217/255)
    static let orange = Color(red: 245/255, green: 158/255, blue: 11/255)
    // La couleur principale suit l'accentuation choisie dans les réglages.
    // Lecture directe des réglages : ce calcul ne dépend pas du contrôleur d'apparence
    // et peut être évalué depuis n'importe quel contexte.
    private static var accentThemeNow: AccentTheme {
        AccentTheme.theme(id: UserDefaults.standard.string(forKey: "appearance.accent") ?? AccentTheme.all[0].id)
    }
    static var indigo: Color { accentThemeNow.dynamicColor }
    static func heroGradient(_ theme: AccentTheme? = nil) -> LinearGradient {
        LinearGradient(colors: (theme ?? accentThemeNow).heroColors,
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
    static let card = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark ? UIColor(red: 28/255, green: 30/255, blue: 58/255, alpha: 1) : .white
    })
}

// 🎲 Une notion tirée au hasard, ouverte en feuille depuis l'accueil.
struct SurpriseCible: Identifiable {
    let id = UUID()
    let label: String
    let files: [ExerciseFile]
}

// 🎯 Le défi du jour : une banque de problèmes ORIGINAUX (hors du site), même esprit mais plus corsés.
// Le tirage est déterministe (graine = date + niveau) : tout le monde a le même problème le même jour.
func decFR(_ x: Double) -> String {
    let arrondi = (x * 1000000).rounded() / 1000000
    if arrondi == arrondi.rounded() { return String(Int(arrondi)) }
    var s = String(format: "%.6f", arrondi)
    while s.hasSuffix("0") { s.removeLast() }
    if s.hasSuffix(".") { s.removeLast() }
    return s.replacingOccurrences(of: ".", with: ",")
}

// Petit générateur déterministe, pour que le problème du jour soit identique chez tout le monde.
struct Generateur {
    private var etat: UInt64
    init(_ graine: UInt64) { etat = graine &* 0x9E3779B97F4A7C15 &+ 0x2545F4914F6CDD1D }
    private mutating func suivant() -> UInt64 {
        etat = etat &* 6364136223846793005 &+ 1442695040888963407
        return etat >> 11
    }
    mutating func entier(_ a: Int, _ b: Int) -> Int { a + Int(suivant() % UInt64(b - a + 1)) }
    mutating func choix<T>(_ liste: [T]) -> T { liste[Int(suivant() % UInt64(liste.count))] }
}

struct DefiProbleme {
    let genere: (inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String)
}

struct BanqueDefis {
    // Défis ajustés à distance (config.json de l'API phase 1) : prioritaires sur la banque intégrée.
    static var surcharge: [String: [DefiDistance]] = [:]
    static func probleme(niveau: String, graine: UInt64, graineHier: UInt64 = 0) -> (enonce: String, reponse: String, indice: String, explication: String)? {
        var gr = Generateur(graine)
        if let listeDistance = surcharge[niveau], !listeDistance.isEmpty {
            let choisi = listeDistance[indexJour(&gr, count: listeDistance.count, graineHier: graineHier)]
            return (choisi.enonce, choisi.reponse, choisi.indice, choisi.explication)
        }
        guard let liste = parNiveau[niveau], !liste.isEmpty else { return nil }
        var gv = Generateur(graine &+ 0x5DEECE66D)
        return liste[indexJour(&gr, count: liste.count, graineHier: graineHier)].genere(&gv)
    }
    // Le défi change TOUS les jours : l'index du jour n'est jamais celui d'hier
    // (déterministe quand même — la même date donne le même problème pour tout le monde).
    private static func indexJour(_ gr: inout Generateur, count: Int, graineHier: UInt64) -> Int {
        var index = gr.entier(0, count - 1)
        if count > 1 {
            var gh = Generateur(graineHier)
            let hier = gh.entier(0, count - 1)
            if index == hier { index = (index + 1) % count }
        }
        return index
    }
    static let parNiveau: [String: [DefiProbleme]] = [
        "6e": niveau6e, "5e": niveau5e, "4e": niveau4e, "3e": niveau3e,
        "2nd": niveau2nd, "1ere": niveau1ere, "Terminale": niveauTerminale
    ]
    private static let defi6e1: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let x = g.entier(4, 12), k = g.entier(3, 6), c = g.entier(3, 9)
        let total = k * x + c
        let enonce = "Le nombre mystère\n\nJe pense à un nombre. Quand je le multiplie par \(k), puis que j'ajoute \(c), j'obtiens \(total).\n\nQuel est ce nombre mystère ?"
        let reponse = "\(x)"
        let indice = "Recommence en partant de la fin : soustrais \(c), puis divise par \(k)."
        let explication = "En partant de la fin : \(total) − \(c) = \(total - c), puis ÷ \(k) → \(x). Le nombre mystère est \(x)."
        return (enonce, reponse, indice, explication)
    }
    private static let defi6e2: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let gs = g.entier(2, 9), e = g.entier(1, 5)
        let total = 2 * gs + e
        let enonce = "Le stylo et la gomme\n\nUn stylo et une gomme coûtent \(total) € en tout. Le stylo coûte \(e) € de plus que la gomme.\n\nCombien coûte la gomme, en euros ?"
        let reponse = "\(gs)"
        let indice = "Si le stylo coûtait le même prix que la gomme, le total baisserait de \(e) €."
        let explication = "\(total) − \(e) = \(2 * gs) € pour deux gommes : \(2 * gs) ÷ 2 = \(gs) €. La gomme coûte \(gs) €."
        return (enonce, reponse, indice, explication)
    }
    private static let defi6e3: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let x = g.entier(3, 9)
        let somme = 4 * x + 2
        let enonce = "Les frères et sœurs\n\nL'année dernière, Léo avait le triple de l'âge de sa sœur. Cette année, ils ont à eux deux \(somme) ans.\n\nQuel est l'âge de Léo cette année ?"
        let reponse = "\(3 * x + 1)"
        let indice = "L'année dernière, leurs deux âges s'ajoutaient pour \(4 * x) ans : cherche quatre parts égales."
        let explication = "L'année dernière : \(4 * x) ans en quatre parts → la sœur avait \(x) ans et Léo \(3 * x) ans. Cette année, Léo a \(3 * x + 1) ans."
        return (enonce, reponse, indice, explication)
    }
    private static let defi6e4: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let l = g.entier(3, 12), d = g.entier(2, 6)
        let per = 4 * l + 2 * d
        let aire = l * (l + d)
        let enonce = "Le rectangle secret\n\nUn rectangle a un périmètre de \(per) cm. Sa longueur dépasse sa largeur de \(d) cm.\n\nQuelle est son aire, en cm² ?"
        let reponse = "\(aire)"
        let indice = "Périmètre = 2 × (largeur + longueur). Pose longueur = largeur + \(d)."
        let explication = "Largeur : (\(per) − 2 × \(d)) ÷ 4 = \(l) cm ; longueur : \(l + d) cm. Aire : \(l) × \(l + d) = \(aire) cm²."
        return (enonce, reponse, indice, explication)
    }
    private static let defi6e5: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let n = g.entier(15, 30)
        let somme = n * (n + 1) / 2
        let enonce = "La somme de Gauss\n\nAjoute tous les nombres entiers de 1 à \(n).\n\nQue vaut cette somme ?"
        let reponse = "\(somme)"
        let indice = "Associe les nombres deux par deux : 1 avec \(n), 2 avec \(n - 1)…"
        let explication = "Astuce de Gauss : \(n) × (\(n) + 1) ÷ 2 = \(somme)."
        return (enonce, reponse, indice, explication)
    }
    private static let defi6e6: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let enonce = "Le sac de billes\n\nJ'ai plus de 10 billes et moins de 25. Si je les répartis en sacs de 4, il m'en reste 2. Si je les répartis en sacs de 6, il m'en reste encore 2.\n\nCombien ai-je de billes ?"
        let reponse = "14"
        let indice = "Cherche les nombres qui laissent 2 en divisant par 4, puis garde ceux qui marchent aussi pour 6."
        let explication = "Il faut 4 × k + 2 et 6 × m + 2 : 14 convient (4 × 3 + 2 = 14, 6 × 2 + 2 = 14). Entre 11 et 24, seul 14 marche."
        return (enonce, reponse, indice, explication)
    }
    private static let defi6e7: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let y = g.entier(2, 8), x = g.entier(1, 10)
        let n = x + y
        let somme = 2 * x + 5 * y
        let manque = somme - 2 * n
        let enonce = "Les jetons du porte-monnaie\n\nUne poche contient des jetons de 2 € et des jetons de 5 € : \(n) jetons en tout, pour une somme de \(somme) €.\n\nCombien y a-t-il de jetons de 5 € ?"
        let reponse = "\(y)"
        let indice = "Si tous les jetons valaient 2 €, la poche vaudrait \(2 * n) € : il manque \(manque) €, et chaque jeton de 5 € ajoute 3 €."
        let explication = "\(somme) − \(2 * n) = \(manque) ; chaque jeton de 5 € apporte 3 € de plus : \(manque) ÷ 3 = \(y) jetons de 5 €."
        return (enonce, reponse, indice, explication)
    }
    private static let defi6e8: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let c = g.choix([6, 9, 12, 15])
        let per = 4 * c
        let t = per / 3
        let enonce = "Carré et triangle\n\nUn carré de côté \(c) cm a exactement le même périmètre qu'un triangle équilatéral.\n\nQuel est le côté du triangle, en cm ?"
        let reponse = "\(t)"
        let indice = "Périmètre du carré : \(per) cm. Le triangle équilatéral a 3 côtés égaux."
        let explication = "Périmètre du carré : \(c) × 4 = \(per) cm. Chaque côté du triangle : \(per) ÷ 3 = \(t) cm."
        return (enonce, reponse, indice, explication)
    }
    private static let defi5e1: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let x = g.entier(4, 12), k = g.entier(2, 4), ss = g.entier(2, 6)
        let inter = k * x - ss
        let total = 2 * inter
        let enonce = "Le nombre mystère, version corsée\n\nJe pense à un nombre. Je le multiplie par \(k), je soustrais \(ss), puis je double le résultat : j'obtiens \(total).\n\nQuel est ce nombre ?"
        let reponse = "\(x)"
        let indice = "Part de la fin : \(total) ÷ 2 = \(inter), puis ajoute \(ss)."
        let explication = "\(total) ÷ 2 = \(inter) ; \(inter) + \(ss) = \(k * x) ; ÷ \(k) → \(x)."
        return (enonce, reponse, indice, explication)
    }
    private static let defi5e2: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let t = g.choix([500, 600, 900])
        let apres1 = 3 * t / 5
        let reste = 9 * t / 20
        let enonce = "La tarte\n\nUne tarte pèse \(t) g. J'en mange les deux cinquièmes, puis le quart de ce qu'il reste.\n\nQuelle masse de tarte reste-t-il, en grammes ?"
        let reponse = "\(reste)"
        let indice = "Après les deux cinquièmes, il reste les trois cinquièmes. Puis tu manges un quart de ce reste : il en reste les trois quarts."
        let explication = "Il reste \(t) × 3/5 = \(apres1) g, puis \(apres1) × 3/4 = \(reste) g."
        return (enonce, reponse, indice, explication)
    }
    private static let defi5e3: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let d = g.choix([3, 4, 6, 8])
        let km = 2.5 * Double(d)
        let enonce = "La carte au trésor\n\nSur une carte à l'échelle 1/250 000, deux villes sont distantes de \(d) cm.\n\nQuelle est la distance réelle, en km ?"
        let reponse = decFR(km)
        let indice = "1 cm sur la carte représente 250 000 cm réels. Combien de kilomètres ?"
        let explication = "\(d) cm représentent \(d) × 2,5 km = \(decFR(km)) km (car 250 000 cm = 2,5 km)."
        return (enonce, reponse, indice, explication)
    }
    private static let defi5e4: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let c1 = g.choix([8, 10, 12]), kk = g.choix([2, 4])
        let c2 = c1 - kk
        let aire = kk * (2 * c1 - kk)
        let enonce = "Les carrés imbriqués\n\nDans un carré de côté \(c1) cm, on place un carré de côté \(c2) cm.\n\nQuelle est l'aire de la bande qui reste, en cm² ?"
        let reponse = "\(aire)"
        let indice = "Aire de la bande = aire du grand carré − aire du petit carré."
        let explication = "\(c1)² − \(c2)² = \(c1 * c1) − \(c2 * c2) = \(aire) cm²."
        return (enonce, reponse, indice, explication)
    }
    private static let defi5e5: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let t0 = g.entier(-3, 5), a0 = g.entier(4, 8), b0 = g.entier(2, 5), c0 = g.entier(3, 7)
        let t1 = t0 - a0
        let t2 = t1 + b0
        let fin = t2 - c0
        let enonce = "La température\n\nÀ midi, il fait \(t0) °C. En fin d'après-midi, la température baisse de \(a0) °C. Dans la nuit, elle remonte de \(b0) °C, puis au petit matin elle baisse encore de \(c0) °C.\n\nQuelle est la température au petit matin ?"
        let reponse = "\(fin)"
        let indice = "Fais les changements un par un, en gardant bien les signes."
        let explication = "\(t0) − \(a0) = \(t1) ; \(t1) + \(b0) = \(t2) ; \(t2) − \(c0) = \(fin) °C."
        return (enonce, reponse, indice, explication)
    }
    private static let defi5e6: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let y = g.entier(3, 9), x = g.entier(4, 12)
        let n = x + y
        let p = 2 * x + 4 * y
        let trop = p - 2 * n
        let enonce = "La cour de ferme\n\nDans une cour, il y a des poules (2 pattes) et des moutons (4 pattes) : \(n) têtes et \(p) pattes.\n\nCombien y a-t-il de moutons ?"
        let reponse = "\(y)"
        let indice = "Si tous les animaux avaient 2 pattes, il y en aurait \(2 * n). Chaque mouton ajoute 2 pattes."
        let explication = "\(p) − \(2 * n) = \(trop) pattes en trop ; \(trop) ÷ 2 = \(y) moutons."
        return (enonce, reponse, indice, explication)
    }
    private static let defi5e7: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let a0 = g.choix([12, 15, 18, 21, 24])
        let b = (180 - a0) / 3
        let enonce = "Le triangle isocèle\n\nUn triangle isocèle a un angle au sommet qui mesure \(a0) ° de plus qu'un angle de la base.\n\nCombien mesure un angle de la base, en degrés ?"
        let reponse = "\(b)"
        let indice = "Les deux angles de la base sont égaux, et la somme des trois angles vaut 180°."
        let explication = "Soit b un angle de la base : b + b + (b + \(a0)) = 180 → 3b = \(180 - a0) → b = \(b)°."
        return (enonce, reponse, indice, explication)
    }
    private static let defi5e8: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let t = g.choix([32, 40, 56, 72])
        let reste = t / 8
        let enonce = "L'argent du week-end\n\nJ'ai dépensé les trois quarts de mon argent, puis la moitié de ce qui restait. Il me reste \(reste) €.\n\nCombien d'argent avais-je au départ, en euros ?"
        let reponse = "\(t)"
        let indice = "Après les trois quarts, il reste un quart. Après la moitié de ce quart, il reste un huitième du total."
        let explication = "Il reste 1/4 × 1/2 = 1/8 du total : \(reste) × 8 = \(t) €."
        return (enonce, reponse, indice, explication)
    }
    private static let defi4e1: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let v = g.choix([(60, 2, 15, 135), (60, 3, 30, 195), (72, 2, 45, 189), (90, 2, 30, 195), (80, 3, 15, 260)])
        let (vv, h, m, d) = v
        let duree = Double(h) + Double(m) / 60.0
        let enonce = "Le train\n\nUn train parcourt \(d) km en \(h) h \(m) min.\n\nQuelle est sa vitesse moyenne, en km/h ?"
        let reponse = "\(vv)"
        let indice = "Convertis les minutes en heures : \(m) min = \(decFR(Double(m) / 60.0)) h."
        let explication = "Durée : \(h) h \(m) min = \(decFR(duree)) h. Vitesse : \(d) ÷ \(decFR(duree)) = \(vv) km/h."
        return (enonce, reponse, indice, explication)
    }
    private static let defi4e2: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let w = g.entier(6, 15), d = g.entier(3, 9)
        let per = 4 * w + 2 * d
        let aire = w * (w + d)
        let enonce = "Le rectangle et son aire\n\nUn rectangle a un périmètre de \(per) cm. Sa longueur dépasse sa largeur de \(d) cm.\n\nQuelle est son aire, en cm² ?"
        let reponse = "\(aire)"
        let indice = "Périmètre = 2 × (largeur + longueur). Pose longueur = largeur + \(d) et résous."
        let explication = "Largeur : (\(per) − 2 × \(d)) ÷ 4 = \(w) cm ; longueur \(w + d) cm ; aire \(w) × \(w + d) = \(aire) cm²."
        return (enonce, reponse, indice, explication)
    }
    private static let defi4e3: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let tri = g.choix([(3, 4, 5), (6, 8, 10), (5, 12, 13), (9, 12, 15), (8, 15, 17), (7, 24, 25)])
        let (a0, b0, c0) = tri
        let somme = a0 * a0 + b0 * b0
        let enonce = "Pythagore direct\n\nUn triangle rectangle a deux côtés de l'angle droit qui mesurent \(a0) cm et \(b0) cm.\n\nQuelle est la longueur de l'hypoténuse, en cm ?"
        let reponse = "\(c0)"
        let indice = "Théorème de Pythagore : le carré de l'hypoténuse égale la somme des carrés des deux autres côtés."
        let explication = "\(a0)² + \(b0)² = \(a0 * a0) + \(b0 * b0) = \(somme), donc l'hypoténuse mesure \(c0) cm."
        return (enonce, reponse, indice, explication)
    }
    private static let defi4e4: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let v = g.choix([(1, 120, 32), (1, 180, 48), (1, 240, 64), (2, 150, 30), (2, 200, 40), (2, 250, 50)])
        let (variante, total, reste) = v
        let enonce = variante == 1
            ? "L'argent du mois\n\nJ'ai dépensé un tiers de mon argent, puis les trois cinquièmes de ce qu'il restait. Il me reste \(reste) €.\n\nCombien avais-je au départ, en euros ?"
            : "L'argent du mois\n\nJ'ai dépensé deux cinquièmes de mon argent, puis les deux tiers de ce qu'il restait. Il me reste \(reste) €.\n\nCombien avais-je au départ, en euros ?"
        let reponse = "\(total)"
        let indice = "Calcule la fraction du total qui reste à la fin, en multipliant les fractions restantes."
        let explication = variante == 1
            ? "Il reste 2/3 × 2/5 = 4/15 du total : \(reste) × 15 ÷ 4 = \(total) €."
            : "Il reste 3/5 × 1/3 = 1/5 du total : \(reste) × 5 = \(total) €."
        return (enonce, reponse, indice, explication)
    }
    private static let defi4e5: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let ouv = g.choix([(3, 12, 4), (4, 12, 6), (4, 16, 8), (6, 12, 9)])
        let (n1, j1, n2) = ouv
        let travail = n1 * j1
        let j2 = travail / n2
        let enonce = "Le chantier\n\n\(n1) ouvriers construisent un mur en \(j1) jours, en travaillant tous au même rythme.\n\nCombien de jours faudrait-il à \(n2) ouvriers, au même rythme ?"
        let reponse = "\(j2)"
        let indice = "Plus d'ouvriers, moins de jours : le produit (ouvriers × jours) reste constant."
        let explication = "\(n1) × \(j1) = \(travail) « ouvriers-jours » ; \(travail) ÷ \(n2) = \(j2) jours."
        return (enonce, reponse, indice, explication)
    }
    private static let defi4e6: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let k = g.entier(5, 8)
        let limite = 1 << (k + 1)
        let somme = limite - 1
        let dernier = 1 << k
        let enonce = "Les puissances de 2\n\nCalcule la somme 1 + 2 + 4 + 8 + … jusqu'à \(dernier) (chaque terme double le précédent).\n\nQue vaut cette somme ?"
        let reponse = "\(somme)"
        let indice = "Compare la somme avec le double du dernier terme : que manque-t-il ?"
        let explication = "En ajoutant 1 à la somme, on obtient \(limite) : la somme vaut donc \(limite) − 1 = \(somme)."
        return (enonce, reponse, indice, explication)
    }
    private static let defi4e7: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let tab = g.choix([(84, 60), (72, 48), (96, 60), (80, 64), (90, 75)])
        let (a0, b0) = tab
        var u = a0, v = b0
        while v != 0 { let r = u % v; u = v; v = r }
        let pgcd = u
        let enonce = "Les sachets de carrés\n\nUne tablette de chocolat a \(a0) carrés, une autre en a \(b0). On prépare des sachets identiques contenant le même nombre de carrés de chaque tablette, sans rien casser et en utilisant tous les carrés.\n\nQuel est le plus grand nombre de carrés par sachet ?"
        let reponse = "\(pgcd)"
        let indice = "Cherche le plus grand diviseur commun (algorithme d'Euclide : divise, garde le reste, recommence)."
        let explication = "PGCD(\(a0), \(b0)) = \(pgcd) : on fait des sachets de \(pgcd) carrés de chaque tablette."
        return (enonce, reponse, indice, explication)
    }
    private static let defi4e8: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let duo = g.choix([(43, 12), (38, 10), (47, 15), (41, 13)])
        let (p0, f0) = duo
        let t = p0 - 2 * f0
        let pere = p0 + t
        let fils = f0 + t
        let enonce = "Le père et le fils\n\nUn père a \(p0) ans et son fils \(f0) ans.\n\nDans combien d'années l'âge du père sera-t-il le double de celui du fils ?"
        let reponse = "\(t)"
        let indice = "Écris \(p0) + x = 2 × (\(f0) + x), puis résous."
        let explication = "\(p0) + \(t) = \(pere) et 2 × (\(fils)) = \(2 * fils) : le double est atteint dans \(t) ans."
        return (enonce, reponse, indice, explication)
    }
    private static let defi3e1: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let duo = g.choix([(250, 180), (200, 150), (180, 210), (220, 140)])
        let (c, t) = duo
        let s1 = 2 * c + t
        let s2 = c + 2 * t
        let ticket1 = decFR(Double(s1) / 100.0)
        let ticket2 = decFR(Double(s2) / 100.0)
        let sommeTickets = s1 + s2
        let enonce = "Au café\n\nDeux cafés et un thé coûtent \(ticket1) €. Un café et deux thés coûtent \(ticket2) €.\n\nCombien coûte un café, en centimes ?"
        let reponse = "\(c)"
        let indice = "Additionne les deux tickets : 3 cafés + 3 thés = un prix rond. Soustrais-les : un café − un thé."
        let explication = "En additionnant : 3 × (café + thé) = \(sommeTickets) centimes, donc café + thé = \(c + t). Alors café = \(s1) − \(c + t) = \(c) centimes."
        return (enonce, reponse, indice, explication)
    }
    private static let defi3e2: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let duo = g.choix([(12, 27), (14, 33), (16, 28)])
        let (ss, pp) = duo
        let carre = ss * ss
        let r = carre - 2 * pp
        let enonce = "Identités remarquables\n\nDeux nombres x et y vérifient : x + y = \(ss) et x × y = \(pp).\n\nQue vaut x² + y² ?"
        let reponse = "\(r)"
        let indice = "Développe (x + y)² = x² + 2xy + y²."
        let explication = "(x + y)² = \(carre) = x² + y² + 2 × \(pp), donc x² + y² = \(carre) − \(2 * pp) = \(r)."
        return (enonce, reponse, indice, explication)
    }
    private static let defi3e3: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let tri = g.choix([(5, 12, 13, true), (6, 7, 11, false), (9, 40, 41, true), (8, 10, 12, false), (7, 24, 25, true)])
        let (a0, b0, c0, rect) = tri
        let somme = a0 * a0 + b0 * b0
        let explication = rect
            ? "\(a0)² + \(b0)² = \(a0 * a0) + \(b0 * b0) = \(somme) = \(c0)² : d'après la réciproque de Pythagore, le triangle est rectangle."
            : "\(a0)² + \(b0)² = \(a0 * a0) + \(b0 * b0) = \(somme) ≠ \(c0 * c0) : le triangle n'est pas rectangle."
        let enonce = "Rectangle ou pas ?\n\nUn triangle a des côtés de \(a0) cm, \(b0) cm et \(c0) cm.\n\nEst-il rectangle ? Réponds par oui ou par non."
        let reponse = rect ? "oui" : "non"
        let indice = "Vérifie si le carré du plus grand côté égale la somme des carrés des deux autres."
        return (enonce, reponse, indice, explication)
    }
    private static let defi3e4: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let duo = g.choix([(6, 4, 10), (9, 6, 8), (8, 5, 12), (10, 4, 7)])
        let (h, o1, o2) = duo
        let rapport = Double(h) / Double(o1)
        let hh = rapport * Double(o2)
        let enonce = "L'ombre du mât\n\nUn mât vertical de \(h) m projette une ombre de \(o1) m. Au même moment, un arbre projette une ombre de \(o2) m.\n\nQuelle est la hauteur de l'arbre, en mètres ?"
        let reponse = decFR(hh)
        let indice = "Les triangles sont semblables : hauteur ÷ ombre est le même rapport pour les deux."
        let explication = "Rapport : \(h) ÷ \(o1) = \(decFR(rapport)) ; hauteur arbre = \(decFR(rapport)) × \(o2) = \(decFR(hh)) m."
        return (enonce, reponse, indice, explication)
    }
    private static let defi3e5: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let s6 = g.choix([5, 6, 7, 8, 9])
        var compt = 0
        var morceaux: [String] = []
        for d1 in 1...6 {
            let d2 = s6 - d1
            if d2 >= 1 && d2 <= 6 { compt += 1; morceaux.append("\(d1)+\(d2)") }
        }
        let enonce = "Les deux dés\n\nOn lance deux dés à 6 faces et on note la somme des deux résultats.\n\nCombien de tirages différents donnent une somme de \(s6) ?"
        let reponse = "\(compt)"
        let indice = "Pour chaque résultat du premier dé, cherche le résultat du second qui donne la somme \(s6)."
        let explication = "Tirages : \(morceaux.joined(separator: ", ")) — soit \(compt) tirages."
        return (enonce, reponse, indice, explication)
    }
    private static let defi3e6: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let duo = g.choix([(4, 120), (6, 180), (8, 240), (4, 180)])
        let (gg, ll) = duo
        let prod = gg * ll
        let enonce = "PGCD et PPCM\n\nDeux nombres ont un PGCD égal à \(gg) et un PPCM égal à \(ll).\n\nQue vaut leur produit a × b ?"
        let reponse = "\(prod)"
        let indice = "Rappel de cours : PGCD(a, b) × PPCM(a, b) = a × b."
        let explication = "a × b = \(gg) × \(ll) = \(prod)."
        return (enonce, reponse, indice, explication)
    }
    private static let defi3e7: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let quad = g.choix([(3, 7, 2, 5), (5, 4, 3, 6), (4, 9, 2, 1), (6, 5, 4, 7)])
        let (a0, b0, c0, d0) = quad
        let droite = b0 + d0
        let gauche = a0 - c0
        let x = droite / gauche
        let enonce = "L'équation piégée\n\nPour quel nombre x a-t-on exactement : \(a0)x − \(b0) = \(c0)x + \(d0) ?"
        let reponse = "\(x)"
        let indice = "Regroupe les x d'un côté et les nombres de l'autre."
        let explication = "\(a0)x − \(c0)x = \(b0) + \(d0) → \(gauche)x = \(droite) → x = \(droite) ÷ \(gauche) = \(x)."
        return (enonce, reponse, indice, explication)
    }
    private static let defi3e8: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let duo = g.choix([(12, 16), (14, 10), (16, 8), (10, 14)])
        let (m1, m2) = duo
        let total = 5 * m1 + 3 * m2
        let moy = Double(total) / 8.0
        let enonce = "Les notes du trimestre\n\nAu trimestre, Léa a eu 5 notes de \(m1)/20 et 3 notes de \(m2)/20.\n\nQuelle est sa moyenne générale (sur 20) ?"
        let reponse = decFR(moy)
        let indice = "Additionne toutes les notes puis divise par le nombre total de notes."
        let explication = "(5 × \(m1) + 3 × \(m2)) ÷ 8 = \(total) ÷ 8 = \(decFR(moy))."
        return (enonce, reponse, indice, explication)
    }
    private static let defi2nd1: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let a0 = g.choix([10, 20, 25, 50])
        let baisse = Double(a0 * a0) / 100.0
        let coef = 1 - Double(a0 * a0) / 10000.0
        let enonce = "Hausse puis baisse\n\nUn prix augmente de \(a0) %, puis baisse aussitôt de \(a0) %.\n\nAu total, de combien de pourcentages a-t-il baissé ? (réponds avec le nombre : pour 5 % réponds 5)"
        let reponse = decFR(baisse)
        let indice = "Prends un prix de 100 € et applique les deux changements l'un après l'autre."
        let explication = "Depuis 100 € : × \(decFR(1 + Double(a0) / 100)) puis × \(decFR(1 - Double(a0) / 100)) = \(decFR(coef)) ; baisse de \(decFR(baisse)) %."
        return (enonce, reponse, indice, explication)
    }
    private static let defi2nd2: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let s0 = g.choix([4, 6, 8, 10])
        let k = s0 * s0 / 4
        let enonce = "La racine double\n\nL'équation x² − \(s0)x + k = 0 (avec k inconnu) a une unique solution.\n\nQue vaut k ?"
        let reponse = "\(k)"
        let indice = "Une unique solution signifie que le discriminant est nul : \(s0)² − 4k = 0."
        let explication = "Δ = \(s0 * s0) − 4k = 0 → k = \(s0 * s0) ÷ 4 = \(k)."
        return (enonce, reponse, indice, explication)
    }
    private static let defi2nd3: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let duo = g.choix([(11, 5), (13, 7), (17, 9), (15, 3)])
        let (ss, dd) = duo
        let x = (ss + dd) / 2
        let y = (ss - dd) / 2
        let prod = x * y
        let enonce = "Somme et différence\n\nOn sait que x + y = \(ss) et x − y = \(dd).\n\nQue vaut x × y ?"
        let reponse = "\(prod)"
        let indice = "Trouve d'abord x et y : additionne puis soustrais les deux égalités."
        let explication = "x = (\(ss) + \(dd)) ÷ 2 = \(x) et y = (\(ss) − \(dd)) ÷ 2 = \(y) ; produit = \(x) × \(y) = \(prod)."
        return (enonce, reponse, indice, explication)
    }
    private static let defi2nd4: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let r0 = g.choix([3, 4, 5, 6])
        let diag = 2 * r0
        let aire = diag * diag / 2
        let enonce = "Le carré inscrit\n\nUn carré est inscrit dans un cercle de rayon \(r0) cm (ses sommets sont sur le cercle).\n\nQuelle est l'aire du carré, en cm² ?"
        let reponse = "\(aire)"
        let indice = "La diagonale du carré est un diamètre du cercle ; aire d'un carré = diagonale² ÷ 2."
        let explication = "Diagonale = \(diag) cm ; aire = \(diag)² ÷ 2 = \(diag * diag) ÷ 2 = \(aire) cm²."
        return (enonce, reponse, indice, explication)
    }
    private static let defi2nd5: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let trio = g.choix([(15, 17, 16), (10, 12, 11), (14, 18, 16), (12, 20, 14)])
        let (m1, m2, m3) = trio
        let somme = m1 + m2 + m3
        let enonce = "Les moyennes croisées\n\nLa moyenne de x et y vaut \(m1), celle de y et z vaut \(m2), celle de x et z vaut \(m3).\n\nQue vaut x + y + z ?"
        let reponse = "\(somme)"
        let indice = "Additionne les trois égalités : chaque variable y est comptée deux fois."
        let explication = "2(x + y + z) = 2 × (\(m1) + \(m2) + \(m3)) = \(2 * somme), donc x + y + z = \(somme)."
        return (enonce, reponse, indice, explication)
    }
    private static let defi2nd6: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let t0 = g.choix([10, 5, 20, 8])
        let coef = 1 + Double(t0) / 100
        let apres1 = 1000 * coef
        let v = apres1 * coef
        let enonce = "Les intérêts composés\n\nOn place 1 000 € à \(t0) % par an, intérêts composés (les intérêts rapportent à leur tour).\n\nQuelle est la valeur du placement après 2 ans, en euros ?"
        let reponse = decFR(v)
        let indice = "Applique le coefficient \(decFR(coef)) deux fois de suite."
        let explication = "1 000 × \(decFR(coef)) = \(decFR(apres1)) ; puis × \(decFR(coef)) = \(decFR(v)) €."
        return (enonce, reponse, indice, explication)
    }
    private static let defi2nd7: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let quad = g.choix([(18, 15, 7, 4), (20, 14, 6, 3), (16, 17, 8, 5), (22, 13, 9, 2)])
        let (a0, e0, d0, n0) = quad
        let langue = a0 + e0 - d0
        let total = langue + n0
        let enonce = "La classe de langues\n\nDans une classe, \(a0) élèves apprennent l'allemand, \(e0) l'espagnol, \(d0) apprennent les deux et \(n0) n'en apprennent aucun.\n\nCombien d'élèves compte la classe ?"
        let reponse = "\(total)"
        let indice = "Ceux qui apprennent les deux sont comptés deux fois si on additionne tout."
        let explication = "Allemand ou espagnol : \(a0) + \(e0) − \(d0) = \(langue) ; plus les \(n0) sans langue : \(total) élèves."
        return (enonce, reponse, indice, explication)
    }
    private static let defi2nd8: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let quad = g.choix([(1, 2, 7, 10, 10), (0, 0, 9, 12, 15), (-5, 12, 4, 24, 15), (0, 0, 8, -6, 10)])
        let (x1, y1, x2, y2, d0) = quad
        let enonce = "La distance\n\nA( \(x1) ; \(y1) ) et B( \(x2) ; \(y2) ) dans un repère orthonormé.\n\nQuelle est la distance AB ?"
        let reponse = "\(d0)"
        let indice = "Théorème de Pythagore sur les différences de coordonnées."
        let explication = "AB² = (\(x2) − (\(x1)))² + (\(y2) − (\(y1)))² = \(d0 * d0), donc AB = \(d0)."
        return (enonce, reponse, indice, explication)
    }
    private static let defi1ere1: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let trio = g.choix([(100.0, 1.05, 20.0), (200.0, 1.1, 10.0), (150.0, 1.1, 15.0), (120.0, 1.05, 30.0)])
        let (u0, r0, a0) = trio
        let u1 = r0 * u0 + a0
        let u2 = r0 * u1 + a0
        let enonce = "La suite récurrente\n\nUne suite est définie par u₀ = \(decFR(u0)) et, pour tout n : uₙ₊₁ = \(decFR(r0)) × uₙ + \(decFR(a0)).\n\nQue vaut u₂ ?"
        let reponse = decFR(u2)
        let indice = "Calcule d'abord u₁, puis refais exactement la même opération."
        let explication = "u₁ = \(decFR(r0)) × \(decFR(u0)) + \(decFR(a0)) = \(decFR(u1)) ; u₂ = \(decFR(r0)) × \(decFR(u1)) + \(decFR(a0)) = \(decFR(u2))."
        return (enonce, reponse, indice, explication)
    }
    private static let defi1ere2: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let duo = g.choix([(6, 9), (9, 18), (12, 27)])
        let (b0, c0) = duo
        let somme = 2 * b0 / 3
        let enonce = "Les extrema\n\nUn polynôme f(x) = x³ − \(b0)x² + \(c0)x admet deux extrema locaux.\n\nQue vaut la somme des abscisses de ces deux extrema ?"
        let reponse = decFR(Double(somme))
        let indice = "Les extrema annulent f′(x) = 3x² − \(2 * b0)x + \(c0). Dans un trinôme ax² + bx + c, la somme des racines vaut −b/a."
        let explication = "f′(x) = 3x² − \(2 * b0)x + \(c0) : somme des racines = \(2 * b0) ÷ 3 = \(somme)."
        return (enonce, reponse, indice, explication)
    }
    private static let defi1ere3: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let trio = g.choix([(0.5, 0.4, 0.5), (0.6, 0.5, 0.6), (0.4, 0.5, 0.4)])
        let (pa, pba, pb) = trio
        let inter = pa * pba
        let pab = inter / pb
        let enonce = "Probabilités conditionnelles\n\nOn sait que P(A) = \(decFR(pa)), P(B sachant A) = \(decFR(pba)) et P(B) = \(decFR(pb)).\n\nQue vaut P(A sachant B) ?"
        let reponse = decFR(pab)
        let indice = "P(A ∩ B) = P(A) × P(B sachant A), puis P(A sachant B) = P(A ∩ B) ÷ P(B)."
        let explication = "P(A ∩ B) = \(decFR(pa)) × \(decFR(pba)) = \(decFR(inter)) ; P(A sachant B) = \(decFR(inter)) ÷ \(decFR(pb)) = \(decFR(pab))."
        return (enonce, reponse, indice, explication)
    }
    private static let defi1ere4: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let duo = g.choix([(4, 9), (6, 7), (8, 15), (10, 21)])
        let (ss, pp) = duo
        let p1 = 1 - ss + pp
        let pm1 = 1 + ss + pp
        let enonce = "Le trinôme mystère\n\nP(x) = x² − sx + p où s et p sont inconnus. On sait que P(1) = \(p1) et P(−1) = \(pm1).\n\nQue vaut p ?"
        let reponse = "\(pp)"
        let indice = "P(1) = 1 − s + p et P(−1) = 1 + s + p : additionne puis soustrais ces deux égalités."
        let explication = "En additionnant : 2 + 2p = \(2 + 2 * pp) → p = \(pp). (Et s = \(ss), cohérent avec P(1) = \(p1).)"
        return (enonce, reponse, indice, explication)
    }
    private static let defi1ere5: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let tri = g.choix([(1, 2, 4, 6, 7, 10, true), (0, 0, 3, 1, 6, 3, false), (2, 3, 5, 7, 8, 11, true), (1, 1, 4, 5, 9, 11, false)])
        let (xa, ya, xb, yb, xc, yc, ok) = tri
        let det = (xb - xa) * (yc - yb) - (yb - ya) * (xc - xb)
        let explication = ok
            ? "vect(AB) = (\(xb - xa) ; \(yb - ya)) et vect(BC) = (\(xc - xb) ; \(yc - yb)) sont colinéaires (déterminant nul) : les points sont alignés."
            : "vect(AB) = (\(xb - xa) ; \(yb - ya)) et vect(BC) = (\(xc - xb) ; \(yc - yb)) : déterminant \(det) ≠ 0, donc ils ne sont pas alignés."
        let enonce = "Alignés ou pas ?\n\nLes points A( \(xa) ; \(ya) ), B( \(xb) ; \(yb) ) et C( \(xc) ; \(yc) ) sont-ils alignés ? Réponds par oui ou par non."
        let reponse = ok ? "oui" : "non"
        let indice = "Compare les vecteurs AB et BC : leur déterminant (x₁ × y₂ − y₁ × x₂) dit s'ils sont colinéaires."
        return (enonce, reponse, indice, explication)
    }
    private static let defi1ere6: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let p0 = g.choix([24, 36, 44, 60])
        let cote = p0 / 4
        let aire = cote * cote
        let enonce = "L'aire maximale\n\nParmi tous les rectangles de périmètre \(p0) cm, on cherche celui d'aire maximale.\n\nQuelle est cette aire maximale, en cm² ?"
        let reponse = "\(aire)"
        let indice = "Pour un périmètre fixé, l'aire est maximale quand le rectangle est un carré."
        let explication = "Carré de côté \(p0) ÷ 4 = \(cote) cm : aire = \(cote)² = \(aire) cm²."
        return (enonce, reponse, indice, explication)
    }
    private static let defi1ere7: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let duo = g.choix([(7, 43), (5, 32), (12, 48), (3, 39)])
        let (u1, u10) = duo
        let raison = (u10 - u1) / 9
        let u20 = u1 + 19 * raison
        let enonce = "La suite arithmétique\n\nUne suite arithmétique commence à u₁ = \(u1) et atteint u₁₀ = \(u10).\n\nQue vaut u₂₀ ?"
        let reponse = "\(u20)"
        let indice = "La raison vaut (u₁₀ − u₁) ÷ 9 ; puis u₂₀ = u₁ + 19 × raison."
        let explication = "Raison : (\(u10) − \(u1)) ÷ 9 = \(raison) ; u₂₀ = \(u1) + 19 × \(raison) = \(u20)."
        return (enonce, reponse, indice, explication)
    }
    private static let defi1ere8: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let duo = g.choix([(5, 3), (4, 2), (3, 1), (6, 3)])
        let (n0, k0) = duo
        var comb = 1
        for i in 1...k0 { comb = comb * (n0 - k0 + i) / i }
        let totale = 1 << n0
        let proba = Double(comb) / Double(totale)
        let enonce = "Lancer de pièce\n\nOn lance \(n0) fois une pièce équilibrée.\n\nQuelle est la probabilité d'obtenir exactement \(k0) fois pile ? (réponds avec un nombre décimal)"
        let reponse = decFR(proba)
        let indice = "Il y a \(totale) résultats possibles ; compte les combinaisons C(\(n0), \(k0))."
        let explication = "C(\(n0), \(k0)) = \(comb) ; \(comb) ÷ \(totale) = \(decFR(proba))."
        return (enonce, reponse, indice, explication)
    }
    private static let defiTerm1: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let trio = g.choix([(2.0, 2.0, 3.0), (4.0, 2.0, 3.0), (5.0, 3.0, 1.0), (1.0, 3.0, 2.0)])
        let (u0, r0, a0) = trio
        let u1 = r0 * u0 + a0
        let u2 = r0 * u1 + a0
        let u3 = r0 * u2 + a0
        let enonce = "Suite récurrente, jusqu'à u₃\n\nSuite définie par u₀ = \(decFR(u0)) et uₙ₊₁ = \(decFR(r0)) uₙ + \(decFR(a0)).\n\nQue vaut u₃ ?"
        let reponse = decFR(u3)
        let indice = "Applique trois fois la même formule, pas à pas."
        let explication = "u₁ = \(decFR(u1)) ; u₂ = \(decFR(u2)) ; u₃ = \(decFR(u3))."
        return (enonce, reponse, indice, explication)
    }
    private static let defiTerm2: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let duo = g.choix([(2, 1), (3, 3), (2, 3), (3, 1)])
        let (a0, b0) = duo
        let f0 = a0 + b0
        let enonce = "Dérivée d'un produit\n\nf(x) = (\(a0)x + \(b0)) e^x.\n\nQue vaut f′(0) ?"
        let reponse = "\(f0)"
        let indice = "Dérive un produit : (uv)′ = u′v + uv′ avec u = \(a0)x + \(b0) et v = e^x."
        let explication = "f′(x) = (\(a0) + \(a0)x + \(b0)) e^x ; f′(0) = \(f0) × 1 = \(f0)."
        return (enonce, reponse, indice, explication)
    }
    private static let defiTerm3: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let trio = g.choix([(3, 2, 2), (3, 4, 2), (6, 2, 2), (3, 4, 3), (3, 2, 3)])
        let (a0, b0, n0) = trio
        let cube = n0 * n0 * n0
        let carre = n0 * n0
        let integrale = a0 * cube / 3 + b0 * carre / 2
        let ca = decFR(Double(a0) / 3)
        let cb = decFR(Double(b0) / 2)
        let enonce = "Le calcul d'aire\n\nCalcule l'intégrale de 0 à \(n0) de la fonction f(x) = \(a0)x² + \(b0)x.\n\nQue vaut cette intégrale ?"
        let reponse = "\(integrale)"
        let indice = "Une primitive de \(a0)x² + \(b0)x est \(ca)x³ + \(cb)x²."
        let explication = "F(\(n0)) − F(0) = \(ca) × \(cube) + \(cb) × \(carre) = \(integrale)."
        return (enonce, reponse, indice, explication)
    }
    private static let defiTerm4: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let trio = g.choix([(0.3, 0.9, 0.5), (0.2, 0.8, 0.4), (0.4, 0.75, 0.6), (0.5, 0.7, 0.5)])
        let (pa, pba, pb) = trio
        let inter = pa * pba
        let pab = inter / pb
        let enonce = "Formule de Bayes\n\nP(A) = \(decFR(pa)), P(B sachant A) = \(decFR(pba)), P(B) = \(decFR(pb)).\n\nQue vaut P(A sachant B) ?"
        let reponse = decFR(pab)
        let indice = "P(A ∩ B) = P(A) × P(B sachant A), puis divise par P(B)."
        let explication = "P(A ∩ B) = \(decFR(pa)) × \(decFR(pba)) = \(decFR(inter)) ; P(A sachant B) = \(decFR(inter)) ÷ \(decFR(pb)) = \(decFR(pab))."
        return (enonce, reponse, indice, explication)
    }
    private static let defiTerm5: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let duo = g.choix([(2, 6), (3, 7), (5, 5), (2, 8)])
        let (b0, k0) = duo
        var terme = 1, somme = 0
        for _ in 1...k0 { terme *= b0; somme += terme }
        let prochain = b0 * terme
        let enonce = "Somme géométrique\n\nS = \(b0) + \(b0)² + … + \(b0)^\(k0) (tous les termes jusqu'à la puissance \(k0)).\n\nQue vaut S ?"
        let reponse = "\(somme)"
        let indice = "Multiplie S par \(b0) et compare avec S : la différence révèle la formule."
        let explication = "S = (\(prochain) − \(b0)) ÷ \(b0 - 1) = \(somme)."
        return (enonce, reponse, indice, explication)
    }
    private static let defiTerm6: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let duo = g.choix([(3, 5), (6, 2), (6, 5), (3, 2)])
        let (r0, h0) = duo
        let volume = 3.14 * Double(r0 * r0 * h0) / 3.0
        let enonce = "Le volume du cône\n\nUn cône a un rayon de \(r0) cm et une hauteur de \(h0) cm (on prend π ≈ 3,14).\n\nQuel est son volume, en cm³ ?"
        let reponse = decFR(volume)
        let indice = "V = π × r² × h ÷ 3."
        let explication = "V = 3,14 × \(r0 * r0) × \(h0) ÷ 3 = \(decFR(volume)) cm³."
        return (enonce, reponse, indice, explication)
    }
    private static let defiTerm7: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let duo = g.choix([(7, 4), (3, 2), (12, 5), (5, 6)])
        let (u1, r0) = duo
        let u20 = u1 + 19 * r0
        let somme = 10 * (u1 + u20)
        let enonce = "Somme des 20 premiers termes\n\nSuite arithmétique de premier terme u₁ = \(u1) et de raison \(r0).\n\nQue vaut la somme des 20 premiers termes (de u₁ à u₂₀) ?"
        let reponse = "\(somme)"
        let indice = "S = nombre de termes × (premier + dernier) ÷ 2 ; calcule d'abord u₂₀ = u₁ + 19 × raison."
        let explication = "u₂₀ = \(u1) + 19 × \(r0) = \(u20) ; S = 20 × (\(u1) + \(u20)) ÷ 2 = \(somme)."
        return (enonce, reponse, indice, explication)
    }
    private static let defiTerm8: DefiProbleme = DefiProbleme { (g: inout Generateur) -> (enonce: String, reponse: String, indice: String, explication: String) in
        let duo = g.choix([(5, 3), (6, 3), (5, 4), (6, 2)])
        let (n0, k0) = duo
        var comb = 1
        for i in 1...k0 { comb = comb * (n0 - k0 + i) / i }
        let totale = 1 << n0
        let proba = Double(comb) / Double(totale)
        let enonce = "Schéma de Bernoulli\n\nOn répète \(n0) fois une expérience de Bernoulli de probabilité de succès p = 0,5.\n\nQuelle est la probabilité d'obtenir exactement \(k0) succès ? (décimal)"
        let reponse = decFR(proba)
        let indice = "X suit la loi binomiale B(\(n0) ; 0,5) : P(X = \(k0)) = C(\(n0), \(k0)) × 0,5^\(n0)."
        let explication = "C(\(n0), \(k0)) = \(comb) ; \(comb) ÷ \(totale) = \(decFR(proba))."
        return (enonce, reponse, indice, explication)
    }
    private static let niveau6e: [DefiProbleme] = [defi6e1, defi6e2, defi6e3, defi6e4, defi6e5, defi6e6, defi6e7, defi6e8]
    private static let niveau5e: [DefiProbleme] = [defi5e1, defi5e2, defi5e3, defi5e4, defi5e5, defi5e6, defi5e7, defi5e8]
    private static let niveau4e: [DefiProbleme] = [defi4e1, defi4e2, defi4e3, defi4e4, defi4e5, defi4e6, defi4e7, defi4e8]
    private static let niveau3e: [DefiProbleme] = [defi3e1, defi3e2, defi3e3, defi3e4, defi3e5, defi3e6, defi3e7, defi3e8]
    private static let niveau2nd: [DefiProbleme] = [defi2nd1, defi2nd2, defi2nd3, defi2nd4, defi2nd5, defi2nd6, defi2nd7, defi2nd8]
    private static let niveau1ere: [DefiProbleme] = [defi1ere1, defi1ere2, defi1ere3, defi1ere4, defi1ere5, defi1ere6, defi1ere7, defi1ere8]
    private static let niveauTerminale: [DefiProbleme] = [defiTerm1, defiTerm2, defiTerm3, defiTerm4, defiTerm5, defiTerm6, defiTerm7, defiTerm8]
}

// 🎯 L'écran du défi : énoncé, champ réponse, indice au bout de deux essais, solution, confettis.
struct DefiView: View {
    @EnvironmentObject private var appearance: AppearanceController
    @EnvironmentObject private var progress: LocalProgress
    let niveau: Level
    @State private var enonce = ""
    @State private var reponseAttendue = ""
    @State private var indice = ""
    @State private var explication = ""
    @State private var saisie = ""
    @State private var essais = 0
    @State private var resolu = false
    @State private var dejaFait = false
    @State private var revele = false
    @State private var celebration = false
    private var cleJour: String { LocalProgress.cleJour(Date()) + "|" + niveau.id }
    private var reponseNumerique: Bool { Double(normaliser(reponseAttendue)) != nil }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SheetHero(title: "Défi du jour", subtitle: "Un problème original, hors du site — le même pour tout le monde.", icon: "target")
                VStack(alignment: .leading, spacing: 10) {
                    Label("PROBLÈME · \(niveau.name)", systemImage: "questionmark.diamond.fill").font(.caption.bold()).tracking(1).foregroundStyle(SitePalette.orange)
                    Text(enonce).font(.body).fixedSize(horizontal: false, vertical: true)
                }.padding(17).frame(maxWidth: .infinity, alignment: .leading).modifier(SiteCard())
                if !resolu {
                    VStack(alignment: .leading, spacing: 10) {
                        TextField("Ta réponse…", text: $saisie)
                            .textFieldStyle(.roundedBorder)
                            .keyboardType(reponseNumerique ? .numbersAndPunctuation : .default)
                            .accessibilityIdentifier("defi.saisie")
                        Button { verifier() } label: {
                            Label("Vérifier ma réponse", systemImage: "checkmark.circle.fill")
                                .font(.subheadline.bold()).frame(maxWidth: .infinity).padding(12)
                                .background(SitePalette.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }.buttonStyle(.plain).accessibilityIdentifier("defi.verifier")
                        Text(reponseNumerique ? "Réponds avec le nombre demandé (la virgule est acceptée)." : "Réponds par oui ou par non.")
                            .font(.caption).foregroundStyle(.secondary)
                        if essais >= 2 {
                            Label(indice, systemImage: "lightbulb.fill").font(.footnote).padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(SitePalette.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        if essais >= 3 {
                            Button { revele = true } label: {
                                Label("Voir la solution (le défi ne sera pas compté)", systemImage: "eye")
                                    .font(.footnote.bold()).frame(maxWidth: .infinity).padding(11)
                                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }.buttonStyle(.plain)
                        }
                    }.padding(17).frame(maxWidth: .infinity, alignment: .leading).modifier(SiteCard())
                }
                if resolu {
                    VStack(alignment: .leading, spacing: 10) {
                        Label(dejaFait ? "Défi déjà réussi aujourd'hui !" : "Bravo, défi réussi !", systemImage: "checkmark.seal.fill").font(.title3.bold()).foregroundStyle(SitePalette.orange)
                        VStack(alignment: .leading, spacing: 6) {
                            Text("La solution").font(.subheadline.bold())
                            Text(explication).font(.footnote).fixedSize(horizontal: false, vertical: true)
                        }
                        Text("À demain pour un nouveau problème !").font(.caption).foregroundStyle(.secondary)
                        ShareLink(item: "J'ai résolu le défi du jour de \(niveau.name) ! 🎯🔥 — Quart d'Heure Maths", subject: Text("Défi du jour")) {
                            Label("Partager mon défi réussi", systemImage: "square.and.arrow.up").font(.subheadline.bold())
                        }.buttonStyle(.plain).foregroundStyle(SitePalette.orange)
                    }.padding(17).frame(maxWidth: .infinity, alignment: .leading).modifier(SiteCard())
                }
                if revele {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("La solution", systemImage: "eye.fill").font(.title3.bold()).foregroundStyle(.primary)
                        Text(explication).font(.footnote).fixedSize(horizontal: false, vertical: true)
                        Text("Le défi n'est pas compté comme réussi — reviens demain pour un nouveau problème !").font(.caption).foregroundStyle(.secondary)
                    }.padding(17).frame(maxWidth: .infinity, alignment: .leading).modifier(SiteCard())
                }
            }.frame(maxWidth: 700).padding(16).padding(.bottom, 22)
        }.scrollIndicators(.hidden).background(SiteBackground())
        .overlay(alignment: .top) { if celebration { ConfettisView().allowsHitTesting(false) } }
        .onAppear { charger() }
    }
    private func charger() {
        dejaFait = progress.defis.contains(cleJour)
        if dejaFait { resolu = true }
        var graine: UInt64 = 0
        for octet in cleJour.utf8 { graine = graine &* 6364136223846793005 &+ UInt64(octet) }
        let cleHier = LocalProgress.cleJour(Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date()) + "|" + niveau.id
        var graineHier: UInt64 = 0
        for octet in cleHier.utf8 { graineHier = graineHier &* 6364136223846793005 &+ UInt64(octet) }
        guard let probleme = BanqueDefis.probleme(niveau: niveau.id, graine: graine, graineHier: graineHier) else { return }
        enonce = probleme.enonce
        reponseAttendue = probleme.reponse
        indice = probleme.indice
        explication = probleme.explication
    }
    private func verifier() {
        let donnee = normaliser(saisie)
        guard !donnee.isEmpty, !resolu else { return }
        essais += 1
        let attendue = normaliser(reponseAttendue)
        let ok: Bool
        if let a = Double(donnee), let b = Double(attendue) {
            ok = abs(a - b) <= max(0.0000005, abs(b) * 0.000001)
        } else {
            ok = donnee == attendue
        }
        if ok {
            resolu = true
            progress.marquerDefi(cleJour)
            if appearance.haptics { UINotificationFeedbackGenerator().notificationOccurred(.success) }
            celebration = true
            Task { try? await Task.sleep(nanoseconds: 2_600_000_000); celebration = false }
        } else if appearance.haptics {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }
    private func normaliser(_ texte: String) -> String {
        texte.lowercased()
            .folding(options: .diacriticInsensitive, locale: Locale(identifier: "fr_FR"))
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: ",", with: ".")
    }
}

struct SiteHomeView: View {
    @ObservedObject var catalog: Catalog
    @EnvironmentObject private var appearance: AppearanceController
    @EnvironmentObject private var progress: LocalProgress
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    private var isDark: Bool { scheme == .dark }
    // Salutation selon l'heure, comme un bonjour à l'arrivée.
    private var salutation: String {
        let heure = Calendar.current.component(.hour, from: Date())
        switch heure {
        case 5..<12: return "Bonjour ☀️"
        case 12..<18: return "Bon après-midi 🌤"
        case 18..<23: return "Bonsoir 🌙"
        default: return "Il est tard 🦉"
        }
    }
    private var resumeChapter: Chapter? {
        guard let id = progress.lastChapterID else { return nil }
        return catalog.chapters.first { $0.id == id }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: appearance.compactCards ? 18 : 26) {
                hero
                selecteurNiveau
                if let annonce = catalog.annonce, progress.annonceVueID != annonce.id { bandeauAnnonce(annonce) }
                if let chapter = resumeChapter { resumeCard(chapter) }
                levelGroup("Collège", subtitle: "Construis des bases solides", levels: Array(Level.all.prefix(4)), tint: SitePalette.violet)
                levelGroup("Lycée", subtitle: "Continue à progresser", levels: Array(Level.all.dropFirst(4)), tint: SitePalette.orange)
                Label("Les vidéos nécessitent une connexion Internet ; tes progrès restent sur cet appareil.", systemImage: "info.circle")
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 4)
            }.frame(maxWidth: 950).padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 32)
        }.scrollIndicators(.hidden).background(SiteBackground())
        .onChange(of: scenePhase) { phase in
            // À chaque retour dans l'application : le contenu suit le site en continu.
            if phase == .active { Task { await catalog.reloadRemote() } }
        }
    }
    // Ton niveau : chips mémorisées, mises en avant dès l'accueil (onboarding léger).
    private var selecteurNiveau: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("TON NIVEAU").font(.caption.bold()).tracking(1).foregroundStyle(.secondary).padding(.horizontal, 4)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Level.all) { niveau in
                        Button {
                            progress.definirNiveauPrefere(niveau.id)
                            if appearance.haptics { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                        } label: {
                            Text(niveau.id).font(.subheadline.bold())
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .background(progress.niveauPrefere == niveau.id ? SitePalette.indigo.opacity(0.9) : Color.primary.opacity(0.06), in: Capsule())
                                .foregroundStyle(progress.niveauPrefere == niveau.id ? Color.white : Color.primary)
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, 4)
            }
        }
    }
    // Bandeau « Quoi de neuf ? », comme l'accueil du site : le texte vient du site,
    // la croix le fait disparaître jusqu'à la prochaine annonce.
    private func bandeauAnnonce(_ annonce: SiteAnnonce) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "megaphone.fill").font(.headline).foregroundStyle(.white)
                    .frame(width: 42, height: 42).background(Color.white.opacity(0.2), in: RoundedRectangle(cornerRadius: 13))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("QUOI DE NEUF ?").font(.caption.bold()).tracking(1).foregroundStyle(Color(red: 0.55, green: 0.28, blue: 0.02))
                        if let date = annonce.date {
                            Text(Date(timeIntervalSince1970: TimeInterval(date)).formatted(.dateTime.day().month(.wide))).font(.caption2).foregroundStyle(Color(red: 0.55, green: 0.28, blue: 0.02).opacity(0.7))
                        }
                    }
                    Text(annonce.texte).font(.subheadline).foregroundStyle(.primary).lineSpacing(4)
                }
                Spacer(minLength: 0)
                Button { progress.marquerAnnonceVue(annonce.id) } label: {
                    Image(systemName: "xmark").font(.caption.bold()).foregroundStyle(Color(red: 0.55, green: 0.28, blue: 0.02))
                        .frame(width: 30, height: 30).background(Color.white.opacity(0.35), in: Circle())
                }.accessibilityLabel("Masquer cette annonce")
            }
            if let lien = annonce.lien, !lien.isEmpty {
                Button { ouvrirLien(lien) } label: {
                    Label(annonce.lienTexte?.isEmpty == false ? annonce.lienTexte! : "En savoir plus", systemImage: "arrow.up.right")
                        .font(.subheadline.bold()).foregroundStyle(Color(red: 0.55, green: 0.28, blue: 0.02))
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(18)
            .background(LinearGradient(colors: [Color(red: 1, green: 0.96, blue: 0.88), Color(red: 1, green: 0.92, blue: 0.80)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Color(red: 0xB4/255, green: 0x53/255, blue: 0x09/255).opacity(0.25), lineWidth: 1))
            .shadow(color: Color(red: 0xB4/255, green: 0x53/255, blue: 0x09/255).opacity(0.15), radius: 12, y: 5)
            .accessibilityIdentifier("home.annonce")
    }
    private var hero: some View {
        ZStack {
            LinearGradient(colors: isDark ? [Color(red: 50/255, green: 36/255, blue: 77/255), Color(red: 38/255, green: 67/255, blue: 80/255)] : [Color(red: 237/255, green: 230/255, blue: 251/255), Color(red: 246/255, green: 234/255, blue: 247/255), Color(red: 227/255, green: 243/255, blue: 250/255)], startPoint: .topLeading, endPoint: .bottomTrailing)
            if appearance.decorations {
                GeometryReader { proxy in
                    Text("a² + b²").position(x: proxy.size.width * 0.14, y: 34)
                    Text("π").position(x: proxy.size.width * 0.88, y: 44)
                    Text("x + y").position(x: proxy.size.width * 0.15, y: proxy.size.height - 28)
                    Text("÷").position(x: proxy.size.width * 0.87, y: proxy.size.height - 34)
                }.font(.system(.title3, design: .serif).italic()).foregroundStyle(SitePalette.indigo.opacity(0.22)).accessibilityHidden(true)
            }
            VStack(spacing: 14) {
                Image("SiteLogo").resizable().scaledToFit().frame(width: 86, height: 86)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(.white.opacity(0.65), lineWidth: 2))
                    .shadow(color: SitePalette.indigo.opacity(0.25), radius: 16, y: 8)
                    .accessibilityLabel("Logo Le Quart d’Heure Maths")
                VStack(spacing: 6) {
                    Text(salutation).font(.subheadline.weight(.semibold)).foregroundStyle(SitePalette.indigo.opacity(0.75))
                    Text("Le Quart d’Heure Maths").font(.system(.largeTitle, design: .rounded).weight(.heavy)).multilineTextAlignment(.center).foregroundStyle(SitePalette.indigo).fixedSize(horizontal: false, vertical: true)
                    Text("Vidéos courtes, exercices interactifs et progressifs, suivi de tes progrès.")
                        .font(.subheadline).multilineTextAlignment(.center).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    Label("De la 6e à la Terminale", systemImage: "sparkles")
                    Label("Vidéos et exercices", systemImage: "play.rectangle")
                }.font(.caption.bold())
                    .padding(.horizontal, 12).padding(.vertical, 8).modifier(GlassHero())
            }.padding(.vertical, 30).padding(.horizontal, 26)
        }.clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
    private func resumeCard(_ chapter: Chapter) -> some View {
        NavigationLink { ChapterView(chapter: chapter, exerciseFiles: catalog.exerciseFiles) } label: {
            HStack(spacing: 14) {
                Image(systemName: "bookmark.fill").font(.title3).foregroundStyle(.white)
                    .frame(width: 50, height: 50).background(SitePalette.heroGradient(), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text("REPRENDRE").font(.caption2.bold()).tracking(1).foregroundStyle(SitePalette.indigo)
                    Text(chapterParts(chapter.chapitre).title).font(.headline).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
                    Text(levelName(chapter.niveau) + " · " + chapter.section).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(SitePalette.indigo)
            }.padding(16).modifier(SiteCard())
        }.buttonStyle(.plain).accessibilityIdentifier("home.resume")
    }
    private func levelGroup(_ title: String, subtitle: String, levels: [Level], tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 10) {
                RoundedRectangle(cornerRadius: 3).fill(LinearGradient(colors: [tint, tint.opacity(0.55)], startPoint: .top, endPoint: .bottom)).frame(width: 5, height: 42)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.title2.bold())
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
            }.padding(.horizontal, 3)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 165), spacing: 12)], spacing: 12) {
                ForEach(levels) { level in
                    let chapters = catalog.chapters.filter { $0.niveau == level.id }
                    let videos = chapters.flatMap(\.sousParties).flatMap(\.videos).filter { youtubeID($0) != nil }.count
                    NavigationLink(value: level) {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(alignment: .center, spacing: 12) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(LinearGradient(colors: [tint, tint.opacity(0.7)], startPoint: .topLeading, endPoint: .bottomTrailing))
                                    Image(systemName: level.symbol).font(.headline).foregroundStyle(.white)
                                }.frame(width: 44, height: 44).shadow(color: tint.opacity(0.35), radius: 6, y: 2)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(level.name).font(.headline).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.8)
                                    Text(chapters.isEmpty ? "Bientôt" : "\(chapters.count) chapitre\(chapters.count > 1 ? "s" : "")").font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
                                }
                                Spacer(minLength: 2)
                                Image(systemName: "arrow.up.right").font(.caption.bold()).foregroundStyle(SitePalette.indigo)
                            }
                            if !chapters.isEmpty {
                                Text(levelInfoLine(videos: videos, notions: chapters.flatMap(\.sousParties).count))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                            }
                        }.frame(maxWidth: .infinity, minHeight: appearance.compactCards ? 96 : 112, alignment: .topLeading).padding(16).modifier(SiteCard())
                            .contentShape(RoundedRectangle(cornerRadius: 22))
                    }.buttonStyle(.plain).accessibilityIdentifier("level.\(level.id)")
                }
            }
        }
    }
}

struct SiteSearchView: View {
    @ObservedObject var catalog: Catalog
    @EnvironmentObject private var appearance: AppearanceController
    let query: String
    private var results: [Chapter] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return catalog.chapters.filter { chapter in
            chapter.chapitre.localizedStandardContains(q) || chapter.section.localizedStandardContains(q) || chapter.sousParties.contains { $0.label.localizedStandardContains(q) }
        }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Résultats").font(.title2.bold())
                    Spacer()
                    SiteBadge(title: "\(results.count) chapitre\(results.count > 1 ? "s" : "")", icon: "magnifyingglass")
                }.padding(.bottom, 4)
                if results.isEmpty {
                    Label("Aucun chapitre ou notion trouvé.", systemImage: "magnifyingglass").foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(20).modifier(SiteCard())
                }
                ForEach(results) { chapter in
                    NavigationLink { ChapterView(chapter: chapter, exerciseFiles: catalog.exerciseFiles) } label: {
                        VStack(alignment: .leading, spacing: 10) {
                            SiteBadge(title: levelName(chapter.niveau), icon: "graduationcap")
                            ChapterCardContents(chapter: chapter, query: query)
                        }.padding(18).modifier(SiteCard())
                    }.buttonStyle(.plain)
                }
            }.frame(maxWidth: 760).padding(16)
        }.scrollIndicators(.hidden).background(SiteBackground()).accessibilityLabel("Résultats de recherche")
    }
}

struct ChapterCardContents: View {
    let chapter: Chapter
    let query: String
    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text(chapterParts(chapter.chapitre).title).font(.headline).foregroundStyle(.primary)
                Text(chapter.section).font(.caption).foregroundStyle(.secondary)
                if let topic = chapter.sousParties.first(where: { $0.label.localizedStandardContains(query.trimmingCharacters(in: .whitespacesAndNewlines)) }) {
                    Text(topic.label).font(.subheadline).foregroundStyle(SitePalette.indigo).padding(.top, 2)
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(SitePalette.indigo)
        }
    }
}

enum LegalPage: String, Identifiable { case mentions, privacy; var id: String { rawValue } }
struct SettingsView: View {
    @ObservedObject var catalog: Catalog
    @EnvironmentObject private var appearance: AppearanceController
    @Environment(\.colorScheme) private var scheme
    @State private var legalPage: LegalPage?
    @State private var rappelActif = false
    @State private var rappelHeure = 18
    @State private var rappelRefuse = false
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                                        SheetHero(title: "À ta façon", subtitle: "Personnalise ton expérience sur cet appareil.", icon: "slider.horizontal.3")
                    Text("Thème").font(.title3.bold())
                    BasculeApparence(appearance: appearance)
                        .frame(maxWidth: .infinity)
                        .padding(14).modifier(SiteCard())
                    Text("Couleur de l’app").font(.title3.bold())
                    VStack(alignment: .leading, spacing: 12) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: 8)], spacing: 10) {
                            ForEach(AccentTheme.all) { theme in accentSwatch(theme) }
                        }
                        Text("La couleur s’applique aux boutons, aux titres et aux cartes de toute l’app.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }.padding(14).modifier(SiteCard())
                    Text("Fond des écrans").font(.title3.bold())
                    VStack(alignment: .leading, spacing: 12) {
                        Text("1 · Le motif").font(.subheadline.bold()).foregroundStyle(.secondary)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 108), spacing: 10)], spacing: 12) {
                            ForEach(BackgroundPattern.all) { theme in patternCard(theme) }
                        }
                        Text("2 · La couleur").font(.subheadline.bold()).foregroundStyle(.secondary)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 10)], spacing: 12) {
                            ForEach(BackgroundPalette.all) { theme in paletteCard(theme) }
                        }
                        Text("Compose ton fond : les motifs sont dessinés avec la couleur de l’app, sur la couleur choisie.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }.padding(14).modifier(SiteCard())
                    Text("Taille du texte").font(.title3.bold())
                    VStack(spacing: 0) {
                        HStack(spacing: 12) {
                            Image(systemName: "textformat.size").foregroundStyle(SitePalette.indigo).frame(width: 38, height: 38).background(SitePalette.indigo.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Taille du texte").font(.subheadline.bold()).foregroundStyle(.primary)
                                Text("S’applique à toute l’app").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Picker("Taille du texte", selection: Binding(get: { appearance.textSizeID }, set: { appearance.selectTextSize($0) })) {
                                Text("Système").tag("system")
                                Text("Petit").tag("petit")
                                Text("Moyen").tag("moyen")
                                Text("Grand").tag("grand")
                                Text("Très grand").tag("tresgrand")
                            }.pickerStyle(.menu).labelsHidden().font(.subheadline.bold())
                        }.padding(.vertical, 9).padding(.horizontal, 4)
                    }.padding(12).modifier(SiteCard())
                    Text("Icône de l’app").font(.title3.bold())
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 18) {
                            ForEach(IconOption.all) { option in iconCard(option) }
                        }
                        Text("S’applique à l’icône de l’écran d’accueil.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }.padding(14).modifier(SiteCard())
                    Text("Affichage").font(.title3.bold())
                    VStack(spacing: 0) {
                        toggleRow("Formules décoratives", detail: "Petites formules flottantes sur l’accueil", icon: "sum", isOn: appearance.decorations) { appearance.toggleDecorations() }
                        Divider().padding(.leading, 54)
                        toggleRow("Cartes compactes", detail: "Plus de contenu à l’écran", icon: "square.grid.2x2", isOn: appearance.compactCards) { appearance.toggleCompact() }
                        Divider().padding(.leading, 54)
                        toggleRow("Coins arrondis", detail: "Désactive pour des cartes aux coins nets", icon: "rectangle.roundedtop", isOn: appearance.roundedCards) { appearance.toggleRoundedCards() }
                        Divider().padding(.leading, 54)
                        toggleRow("Ombres des cartes", detail: "Désactive pour un rendu plus plat", icon: "square.stack.3d.up", isOn: appearance.cardShadows) { appearance.toggleCardShadows() }
                        Divider().padding(.leading, 54)
                        toggleRow("Retour tactile", detail: "Vibration à la réussite d’un exercice", icon: "iphone.radiowaves.left.and.right", isOn: appearance.haptics) { appearance.toggleHaptics() }
                    }.padding(12).modifier(SiteCard())
                    Button(role: .destructive) { appearance.resetAppearance() } label: {
                        Label("Réinitialiser l’apparence", systemImage: "arrow.counterclockwise")
                            .font(.subheadline.bold()).frame(maxWidth: .infinity, alignment: .leading)
                    }.padding(.horizontal, 4).padding(.top, 2)
                    Text("Rappels").font(.title3.bold())
                    VStack(spacing: 0) {
                        Button { basculerRappel() } label: {
                            settingsRow("Rappel quotidien", detail: rappelActif ? "Tous les jours à \(rappelHeure) h" : "Désactivé", icon: rappelActif ? "bell.fill" : "bell", external: false)
                        }.buttonStyle(.plain).accessibilityIdentifier("notifications.daily")
                        if rappelActif {
                            Divider().padding(.leading, 54)
                            Button { changerHeureRappel() } label: {
                                settingsRow("Changer l’heure", detail: "De 16 h à 20 h, à l’heure choisie", icon: "clock", external: false)
                            }.buttonStyle(.plain)
                        }
                    }.padding(12).modifier(SiteCard())
                    if rappelRefuse {
                        Label("Autorisation refusée : active les notifications de l’app dans Réglages iOS.", systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Text("Le site").font(.title3.bold())
                    Link(destination: URL(string: "https://lequartheuremaths.fr/")!) {
                        settingsRow("Ouvrir le site", detail: "lequartheuremaths.fr", icon: "globe", external: true)
                    }.buttonStyle(.plain).padding(14).modifier(SiteCard())
                    Link(destination: URL(string: "mailto:contact@lequartheuremaths.fr?subject=Retour%20sur%20l%E2%80%99application%20iOS")!) {
                        settingsRow("Écrire un retour", detail: "Un bug, une idée, une remarque", icon: "envelope", external: true)
                    }.buttonStyle(.plain).padding(14).modifier(SiteCard())
                    Text("À propos").font(.title3.bold())
                    VStack(spacing: 0) {
                        HStack { Text("Version"); Spacer(); Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—").foregroundStyle(.secondary) }.font(.subheadline).padding(12)
                        Divider().padding(.leading, 12)
                        HStack { Text("Version du contenu"); Spacer(); Text(catalog.contentVersion.isEmpty ? "—" : catalog.contentVersion).foregroundStyle(.secondary) }.font(.subheadline).padding(12).accessibilityIdentifier("content.version")
                        Divider().padding(.leading, 12)
                        HStack { Text("Langue de l’interface"); Spacer(); Text("Français").foregroundStyle(.secondary) }.font(.subheadline).padding(12)
                        Divider().padding(.leading, 12)
                        Button { legalPage = .mentions } label: { settingsRow("Mentions légales", detail: nil, icon: "doc.text", external: false) }.buttonStyle(.plain).accessibilityIdentifier("settings.mentions")
                        Divider().padding(.leading, 54)
                        Button { legalPage = .privacy } label: { settingsRow("Données personnelles", detail: nil, icon: "hand.raised", external: false) }.buttonStyle(.plain).accessibilityIdentifier("settings.privacy")
                    }.padding(12).modifier(SiteCard())
                    Text("Le catalogue se met à jour automatiquement quand une nouvelle version est publiée ; les images restent incluses dans l’app. Les vidéos nécessitent une connexion Internet.").font(.footnote).foregroundStyle(.secondary)
                }.frame(maxWidth: 700).padding(16).padding(.bottom, 22)
            }.scrollIndicators(.hidden).background(SiteBackground())
            .navigationTitle("Réglages").navigationBarTitleDisplayMode(.inline)
        .onAppear { rappelActif = RappelsQuotidiens.actif; rappelHeure = RappelsQuotidiens.heure }
            .sheet(item: $legalPage) { page in LegalInfoView(page: page).preferredColorScheme(appearance.scheme) }
        }.tint(SitePalette.indigo)
    }
    // Interrupteur d'apparence : un pouce glisse entre trois positions et prend les couleurs du mode.
    private struct BasculeApparence: View {
        @ObservedObject var appearance: AppearanceController
        private let segments: [(valeur: String, icone: String, label: String)] = [
            ("light", "sun.max.fill", "Clair"),
            ("automatic", "circle.lefthalf.filled", "Auto"),
            ("dark", "moon.fill", "Sombre")
        ]
        private var index: Int {
            switch appearance.selection { case "light": return 0; case "dark": return 2; default: return 1 }
        }
        var body: some View {
            ZStack {
                Capsule().fill(Color.primary.opacity(0.07))
                Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                Capsule().fill(pouce).frame(width: 82, height: 40)
                    .overlay(etoiles)
                    .shadow(color: reflet, radius: 6, y: 2)
                    .offset(x: CGFloat(index - 1) * 88)
                    .animation(.spring(response: 0.42, dampingFraction: 0.62), value: index)
                HStack(spacing: 0) {
                    ForEach(Array(segments.enumerated()), id: \.offset) { i, seg in
                        Button {
                            withAnimation(.spring(response: 0.42, dampingFraction: 0.62)) { appearance.select(seg.valeur) }
                            if appearance.haptics { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: seg.icone).font(.system(size: 13, weight: .semibold)).foregroundStyle(couleurIcone(actif: i == index, valeur: seg.valeur))
                                Text(seg.label).font(.system(size: 11, weight: .bold)).foregroundStyle(couleurTexte(actif: i == index, valeur: seg.valeur))
                            }
                            .frame(width: 88, height: 46).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .accessibilityLabel(seg.valeur == "light" ? "Clair" : seg.valeur == "automatic" ? "Automatique" : "Sombre")
                            .accessibilityAddTraits(i == index ? .isSelected : [])
                            .accessibilityIdentifier("theme.\(seg.valeur)")
                    }
                }
            }.frame(width: 264, height: 46)
        }
        // Le pouce : soleil doré pour clair, indigo pour automatique, nuit pour sombre.
        private var pouce: LinearGradient {
            switch index {
            case 0: return LinearGradient(colors: [Color(red: 1.0, green: 0.99, blue: 0.95), Color(red: 0.99, green: 0.92, blue: 0.78)], startPoint: .top, endPoint: .bottom)
            case 2: return LinearGradient(colors: [Color(red: 0.25, green: 0.28, blue: 0.42), Color(red: 0.13, green: 0.15, blue: 0.26)], startPoint: .top, endPoint: .bottom)
            default: return LinearGradient(colors: [Color(red: 0.36, green: 0.35, blue: 0.92), Color(red: 0.24, green: 0.23, blue: 0.68)], startPoint: .top, endPoint: .bottom)
            }
        }
        private var reflet: Color {
            switch index {
            case 0: return Color(red: 0.98, green: 0.72, blue: 0.25).opacity(0.4)
            case 2: return Color.black.opacity(0.35)
            default: return Color(red: 0.30, green: 0.29, blue: 0.80).opacity(0.35)
            }
        }
        @ViewBuilder private var etoiles: some View {
            if index == 2 {
                Circle().fill(Color.white.opacity(0.9)).frame(width: 2.5, height: 2.5).offset(x: -22, y: -9)
                Circle().fill(Color.white.opacity(0.65)).frame(width: 2, height: 2).offset(x: 12, y: 9)
                Circle().fill(Color.white.opacity(0.8)).frame(width: 1.6, height: 1.6).offset(x: 27, y: -5)
            }
        }
        private func couleurIcone(actif: Bool, valeur: String) -> Color {
            guard actif else { return Color.secondary }
            return valeur == "light" ? Color(red: 0.98, green: 0.55, blue: 0.10) : Color.white
        }
        private func couleurTexte(actif: Bool, valeur: String) -> Color {
            guard actif else { return Color.secondary }
            return valeur == "light" ? Color(red: 0.42, green: 0.31, blue: 0.08) : Color.white
        }
    }
    private func settingsRow(_ title: String, detail: String?, icon: String, external: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(SitePalette.indigo).frame(width: 38, height: 38).background(SitePalette.indigo.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 3) { Text(title).font(.subheadline.bold()).foregroundStyle(.primary); if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) } }
            Spacer(minLength: 4)
            Image(systemName: external ? "arrow.up.right" : "chevron.right").font(.caption.bold()).foregroundStyle(SitePalette.indigo)
        }.padding(.vertical, 10).contentShape(Rectangle())
    }
    private var isDarkNow: Bool { scheme == .dark }
    private func basculerRappel() {
        if rappelActif {
            RappelsQuotidiens.annuler()
            rappelActif = false
        } else {
            Task { @MainActor in
                let accord = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
                if accord {
                    RappelsQuotidiens.planifier(heure: rappelHeure)
                    rappelActif = true
                    rappelRefuse = false
                } else {
                    rappelRefuse = true
                }
            }
        }
    }
    private func changerHeureRappel() {
        rappelHeure = rappelHeure >= 20 ? 16 : rappelHeure + 1
        if rappelActif { RappelsQuotidiens.planifier(heure: rappelHeure) }
    }
    private func accentSwatch(_ theme: AccentTheme) -> some View {
        let selected = appearance.accentID == theme.id
        return Button { appearance.selectAccent(theme.id) } label: {
            VStack(spacing: 7) {
                ZStack {
                    Circle().fill(theme.color(dark: isDarkNow)).frame(width: 46, height: 46)
                        .overlay(Circle().strokeBorder(SitePalette.indigo.opacity(selected ? 0.9 : 0.12), lineWidth: selected ? 3 : 1))
                    if selected { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(theme.color(dark: !isDarkNow)) }
                }
                Text(theme.name).font(.caption2.weight(selected ? .bold : .regular))
                    .foregroundStyle(selected ? SitePalette.indigo : Color.secondary).lineLimit(1).minimumScaleFactor(0.75)
            }.padding(.vertical, 4).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityIdentifier("accent.\(theme.id)")
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
    // Aperçu d'un motif, dessiné sur la couleur de fond actuellement choisie.
    private func patternCard(_ theme: BackgroundPattern) -> some View {
        let selected = appearance.backgroundPatternID == theme.id
        let palette = BackgroundPalette.theme(id: appearance.backgroundPaletteID)
        let base = isDarkNow ? palette.darkColor : palette.baseColor
        let encre = SitePalette.indigo.opacity(isDarkNow ? 0.16 : 0.12)
        return Button { appearance.selectBackgroundPattern(theme.id) } label: {
            VStack(spacing: 8) {
                ZStack(alignment: .topTrailing) {
                    Group {
                        if theme.gradient { LinearGradient(colors: [base, palette.tone2(dark: isDarkNow)], startPoint: .topLeading, endPoint: .bottomTrailing) }
                        else { Rectangle().fill(base) }
                        if let dessin = theme.pattern {
                            Canvas { ctx, taille in
                                var ctx = ctx
                                dessinerMotif(&ctx, size: taille, motif: dessin, ink: encre)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity).frame(height: 62).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(SitePalette.indigo.opacity(selected ? 0.9 : 0.12), lineWidth: selected ? 3 : 1))
                    if selected { Image(systemName: "checkmark.circle.fill").font(.body).foregroundStyle(SitePalette.indigo).background(Circle().fill(.white)).padding(5) }
                }
                Text(theme.name).font(.caption2.weight(selected ? .bold : .regular))
                    .foregroundStyle(selected ? SitePalette.indigo : Color.secondary)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityIdentifier("bgpattern.\(theme.id)")
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
    // Aperçu d'une couleur de fond : teinte du jour en haut, teinte de nuit en bas.
    private func paletteCard(_ theme: BackgroundPalette) -> some View {
        let selected = appearance.backgroundPaletteID == theme.id
        return Button { appearance.selectBackgroundPalette(theme.id) } label: {
            VStack(spacing: 7) {
                ZStack(alignment: .topTrailing) {
                    LinearGradient(colors: [theme.baseColor, theme.darkColor], startPoint: .top, endPoint: .bottom)
                        .frame(maxWidth: .infinity).frame(height: 56).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(SitePalette.indigo.opacity(selected ? 0.9 : 0.12), lineWidth: selected ? 3 : 1))
                    if selected { Image(systemName: "checkmark.circle.fill").font(.body).foregroundStyle(SitePalette.indigo).background(Circle().fill(.white)).padding(4) }
                }
                Text(theme.name).font(.caption2.weight(selected ? .bold : .regular))
                    .foregroundStyle(selected ? SitePalette.indigo : Color.secondary)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityIdentifier("bgpalette.\(theme.id)")
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
    private func iconCard(_ option: IconOption) -> some View {
        let selected = appearance.iconStyle == option.id
        return Button { appearance.selectIcon(option.id) } label: {
            VStack(spacing: 8) {
                Image(option.id == IconOption.classique.id ? "IconeClassiquePreview" : "IconeHiverPreview")
                    .resizable().scaledToFill().frame(width: 74, height: 74)
                    .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 19, style: .continuous).stroke(SitePalette.indigo.opacity(selected ? 0.95 : 0.12), lineWidth: selected ? 3 : 1))
                    .shadow(color: SitePalette.indigo.opacity(selected ? 0.28 : 0.10), radius: selected ? 9 : 5, y: 3)
                Text(option.name).font(.caption2.weight(selected ? .bold : .regular))
                    .foregroundStyle(selected ? SitePalette.indigo : Color.secondary)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityIdentifier("icon.\(option.id)")
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
    private func toggleRow(_ title: String, detail: String, icon: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button { action() } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(SitePalette.indigo).frame(width: 38, height: 38).background(SitePalette.indigo.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.bold()).foregroundStyle(.primary)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(isOn ? SitePalette.indigo : Color.secondary)
            }.padding(.vertical, 9).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityIdentifier(title == "Formules décoratives" ? "setting.decorations" : "setting.compact")
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

struct LegalInfoView: View {
    @EnvironmentObject private var appearance: AppearanceController
    let page: LegalPage
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    SheetHero(title: page == .mentions ? "Mentions légales" : "Données personnelles", subtitle: "Informations disponibles directement dans l’app.", icon: page == .mentions ? "doc.text" : "hand.raised")
                    if page == .mentions {
                        legalSection("Application officielle", "Le Quart d’Heure Maths est une application de ressources de mathématiques, de la 6e à la Terminale. Développement de l’application : Martin Berranger, à titre personnel.\nContact : contact@lequartheuremaths.fr")
                        legalSection("Éditeurs du site", "Florent Marty et Delphine Loze, professeurs de mathématiques, éditent le site lequartheuremaths.fr à titre personnel.\nContact : contact@lequartheuremaths.fr")
                        legalSection("Hébergement du site", "o2switch, 222-224 boulevard Gustave Flaubert, 63000 Clermont-Ferrand, France. Cet hébergement concerne le site web.")
                        legalSection("Propriété intellectuelle", "Les contenus, vidéos, exercices et documents appartiennent à leurs auteurs. Leur utilisation en classe ou pour réviser est autorisée par les éditeurs du site ; leur copie ou diffusion ailleurs nécessite une autorisation.")
                        legalSection("Services tiers", "Les vidéos sont proposées avec le lecteur YouTube. Leur disponibilité et leur fonctionnement dépendent de ce service et d’une connexion Internet.")
                    } else {
                        legalSection("Dans cette application", "Le thème, les favoris et les résultats des exercices sont conservés sur cet appareil pour personnaliser l’application et suivre tes progrès. Ils ne sont pas synchronisés avec le site. Tu peux effacer les résultats dans Mon espace et retirer chaque favori depuis son chapitre. La désinstallation peut effacer ces données ; une sauvegarde de l’appareil peut les conserver.")
                        legalSection("Vidéos et liens extérieurs", "Lorsque tu ouvres une vidéo, le lecteur YouTube se connecte à ses serveurs. YouTube et Google peuvent recevoir des données techniques, notamment ton adresse IP, et utiliser des cookies ou identifiants selon leurs propres règles. L’ouverture du site utilise ton navigateur. Consulte les politiques de ces services pour connaître leurs pratiques.")
                        legalSection("Sur le site", "Le site dispose de sa propre politique de données personnelles. Certaines fonctionnalités du site utilisent notamment un code élève et des données de progression ; ces fonctionnalités ne sont pas synchronisées avec l’application.")
                        legalSection("Tes droits et contact", "Pour toute question concernant les données personnelles, contacte contact@lequartheuremaths.fr. Selon la situation, tu peux demander l’accès, la rectification ou l’effacement de tes données, ainsi que l’exercice de tes autres droits. Les parents peuvent accompagner les mineurs. Tu peux aussi adresser une réclamation à la CNIL.")
                    }
                    Text("Les informations concernant le site peuvent évoluer : sa politique accessible depuis les réglages fait référence pour le site.").font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 4)
                }.frame(maxWidth: 700).padding(16).padding(.bottom, 20)
            }.scrollIndicators(.hidden).background(SiteBackground())
            .navigationTitle(page == .mentions ? "Mentions légales" : "Données personnelles").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } } }
        }.tint(SitePalette.indigo)
    }
    private func legalSection(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.headline).foregroundStyle(SitePalette.indigo)
            Text(text).font(.subheadline).lineSpacing(4).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(18).modifier(SiteCard())
    }
}

// Décor mathématique des bandeaux : symboles en filigrane, dans l'esprit du site.
struct HeroDecor: ViewModifier {
    @EnvironmentObject private var appearance: AppearanceController
    func body(content: Content) -> some View {
        content.overlay(alignment: .trailing) {
            if appearance.decorations {
                Text("π ∑ √").font(.system(size: 58, weight: .bold, design: .serif).italic())
                    .foregroundStyle(.white.opacity(0.12)).rotationEffect(.degrees(-8))
                    .padding(.trailing, 10).accessibilityHidden(true).allowsHitTesting(false)
            }
        }
    }
}
struct SheetHero: View {
    let title: String
    let subtitle: String
    let icon: String
    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: icon).font(.title2).foregroundStyle(.white).frame(width: 52, height: 52).background(Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 16))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title2.bold()).foregroundStyle(.white)
                Text(subtitle).font(.subheadline).foregroundStyle(Color.white.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
            .background(SitePalette.heroGradient(), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .modifier(HeroDecor())
    }
}

// Positions et tailles des motifs dessinés (fractions de l'écran, positions fixes).
struct MotifDecor {
    static let formules: [(x: CGFloat, y: CGFloat, symbole: String, taille: CGFloat)] = [
        (0.10, 0.14, "π", 26), (0.34, 0.08, "∑", 20), (0.56, 0.18, "√", 23), (0.80, 0.10, "×", 26),
        (0.92, 0.32, "÷", 20), (0.18, 0.44, "+", 23), (0.46, 0.40, "π", 18), (0.68, 0.54, "=", 21),
        (0.88, 0.64, "√", 18), (0.10, 0.74, "∑", 19), (0.36, 0.84, "×", 22), (0.62, 0.88, "π", 20),
        (0.84, 0.94, "+", 18)]
    static let etoiles: [(x: CGFloat, y: CGFloat, symbole: String, taille: CGFloat)] = [
        (0.08, 0.12, "✦", 16), (0.30, 0.07, "+", 14), (0.52, 0.16, "✦", 12), (0.74, 0.09, "•", 16),
        (0.92, 0.20, "✦", 15), (0.16, 0.36, "+", 13), (0.42, 0.32, "•", 14), (0.64, 0.42, "✦", 17),
        (0.86, 0.50, "+", 14), (0.10, 0.62, "✦", 13), (0.34, 0.72, "•", 15), (0.58, 0.80, "+", 14),
        (0.80, 0.88, "✦", 16), (0.22, 0.92, "✦", 12)]
    static let bulles: [(x: CGFloat, y: CGFloat, rayon: CGFloat)] = [
        (0.12, 0.18, 22), (0.40, 0.10, 14), (0.68, 0.22, 28), (0.90, 0.12, 16),
        (0.22, 0.46, 16), (0.52, 0.42, 24), (0.80, 0.52, 15), (0.10, 0.72, 26),
        (0.38, 0.80, 15), (0.64, 0.86, 22), (0.90, 0.82, 14), (0.26, 0.96, 12)]
}
// Dessine un motif de fond : encre = couleur de l'app, opaque selon le thème clair ou sombre.
func dessinerMotif(_ ctx: inout GraphicsContext, size: CGSize, motif: String, ink: Color) {
    switch motif {
    case "grille":
        var path = Path()
        var x: CGFloat = 0
        while x <= size.width { path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: size.height)); x += 26 }
        var y: CGFloat = 0
        while y <= size.height { path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: size.width, y: y)); y += 26 }
        ctx.stroke(path, with: .color(ink), lineWidth: 1)
    case "points":
        var y: CGFloat = 13
        var ligne = 0
        while y <= size.height {
            var x: CGFloat = ligne % 2 == 0 ? 13 : 26
            while x <= size.width { ctx.fill(Path(ellipseIn: CGRect(x: x - 1.6, y: y - 1.6, width: 3.2, height: 3.2)), with: .color(ink)); x += 26 }
            y += 26; ligne += 1
        }
    case "millimetre":
        var fin = Path(), fort = Path()
        var x: CGFloat = 0
        while x <= size.width {
            if x.truncatingRemainder(dividingBy: 65) == 0 { fort.move(to: CGPoint(x: x, y: 0)); fort.addLine(to: CGPoint(x: x, y: size.height)) }
            else { fin.move(to: CGPoint(x: x, y: 0)); fin.addLine(to: CGPoint(x: x, y: size.height)) }
            x += 13
        }
        var y: CGFloat = 0
        while y <= size.height {
            if y.truncatingRemainder(dividingBy: 65) == 0 { fort.move(to: CGPoint(x: 0, y: y)); fort.addLine(to: CGPoint(x: size.width, y: y)) }
            else { fin.move(to: CGPoint(x: 0, y: y)); fin.addLine(to: CGPoint(x: size.width, y: y)) }
            y += 13
        }
        ctx.stroke(fin, with: .color(ink), lineWidth: 0.7)
        ctx.stroke(fort, with: .color(ink), lineWidth: 1.4)
    case "rayures":
        var path = Path()
        var x: CGFloat = -size.height
        while x <= size.width { path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x + size.height, y: size.height)); x += 24 }
        ctx.stroke(path, with: .color(ink), lineWidth: 6)
    case "formules", "etoiles":
        let donnees = motif == "formules" ? MotifDecor.formules : MotifDecor.etoiles
        for d in donnees {
            ctx.draw(Text(d.symbole).font(.system(size: d.taille, weight: .bold, design: motif == "formules" ? .serif : .rounded)).foregroundColor(ink),
                     at: CGPoint(x: d.x * size.width, y: d.y * size.height))
        }
    case "bulles":
        for d in MotifDecor.bulles {
            let cercle = Path(ellipseIn: CGRect(x: d.x * size.width - d.rayon, y: d.y * size.height - d.rayon, width: d.rayon * 2, height: d.rayon * 2))
            ctx.stroke(cercle, with: .color(ink), lineWidth: 2.2)
        }
    case "treillis":
        var aller = Path(), retour = Path()
        var x: CGFloat = -size.height
        while x <= size.width {
            aller.move(to: CGPoint(x: x, y: 0)); aller.addLine(to: CGPoint(x: x + size.height, y: size.height))
            retour.move(to: CGPoint(x: x + size.height, y: 0)); retour.addLine(to: CGPoint(x: x, y: size.height))
            x += 44
        }
        ctx.stroke(aller, with: .color(ink), lineWidth: 1.6)
        ctx.stroke(retour, with: .color(ink), lineWidth: 1.6)
    case "vague":
        for k in 0..<5 {
            var path = Path()
            let base = size.height * (0.16 + 0.18 * CGFloat(k))
            var x: CGFloat = 0
            while x <= size.width + 7 {
                let y = base + size.height * 0.045 * sin(Double(x) / 46.0 + Double(k) * 1.1)
                if x == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
                x += 7
            }
            ctx.stroke(path, with: .color(ink), lineWidth: 2.2)
        }
    default: break
    }
}

// Visual language shared by the native level, chapter and exercise screens.
struct SiteBackground: View {
    @EnvironmentObject private var appearance: AppearanceController
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let motif = BackgroundPattern.theme(id: appearance.backgroundPatternID)
        let palette = BackgroundPalette.theme(id: appearance.backgroundPaletteID)
        let sombre = scheme == .dark
        let base = sombre ? palette.darkColor : palette.baseColor
        let encre = appearance.accent.opacity(sombre ? 0.14 : 0.10)
        Group {
            if motif.gradient { LinearGradient(colors: [base, palette.tone2(dark: sombre)], startPoint: .topLeading, endPoint: .bottomTrailing) }
            else { Rectangle().fill(base) }
            if let dessin = motif.pattern {
                Canvas { ctx, taille in
                    var ctx = ctx
                    dessinerMotif(&ctx, size: taille, motif: dessin, ink: encre)
                }
            }
        }.ignoresSafeArea()
    }
}
struct SiteCard: ViewModifier {
    @EnvironmentObject private var appearance: AppearanceController
    func body(content: Content) -> some View {
        content.background(SitePalette.card, in: RoundedRectangle(cornerRadius: appearance.roundedCards ? 22 : 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: appearance.roundedCards ? 22 : 8, style: .continuous).stroke(SitePalette.indigo.opacity(0.08), lineWidth: 1))
            .shadow(color: appearance.cardShadows ? SitePalette.indigo.opacity(0.08) : .clear, radius: appearance.cardShadows ? 14 : 0, x: 0, y: appearance.cardShadows ? 6 : 0)
    }
}
struct SiteBadge: View {
    let title: String
    let icon: String
    var color: Color = SitePalette.indigo
    var body: some View {
        Label(title, systemImage: icon).font(.caption.weight(.semibold))
            .foregroundStyle(color).padding(.horizontal, 11).padding(.vertical, 7)
            .background(color.opacity(0.10), in: Capsule())
    }
}
func chapterParts(_ title: String) -> (code: String?, title: String) {
    let parts = title.split(separator: ".", maxSplits: 1).map(String.init)
    guard parts.count == 2, parts[0].range(of: "^[A-Za-z][0-9]+$", options: .regularExpression) != nil else { return (nil, title) }
    return (parts[0], parts[1].trimmingCharacters(in: .whitespacesAndNewlines))
}
// Couleurs des domaines du site : chaque domaine a sa couleur, comme les
// pastilles du site (N nombres, D données, P proportionnalité, M mesures,
// G géométrie, A algorithmique, Z automatismes).
let domaineCouleurs: [String: (accent: (CGFloat, CGFloat, CGFloat), sombre: (CGFloat, CGFloat, CGFloat))] = [
    "N": ((0x15/255, 0x80/255, 0x3D/255), (134/255, 239/255, 172/255)),
    "D": ((0xBE/255, 0x18/255, 0x5D/255), (249/255, 168/255, 212/255)),
    "P": ((0x0E/255, 0x74/255, 0x90/255), (103/255, 232/255, 249/255)),
    "M": ((0xC2/255, 0x41/255, 0x0C/255), (253/255, 186/255, 116/255)),
    "G": ((0x7C/255, 0x3A/255, 0xED/255), (196/255, 181/255, 253/255)),
    "A": ((0x1D/255, 0x4E/255, 0xD8/255), (147/255, 197/255, 253/255)),
    "Z": ((0xB4/255, 0x53/255, 0x09/255), (252/255, 211/255, 77/255)),
]
func domainLetter(_ chapitre: String, section: String) -> String {
    let lettres = Set(["N", "D", "P", "M", "G", "A", "Z"])
    if let lettre = chapitre.first, lettres.contains(String(lettre)) { return String(lettre) }
    let s = canonicalChapter(section)
    if s.contains("geometrie") || s.contains("espace") { return "G" }
    if s.contains("mesure") || s.contains("grandeur") { return "M" }
    if s.contains("donnees") || s.contains("gestion") { return "D" }
    if s.contains("proportionnalite") || s.contains("fonction") { return "P" }
    if s.contains("algorithmique") || s.contains("programmation") { return "A" }
    if s.contains("automatismes") { return "Z" }
    return "N"
}
func chapterTint(_ section: String, _ chapitre: String = "") -> Color {
    let couleurs = domaineCouleurs[domainLetter(chapitre, section: section)] ?? domaineCouleurs["N"]!
    return Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: couleurs.sombre.0, green: couleurs.sombre.1, blue: couleurs.sombre.2, alpha: 1)
            : UIColor(red: couleurs.accent.0, green: couleurs.accent.1, blue: couleurs.accent.2, alpha: 1)
    })
}
func chapterIcon(_ section: String) -> String {
    let section = canonicalChapter(section)
    if section.contains("geometr") { return "triangle" }
    if section.contains("mesure") { return "ruler" }
    if section.contains("donnee") { return "chart.bar.xaxis" }
    return "plus.forwardslash.minus"
}
func levelName(_ id: String) -> String { Level.all.first(where: { $0.id == id })?.name ?? id }

// Progression d'une notion, calculée comme sur le site : exercices disponibles,
// réussis et tentés, à partir de la progression enregistrée sur l'appareil.
struct NotionCounts { var available = 0; var solved = 0; var attempted = 0
    var percent: Double { available > 0 ? Double(solved) / Double(available) : 0 }
    var finished: Bool { available > 0 && solved >= available }
    var status: String {
        if available == 0 { return "" }
        if finished { return "Terminé" }
        if solved > 0 || attempted > 0 { return "En cours" }
        return "À commencer"
    }
}
@MainActor func notionCounts(topic: String, files: [ExerciseFile], progress: LocalProgress) -> NotionCounts {
    var counts = NotionCounts()
    for file in files {
        guard file.fichier.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil,
              let decoded = CatalogStore.shared.decodedExercise(file.fichier) else { continue }
        let keyCounts = Dictionary(decoded.exercices.map { (exerciseKey($0), 1) }, uniquingKeysWith: +)
        for (index, original) in decoded.exercices.enumerated() {
            guard canonicalChapter(original.sousPartie) == canonicalChapter(topic), !horsCompte(original) else { continue }
            counts.available += 1
            let key = exerciseKey(original)
            let identity = keyCounts[key, default: 0] > 1 ? "\(key)-\(index)" : key
            if let record = progress.records[file.fichier + "|" + identity] {
                if record.solved { counts.solved += 1 } else if record.attempts > 0 { counts.attempted += 1 }
            }
        }
    }
    return counts
}
func levelInfoLine(videos: Int, notions: Int) -> String {
    var parts: [String] = []
    if videos > 0 { parts.append("\(videos) vidéo\(videos > 1 ? "s" : "")") }
    if notions > 0 { parts.append("\(notions) notion\(notions > 1 ? "s" : "")") }
    return parts.joined(separator: " · ")
}

struct LevelView: View {
    let level: Level
    let chapters: [Chapter]
    let exerciseFiles: [ExerciseFile]
    @EnvironmentObject private var appearance: AppearanceController
    @EnvironmentObject private var progress: LocalProgress
    @State private var stats: [String: NotionCounts] = [:]
    @State private var search = ""
    @State private var surprise: SurpriseCible? = nil
    @State private var defiOuvert = false
    @State private var selectedSection: String? = nil
    private var sections: [String] {
        var seen = Set<String>()
        return cartesChapitres.map(\.section).filter { seen.insert($0).inserted }
    }
    // 🎒 « Mes automatismes » : un bandeau d'entrée, pas une carte de chapitre (comme le site).
    private var chapitreEntree: Chapter? { chapters.first { estChapitreEntree($0.chapitre) } }
    private var cartesChapitres: [Chapter] { chapters.filter { !estChapitreEntree($0.chapitre) } }
    private var filtered: [Chapter] {
        cartesChapitres.filter { chapter in
            (selectedSection == nil || chapter.section == selectedSection) &&
            (search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
             chapter.chapitre.localizedStandardContains(search) || chapter.section.localizedStandardContains(search) ||
             chapter.sousParties.contains { $0.label.localizedStandardContains(search) })
        }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                levelHero
                if let entree = chapitreEntree {
                    NavigationLink { ChapterView(chapter: entree, exerciseFiles: exerciseFiles, levelChapters: chapters) } label: {
                        bandeauEntree
                    }.buttonStyle(.plain)
                }
                if !cartesChapitres.isEmpty { carteSurprise }
                if !cartesChapitres.isEmpty { carteDefiNiveau }
                if chapters.isEmpty {
                    Text("Les cours de ce niveau arrivent progressivement.")
                        .frame(maxWidth: .infinity, alignment: .leading).padding(20).modifier(SiteCard())
                } else {
                    searchField
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            filterButton("Tous", section: nil, count: cartesChapitres.count)
                            ForEach(sections, id: \.self) { section in
                                filterButton(section, section: section, count: cartesChapitres.filter { $0.section == section }.count)
                            }
                        }.padding(.vertical, 2)
                    }
                    if filtered.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "magnifyingglass").font(.title2).foregroundStyle(SitePalette.indigo)
                            Text("Aucun chapitre trouvé").font(.headline)
                            Text("Essaie une autre recherche ou un autre thème.").font(.subheadline).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity).padding(24).modifier(SiteCard())
                    }
                    ForEach(sections, id: \.self) { section in
                        let group = filtered.filter { $0.section == section }
                        if !group.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack(spacing: 10) {
                                    RoundedRectangle(cornerRadius: 2).fill(chapterTint(section, group.first?.chapitre ?? "")).frame(width: 5, height: 25)
                                    Text(section).font(.title3.bold())
                                }.padding(.horizontal, 4)
                                ForEach(group) { chapter in
                                    NavigationLink { ChapterView(chapter: chapter, exerciseFiles: exerciseFiles, levelChapters: chapters) } label: {
                                        ChapterCard(chapter: chapter, totals: stats[chapter.id])
                                    }.buttonStyle(.plain).accessibilityIdentifier("chapter.\(chapter.id)")
                                }
                            }
                        }
                    }
                    Text("La progression reste sur cet appareil.")
                        .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 4)
                }
            }.frame(maxWidth: 760).padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 32)
        }.scrollIndicators(.hidden)
        .background(SiteBackground())
        .navigationTitle(level.name).navigationBarTitleDisplayMode(.inline)
        .sheet(item: $surprise) { cible in
            NavigationStack {
                TopicExerciseView(topic: cible.label, files: cible.files, videos: [])
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Fermer") { surprise = nil }
                        }
                    }
            }
        }
        .sheet(isPresented: $defiOuvert) {
            NavigationStack {
                DefiView(niveau: level)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Fermer") { defiOuvert = false }
                        }
                    }
            }
        }
        .task { computeStats() }
    }
    // 🎲 Carte « Surprend-moi » : une notion au hasard dans ce niveau.
    private var carteSurprise: some View {
        Button { tirerSurprise() } label: {
            HStack(spacing: 14) {
                Text("🎲").font(.system(size: 28))
                    .frame(width: 50, height: 50).background(SitePalette.indigo.opacity(0.12), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Surprend-moi").font(.headline).foregroundStyle(.primary)
                    Text("Une notion au hasard en \(level.name)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 2)
                Image(systemName: "dice.fill").font(.headline).foregroundStyle(SitePalette.indigo)
            }.padding(16).modifier(SiteCard())
        }.buttonStyle(.plain)
        .accessibilityIdentifier("level.surprise")
    }
    // 🎯 Le défi du jour du niveau : un seul exercice compliqué (palier 3 ou C), le même pour tout le monde.
    private var defiFaitNiveau: Bool {
        progress.defis.contains(LocalProgress.cleJour(Date()) + "|" + level.id)
    }
    private var carteDefiNiveau: some View {
        Button { defiOuvert = true } label: {
            HStack(spacing: 14) {
                Text(defiFaitNiveau ? "🏆" : "🎯").font(.system(size: 28))
                    .frame(width: 50, height: 50).background(SitePalette.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(defiFaitNiveau ? "Défi réussi !" : "Défi du jour").font(.headline).foregroundStyle(.primary)
                    Text(defiFaitNiveau ? "Le problème du jour est résolu — à demain !" : "Un problème spécial du jour, hors du site — le même pour tout le monde").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 2)
                Image(systemName: defiFaitNiveau ? "checkmark.seal.fill" : "target").font(.headline).foregroundStyle(SitePalette.orange)
            }.padding(16).modifier(SiteCard())
        }.buttonStyle(.plain)
        .accessibilityIdentifier("level.defi")
    }
    // Le tirage reste dans le niveau : chapitres ordinaires (hors « Mes automatismes »),
    // notions avec exercices, hors questions flash.
    private func tirerSurprise() {
        for chapter in cartesChapitres.shuffled() {
            let fichiers = files(for: chapter)
            guard !fichiers.isEmpty else { continue }
            for topic in chapter.sousParties.filter({ !estNotionAuto($0.label) }).shuffled() {
                guard fichiers.contains(where: { $0.sousParties.contains { $0.label == topic.label } }) else { continue }
                surprise = SurpriseCible(label: topic.label, files: fichiers)
                return
            }
        }
    }
    private var bandeauEntree: some View {
        HStack(spacing: 14) {
            Text("🎒").font(.system(size: 30))
                .frame(width: 52, height: 52).background(SitePalette.indigo.opacity(0.14), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text("Mes automatismes de \(level.name)").font(.headline).foregroundStyle(.primary)
                Text("Pour chaque chapitre : ce que je dois maîtriser et ce que je consolide cette année · questions flash").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 2)
            Text("C’est parti →").font(.subheadline.bold()).foregroundStyle(SitePalette.indigo)
        }.padding(17).modifier(SiteCard())
    }
    private func files(for chapter: Chapter) -> [ExerciseFile] {
        exerciseFiles.filter { $0.niveau == chapter.niveau && canonicalChapter($0.chapitre) == canonicalChapter(chapter.chapitre) }
    }
    private func computeStats() {
        var result: [String: NotionCounts] = [:]
        for chapter in chapters where !estChapitreEntree(chapter.chapitre) {
            var total = NotionCounts()
            for topic in chapter.sousParties {
                let counts = notionCounts(topic: topic.label, files: files(for: chapter), progress: progress)
                total.available += counts.available; total.solved += counts.solved; total.attempted += counts.attempted
            }
            result[chapter.id] = total
        }
        stats = result
    }
    private var videoTotal: Int { chapters.flatMap(\.sousParties).flatMap(\.videos).filter { youtubeID($0) != nil }.count }
    // 🏁 Pourcentage de réussite du niveau, d'après la progression de l'appareil.
    private var pourcentNiveau: Int {
        let totals = stats.values.reduce(into: NotionCounts()) { t, c in t.available += c.available; t.solved += c.solved }
        guard totals.available > 0 else { return 0 }
        return Int((Double(totals.solved) / Double(totals.available) * 100).rounded())
    }
    // Comme le site : le total d'exercices du niveau vient des fichiers publiés,
    // sans les fichiers « Remédiation ».
    private var exerciseTotal: Int? {
        exerciseFiles.filter { $0.niveau == level.id && !estRemediation($0.chapitre) }.reduce(0) { $0 + $1.nb }
    }
    private var levelHero: some View {
        let college = ["6e", "5e", "4e", "3e"].contains(level.id)
        let heroTint = college ? Color(red: 109/255, green: 40/255, blue: 217/255) : Color(red: 217/255, green: 119/255, blue: 6/255)
        return ZStack(alignment: .bottomTrailing) {
            LinearGradient(colors: [heroTint, heroTint.opacity(0.72)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: level.symbol).font(.system(size: 110, weight: .bold)).foregroundStyle(.white.opacity(0.15))
                .padding(.trailing, 12).padding(.bottom, -12).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label(college ? "COLLÈGE" : "LYCÉE", systemImage: "graduationcap.fill")
                        .font(.caption.bold()).foregroundStyle(Color.white.opacity(0.9))
                    Spacer()
                    Text("\(chapters.count) chapitre\(chapters.count > 1 ? "s" : "")").font(.caption.bold())
                        .padding(.horizontal, 11).padding(.vertical, 6).background(Color.white.opacity(0.2), in: Capsule()).foregroundStyle(.white)
                }
                Text("Maths en \(level.name)").font(.system(.largeTitle, design: .rounded).weight(.heavy)).foregroundStyle(.white)
                Text("Choisis un chapitre et avance à ton rythme.").font(.subheadline).foregroundStyle(Color.white.opacity(0.92))
                HStack(spacing: 10) {
                    Label("\(chapters.flatMap(\.sousParties).count) notions", systemImage: "text.book.closed")
                    Text("•")
                    Label("\(videoTotal) vidéo\(videoTotal > 1 ? "s" : "")", systemImage: "play.rectangle")
                    if let exerciseTotal {
                        Text("•")
                        Label("\(exerciseTotal) exercices", systemImage: "pencil")
                    }
                }.font(.caption.weight(.semibold)).foregroundStyle(Color.white.opacity(0.9)).padding(.top, 2)
                if pourcentNiveau > 0 {
                    Text("🏁 \(pourcentNiveau) % de réussite").font(.caption.bold())
                        .padding(.horizontal, 11).padding(.vertical, 6).background(Color.white.opacity(0.2), in: Capsule()).foregroundStyle(.white)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(22)
        }.clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(SitePalette.indigo)
            TextField("Rechercher dans les chapitres", text: $search).autocorrectionDisabled()
            if !search.isEmpty { Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.accessibilityLabel("Effacer la recherche") }
        }.padding(15).modifier(SiteCard())
    }
    private func filterButton(_ title: String, section: String?, count: Int) -> some View {
        let selected = selectedSection == section
        return Button { selectedSection = section } label: {
            HStack(spacing: 6) { Text(title); Text("\(count)").opacity(0.75) }
                .font(.subheadline.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 10)
                .foregroundStyle(selected ? Color(uiColor: .systemBackground) : SitePalette.indigo)
                .background(selected ? SitePalette.indigo : SitePalette.card, in: Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct ChapterCard: View {
    let chapter: Chapter
    var totals: NotionCounts?
    private var parts: (code: String?, title: String) { chapterParts(chapter.chapitre) }
    private var tint: Color { chapterTint(chapter.section, chapter.chapitre) }
    private var videoCount: Int { chapter.sousParties.flatMap(\.videos).filter { youtubeID($0) != nil }.count }
    private var status: String { totals?.status ?? "" }
    private var percent: Int { totals.map { Int(($0.percent * 100).rounded()) } ?? 0 }
    private var actionLabel: String {
        switch status { case "Terminé": return "Revoir →"; case "En cours": return "Continuer →"; default: return "Commencer →" }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 4) {
                    Image(systemName: chapterIcon(chapter.section)).font(.headline)
                    if let code = parts.code { Text(code).font(.caption2.bold()) }
                }.foregroundStyle(tint).frame(width: 48, height: 52).background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 4) {
                    Text(parts.title).font(.headline).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
                    Text(chapter.section).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if status == "Terminé" {
                    Label("Terminé", systemImage: "checkmark.circle.fill").font(.caption.bold()).foregroundStyle(.green)
                } else if status == "En cours" {
                    Label("En cours", systemImage: "circle.lefthalf.filled").font(.caption.bold()).foregroundStyle(tint)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(chapter.sousParties.prefix(3).enumerated()), id: \.offset) { _, topic in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("–").font(.subheadline).foregroundStyle(tint.opacity(0.75))
                        Text(topic.label).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                if chapter.sousParties.count > 3 {
                    Text("+ \(chapter.sousParties.count - 3) autres notions").font(.caption.weight(.medium)).foregroundStyle(tint).padding(.leading, 13)
                }
            }
            Rectangle().fill(tint.opacity(0.12)).frame(height: 1)
            HStack(spacing: 10) {
                if let totals, totals.available > 0 {
                    Label("\(totals.available) exercice\(totals.available > 1 ? "s" : "")", systemImage: "pencil").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    if percent > 0 {
                        Text("•").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        Text("\(percent) %").font(.caption.weight(.bold)).foregroundStyle(tint)
                    }
                } else {
                    Label("\(chapter.sousParties.count) notions", systemImage: "text.book.closed").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
                if videoCount > 0 {
                    Text("•").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    Label("\(videoCount) vidéo\(videoCount > 1 ? "s" : "")", systemImage: "play.rectangle").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Text(actionLabel).font(.subheadline.bold()).foregroundStyle(SitePalette.indigo)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(18).modifier(SiteCard())
    }
}

struct ChapterView: View {
    @EnvironmentObject private var progress: LocalProgress
    @EnvironmentObject private var appearance: AppearanceController
    @ObservedObject private var store = CatalogStore.shared
    let chapter: Chapter
    let exerciseFiles: [ExerciseFile]
    var levelChapters: [Chapter] = []
    @State private var notionStats: [String: NotionCounts] = [:]
    @State private var statsLoaded = false
    // ⚡ Automatismes : nombre d'automatismes par notion, réserve de questions flash du chapitre
    // et index pour la recherche d'automatisme (chapitre « Mes automatismes »).
    @State private var nbAuto: [String: Int] = [:]
    @State private var poolFlash: [ExerciseRecord] = []
    @State private var poolMarathon: [ExerciseRecord] = []
    @State private var indexAuto: [GroupeAutomatisme] = []
    @State private var rechercheAuto = ""
    private var estEntree: Bool { estChapitreEntree(chapter.chapitre) }
    private var notionsVisibles: [Topic] {
        let sps = chapter.sousParties.filter { !estNotionAuto($0.label) }
        guard estEntree else { return sps }
        return sps.enumerated().sorted { a, b in
            let ra = rangAutoNotion(a.element.label), rb = rangAutoNotion(b.element.label)
            return ra < rb || (ra == rb && a.offset < b.offset)
        }.map { $0.element }
    }
    private var chapitreAutomatismes: (chapitre: Chapter, notion: Topic)? {
        guard !estEntree, let entree = levelChapters.first(where: { estChapitreEntree($0.chapitre) }),
              let notion = entree.sousParties.first(where: { canonicalChapter($0.label) == canonicalChapter(chapter.chapitre) }) else { return nil }
        return (entree, notion)
    }
    private var resultatsRecherche: [GroupeAutomatisme] {
        let mots = rechercheAuto.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
            .components(separatedBy: CharacterSet(charactersIn: " -,.;;:!'()«»\"?").union(.whitespacesAndNewlines))
            .filter { !$0.isEmpty && ($0.count > 1 || $0.range(of: "[0-9]", options: .regularExpression) != nil) }
        guard !mots.isEmpty else { return [] }
        return indexAuto.filter { g in
            let cible = (g.titre + " " + g.notion).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
            return mots.allSatisfy { cible.contains($0) }
        }
    }
    private var matchingFiles: [ExerciseFile] {
        exerciseFiles.filter { $0.niveau == chapter.niveau && canonicalChapter($0.chapitre) == canonicalChapter(chapter.chapitre) }
    }
    private var documentsDuChapitre: [DocumentEntry] {
        store.documents.filter { $0.niveau == chapter.niveau && canonicalChapter($0.chapitre) == canonicalChapter(chapter.chapitre) }
    }
    private var parts: (code: String?, title: String) { chapterParts(chapter.chapitre) }
    private var tint: Color { chapterTint(chapter.section, chapter.chapitre) }
    private var chapterTotals: NotionCounts {
        notionStats.values.reduce(into: NotionCounts()) { total, counts in
            total.available += counts.available; total.solved += counts.solved; total.attempted += counts.attempted
        }
    }
    private var positionLine: String? {
        guard let index = levelChapters.firstIndex(where: { $0.id == chapter.id }) else { return nil }
        return "Chapitre \(index + 1) sur \(levelChapters.count)"
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(levelName(chapter.niveau).uppercased()).font(.caption.bold()).tracking(1)
                        Spacer()
                        if let code = parts.code { Text(code).font(.caption.bold()).padding(.horizontal, 11).padding(.vertical, 6).background(Color.white.opacity(0.18), in: Capsule()) }
                    }.foregroundStyle(Color.white.opacity(0.9))
                    Text(parts.title).font(.system(.largeTitle, design: .rounded).weight(.heavy)).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
                    Text(chapter.section + (positionLine.map { "  ·  " + $0 } ?? "")).font(.subheadline).foregroundStyle(Color.white.opacity(0.85))
                    Label("\(notionsVisibles.count) notions à découvrir", systemImage: "text.book.closed")
                        .font(.caption.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 8).background(Color.white.opacity(0.16), in: Capsule())
                }.frame(maxWidth: .infinity, alignment: .leading).padding(22)
                    .background(SitePalette.heroGradient(), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                    .modifier(HeroDecor())
                progressCard
                if estEntree { rechercheAutomatismes }
                if !documentsDuChapitre.isEmpty {
                    HStack { Text("Les documents").font(.title3.bold()); Spacer(); SiteBadge(title: "\(documentsDuChapitre.count) document\(documentsDuChapitre.count > 1 ? "s" : "")", icon: "doc.text") }
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(documentsDuChapitre) { doc in
                            HStack(spacing: 12) {
                                Image(systemName: (doc.categorie ?? "").lowercased().contains("exerc") ? "pencil.and.list.clipboard" : "doc.text.fill")
                                    .font(.headline).foregroundStyle(tint)
                                    .frame(width: 40, height: 40).background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(doc.nom).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                    Text((doc.categorie ?? "Document") + " · sur le site, avec un compte").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary)
                            }.padding(.vertical, 2)
                        }
                    }.padding(17).modifier(SiteCard())
                }
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Les notions du chapitre").font(.title3.bold())
                        Text("Choisis par où commencer").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("\(notionsVisibles.count)").font(.caption.bold()).foregroundStyle(tint).padding(9).background(tint.opacity(0.12), in: Circle())
                }.padding(.horizontal, 3)
                ForEach(Array(notionsVisibles.enumerated()), id: \.offset) { index, topic in
                    VStack(alignment: .leading, spacing: 14) {
                        NavigationLink {
                            TopicExerciseView(topic: topic.label, files: matchingFiles, videos: topic.videos.compactMap { youtubeID($0) }, liens: lireLiens(topic.lien), niveauID: chapter.niveau, estEntree: estEntree, tousLesFichiers: exerciseFiles)
                        } label: {
                            HStack(alignment: .center, spacing: 14) {
                                Text("\(index + 1)").font(.headline.bold()).foregroundStyle(Color(uiColor: .systemBackground))
                                    .frame(width: 42, height: 42).background(LinearGradient(colors: [tint, tint.opacity(0.72)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                                    .shadow(color: tint.opacity(0.35), radius: 6, y: 3)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(topic.label).font(.headline).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
                                    let videosNotion = topic.videos.compactMap { youtubeID($0) }
                                    let vuesNotion = videosNotion.filter { progress.videosVues.contains($0) }.count
                                    if estEntree, let groupes = nbAuto[topic.label], groupes > 0 {
                                        HStack(spacing: 6) {
                                            if let counts = notionStats[topic.label], counts.available > 0 {
                                                if counts.solved == counts.available { Text("🏆").font(.caption) }
                                                else if counts.solved > 0 { Text("🏃").font(.caption) }
                                                else if counts.attempted > 0 { Text("🌱").font(.caption) }
                                            }
                                            Text("✎ \(groupes) automatisme\(groupes > 1 ? "s" : "")").font(.caption).foregroundStyle(.secondary)
                                            if let counts = notionStats[topic.label], counts.finished, counts.available > 0 {
                                                Label("Tout réussi", systemImage: "checkmark.circle.fill").font(.caption.bold()).foregroundStyle(.green)
                                            }
                                        }
                                    } else if let counts = notionStats[topic.label], counts.available > 0 {
                                        HStack(spacing: 6) {
                                            if counts.solved == counts.available {
                                                Text("🏆").font(.caption)
                                            } else if counts.solved > 0 {
                                                Text("🏃").font(.caption)
                                            } else if counts.attempted > 0 {
                                                Text("🌱").font(.caption)
                                            }
                                            if videosNotion.count > vuesNotion {
                                                Label(videosNotion.count == 1 ? "1 vidéo" : "\(videosNotion.count) vidéos", systemImage: "play.rectangle.fill").font(.caption).foregroundStyle(Color(red: 0.85, green: 0.22, blue: 0.27))
                                            }
                                            Text("✎ \(counts.available) exercice\(counts.available > 1 ? "s" : "")").font(.caption).foregroundStyle(.secondary)
                                            if counts.finished {
                                                Label("Notion terminée", systemImage: "checkmark.circle.fill").font(.caption.bold()).foregroundStyle(.green)
                                            } else if counts.solved > 0 {
                                                Text("✓ \(counts.solved) réussi\(counts.solved > 1 ? "s" : "")").font(.caption).foregroundStyle(.secondary)
                                            }
                                        }
                                    } else if !videosNotion.isEmpty {
                                        Label(vuesNotion == videosNotion.count ? "Vidéos visionnées ✓" : (videosNotion.count == 1 ? "1 vidéo à regarder" : "\(videosNotion.count) vidéos à regarder"), systemImage: "play.rectangle.fill").font(.caption).foregroundStyle(vuesNotion == videosNotion.count ? Color.green : Color(red: 0.85, green: 0.22, blue: 0.27))
                                    } else {
                                        Text("Explorer cette notion").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer(minLength: 2)
                                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(tint)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }.padding(17).modifier(SiteCard())
                }
                if let cible = chapitreAutomatismes { NavigationLink { lienVersAutomatismes(cible) } label: { carteAutomatismes }.buttonStyle(.plain) }
                if !estEntree && !poolFlash.isEmpty { NavigationLink { FlashSeriesView(titre: parts.title, pool: poolFlash) } label: { carteFlash }.buttonStyle(.plain) }
                if !estEntree && poolMarathon.count >= 3 { NavigationLink { MarathonView(titre: parts.title, pool: poolMarathon) } label: { carteMarathon }.buttonStyle(.plain) }
                navigationChapitresVoisins
            }.frame(maxWidth: 760).padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 32)
        }.scrollIndicators(.hidden).background(SiteBackground()).navigationTitle(parts.title).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { progress.toggleFavorite(chapter.id) } label: {
                    Image(systemName: progress.favorites.contains(chapter.id) ? "bookmark.fill" : "bookmark")
                }
                .accessibilityLabel(progress.favorites.contains(chapter.id) ? "Retirer des favoris" : "Ajouter aux favoris")
                .accessibilityIdentifier("chapter.favorite")
            }
        }
        .onAppear { progress.visit(chapterID: chapter.id) }
        .task { loadStats() }
    }
    private func loadStats() {
        for topic in notionsVisibles where notionStats[topic.label] == nil {
            notionStats[topic.label] = notionCounts(topic: topic.label, files: matchingFiles, progress: progress)
        }
        // Un seul décodage des fichiers du chapitre : automatismes par notion,
        // réserve de questions flash, index de recherche.
        var vusGroupes: [String: Set<String>] = [:]
        var vusIndex: [String: Int] = [:]
        var flash: [ExerciseRecord] = []
        var marathon: [ExerciseRecord] = []
        var vusEnonce: Set<String> = []
        for file in matchingFiles {
            guard let doc = CatalogStore.shared.decodedExercise(file.fichier) else { continue }
            let keyCounts = Dictionary(doc.exercices.map { (exerciseKey($0), 1) }, uniquingKeysWith: +)
            for (index, original) in doc.exercices.enumerated() {
                if estEntree {
                    guard original.palier != "C", original.palier != "R", !estNotionAuto(original.sousPartie) else { continue }
                    let palierTexte = original.palier ?? "1"
                    let palier = (palierTexte == "1" || palierTexte.isEmpty) ? 1 : (Int(palierTexte) ?? 1)
                    let titre = titreAuto(original)
                    vusGroupes[original.sousPartie, default: []].insert("\(palier)|\(titre)")
                    let cleIndex = "\(original.sousPartie)|\(palier)|\(titre)"
                    if vusIndex[cleIndex] == nil {
                        vusIndex[cleIndex] = indexAuto.count
                        indexAuto.append(GroupeAutomatisme(notion: original.sousPartie, palier: palier, titre: titre, records: []))
                    }
                    let key = exerciseKey(original)
                    let identity = keyCounts[key, default: 0] > 1 ? "\(key)-\(index)" : key
                    indexAuto[vusIndex[cleIndex]!].records.append(ExerciseRecord(exercise: original, source: file.fichier, identity: identity, alternatives: []))
                } else if !estNotionAuto(original.sousPartie) {
                    // Marathon : exercices jouables des paliers 1-2-3 du chapitre.
                    let palierTexte = original.palier ?? "1"
                    let palier = (palierTexte == "1" || palierTexte.isEmpty) ? 1 : (Int(palierTexte) ?? 1)
                    if (1...3).contains(palier), supportedExercise(original) {
                        let key = exerciseKey(original)
                        let identity = keyCounts[key, default: 0] > 1 ? "\(key)-\(index)" : key
                        marathon.append(ExerciseRecord(exercise: original, source: file.fichier, identity: identity, alternatives: []))
                    }
                } else if estNotionAuto(original.sousPartie), !vusEnonce.contains(original.enonce) {
                    vusEnonce.insert(original.enonce)
                    var alternatives: [Exercise] = []
                    if let variantData = CatalogStore.shared.variantData(file.fichier),
                       let parsed = try? JSONDecoder().decode([String: [ExerciseVariant]].self, from: variantData),
                       let liste = parsed[String(index)] { alternatives = liste.map { original.applying($0) } }
                    let key = exerciseKey(original)
                    let identity = keyCounts[key, default: 0] > 1 ? "\(key)-\(index)" : key
                    flash.append(ExerciseRecord(exercise: original, source: file.fichier, identity: identity, alternatives: alternatives))
                }
            }
        }
        if estEntree {
            nbAuto = vusGroupes.mapValues(\.count)
            poolFlash = []
            poolMarathon = []
        } else {
            poolFlash = flash
            poolMarathon = marathon
        }
        statsLoaded = true
    }
    // ⬅️➡️ Les chapitres voisins, pour avancer dans le niveau sans revenir en arrière.
    @ViewBuilder private var navigationChapitresVoisins: some View {
        if let rang = levelChapters.firstIndex(where: { $0.id == chapter.id }) {
            HStack(spacing: 12) {
                if rang > 0 {
                    NavigationLink { ChapterView(chapter: levelChapters[rang - 1], exerciseFiles: exerciseFiles, levelChapters: levelChapters) } label: {
                        HStack { Image(systemName: "chevron.left").font(.footnote.bold()); Text("Précédent").font(.subheadline.bold()) }
                            .foregroundStyle(SitePalette.indigo).frame(maxWidth: .infinity).padding(13)
                            .background(SitePalette.indigo.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }.buttonStyle(.plain)
                }
                if rang + 1 < levelChapters.count {
                    NavigationLink { ChapterView(chapter: levelChapters[rang + 1], exerciseFiles: exerciseFiles, levelChapters: levelChapters) } label: {
                        HStack { Text("Suivant").font(.subheadline.bold()); Image(systemName: "chevron.right").font(.footnote.bold()) }
                            .foregroundStyle(.white).frame(maxWidth: .infinity).padding(13)
                            .background(SitePalette.heroGradient(), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }.buttonStyle(.plain)
                }
            }
        }
    }
    private func fichiersDuChapitre(_ c: Chapter) -> [ExerciseFile] {
        exerciseFiles.filter { $0.niveau == c.niveau && canonicalChapter($0.chapitre) == canonicalChapter(c.chapitre) }
    }
    private func lienVersAutomatismes(_ cible: (chapitre: Chapter, notion: Topic)) -> TopicExerciseView {
        TopicExerciseView(topic: cible.notion.label, files: fichiersDuChapitre(cible.chapitre), videos: [], liens: [],
                          niveauID: chapter.niveau, estEntree: true, tousLesFichiers: exerciseFiles)
    }
    // ⚡ Carte « Questions flash du chapitre », comme sur le site : une série de 5, nouvelle à chaque fois.
    private var carteFlash: some View {
        HStack(spacing: 14) {
            Text("⚡").font(.system(size: 30))
                .frame(width: 54, height: 54).background(Color(red: 0.98, green: 0.75, blue: 0.15).opacity(0.25), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text("Questions flash du chapitre").font(.headline).foregroundStyle(.primary)
                Text("5 questions rapides mélangées sur tout le chapitre, pour réviser en 2 minutes.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Text("Nouvelle série à chaque fois").font(.caption2.weight(.semibold)).foregroundStyle(Color(red: 0.72, green: 0.44, blue: 0.02))
            }
            Spacer(minLength: 2)
            Text("Lancer une série →").font(.subheadline.bold()).foregroundStyle(Color(red: 0.72, green: 0.44, blue: 0.02))
        }.padding(17).modifier(SiteCard())
    }
    // 🏁 Carte « Marathon du chapitre ».
    private var carteMarathon: some View {
        HStack(spacing: 14) {
            Text("🏁").font(.system(size: 30))
                .frame(width: 54, height: 54).background(Color(red: 0.72, green: 0.44, blue: 0.02).opacity(0.14), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text("Marathon du chapitre").font(.headline).foregroundStyle(.primary)
                Text("10 exercices mélangés sur tout le chapitre : jusqu'au bout du parcours !").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 2)
            Text("C’est parti →").font(.subheadline.bold()).foregroundStyle(Color(red: 0.72, green: 0.44, blue: 0.02))
        }.padding(17).modifier(SiteCard())
    }
    // ⚡ Carte « Mes automatismes du chapitre », comme sur le site.
    private var carteAutomatismes: some View {
        HStack(spacing: 14) {
            Text("⚡").font(.system(size: 30))
                .frame(width: 54, height: 54).background(SitePalette.indigo.opacity(0.14), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text("Mes automatismes du chapitre").font(.headline).foregroundStyle(.primary)
                Text("Les réflexes à avoir sur ce chapitre : ce que tu dois déjà savoir, le programme de l’année et ce qu’il faut maîtriser pour l’an prochain.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 2)
            Text("Voir mes automatismes →").font(.subheadline.bold()).foregroundStyle(SitePalette.indigo)
        }.padding(17).modifier(SiteCard())
    }
    // 🔎 Recherche d'automatisme dans « Mes automatismes » (tous les mots, sans accents ni majuscules).
    private var rechercheAutomatismes: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Trouver un automatisme", systemImage: "magnifyingglass").font(.headline).foregroundStyle(SitePalette.indigo)
            TextField("Fraction, Pythagore, pourcentage…", text: $rechercheAuto)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if !rechercheAuto.isEmpty {
                let resultats = resultatsRecherche
                if resultats.isEmpty {
                    Text("Aucun automatisme ne contient ce mot. Essaie un autre mot.").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(Array(resultats.prefix(30).enumerated()), id: \.offset) { _, g in
                        NavigationLink {
                            AutomatismDrillView(titre: g.titre, palier: g.palier, niveauID: chapter.niveau, groupe: g.records, tousLesFichiers: exerciseFiles)
                        } label: {
                            HStack(spacing: 12) {
                                Text(colonnesAutomatismes(chapter.niveau).first { $0.palier == g.palier }?.icone ?? "⚡").font(.headline)
                                    .frame(width: 40, height: 40).background(SitePalette.indigo.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(titreAutomatismeAffiche(g.titre)).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                    Text("\(g.notion) · \(colonnesAutomatismes(chapter.niveau).first { $0.palier == g.palier }?.nom ?? "")").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(SitePalette.indigo)
                            }.padding(14).modifier(SiteCard())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }.padding(17).modifier(SiteCard())
    }
    // "Ma progression dans ce chapitre", comme sur le site.
    @ViewBuilder private var progressCard: some View {
        let totals = chapterTotals
        if totals.available > 0 {
            let percent = Int((totals.percent * 100).rounded())
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Ma progression dans ce chapitre").font(.headline)
                    Spacer()
                    Text("\(percent) %").font(.title2.bold()).foregroundStyle(tint).monospacedDigit()
                }
                ProgressView(value: totals.percent).tint(tint)
                HStack(spacing: 14) {
                    Label("\(totals.solved)/\(totals.available) exercices réussis", systemImage: "pencil")
                    let finished = notionStats.values.filter(\.finished).count
                    Label("\(finished)/\(chapter.sousParties.count) notions terminées", systemImage: "checkmark.circle")
                }.font(.caption).foregroundStyle(.secondary)
                Text("Ta progression reste sur cet appareil.").font(.caption2).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(18).modifier(SiteCard())
        }
    }
}

// Accept only standard YouTube hosts and IDs, never arbitrary HTML.
func youtubeID(_ string: String) -> String? {
    // Comme le site : retrouve l'identifiant dans presque n'importe quel lien vidéo,
    // même mal formé (youtu.be, watch?v=, /embed/, /v/, sans protocole…).
    let ns = string as NSString
    guard let regex = try? NSRegularExpression(pattern: "(?:youtu\\.be/|[?&]v=|/embed/|/v/)([A-Za-z0-9_-]{11})"),
          let match = regex.firstMatch(in: string, range: NSRange(location: 0, length: ns.length)),
          match.range(at: 1).location != NSNotFound else { return nil }
    return ns.substring(with: match.range(at: 1))
}

struct VideoPlayerView: View {
    @EnvironmentObject private var appearance: AppearanceController
    @EnvironmentObject private var progress: LocalProgress
    let videoID: String
    @State private var lire = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SheetHero(title: "La vidéo", subtitle: "Une explication à regarder à ton rythme.", icon: "play.rectangle.fill")
                VStack(alignment: .leading, spacing: 12) {
                    if lire {
                        YouTubePlayer(videoID: videoID).frame(minHeight: 200).aspectRatio(16/9, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 14))
                    } else {
                        Button { lire = true; progress.marquerVideoVue(videoID) } label: {
                            ZStack {
                                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.black.opacity(0.88)).aspectRatio(16/9, contentMode: .fit)
                                VStack(spacing: 12) {
                                    Image(systemName: "play.circle.fill").font(.system(size: 54)).foregroundStyle(.white)
                                    Text("Lire la vidéo (connexion YouTube)").font(.subheadline.bold()).foregroundStyle(.white)
                                }
                            }
                        }.buttonStyle(.plain).accessibilityLabel("Lire la vidéo")
                    }
                    Link(destination: URL(string: "https://www.youtube.com/watch?v=\(videoID)")!) {
                        Label("Ouvrir dans YouTube", systemImage: "arrow.up.right.square")
                            .font(.subheadline.bold()).frame(maxWidth: .infinity).padding(.vertical, 11)
                            .background(SitePalette.indigo.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }.buttonStyle(.plain)
                    Label("Lecteur YouTube officiel. Les vues sont comptabilisées selon les règles de YouTube.", systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(.secondary)
                }.padding(14).modifier(SiteCard())
            }.frame(maxWidth: 700).padding(16)
        }.scrollIndicators(.hidden).background(SiteBackground()).navigationTitle("Vidéo").navigationBarTitleDisplayMode(.inline)
    }
}

struct YouTubePlayer: UIViewRepresentable {
    let videoID: String
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = .all
        let web = WKWebView(frame: .zero, configuration: config)
        web.scrollView.isScrollEnabled = false
        return web
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var loadedID: String? }
    func updateUIView(_ view: WKWebView, context: Context) {
        guard context.coordinator.loadedID != videoID else { return }
        context.coordinator.loadedID = videoID
        // ID is restricted to YouTube's 11-character alphabet by youtubeID(_:).
        let html = """
        <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1"></head>
        <body style="margin:0;background:#000"><iframe title="Vidéo YouTube" width="100%" height="100%" style="position:absolute;inset:0;border:0" src="https://www.youtube-nocookie.com/embed/\(videoID)?playsinline=1" allow="encrypted-media; picture-in-picture; fullscreen" allowfullscreen></iframe></body></html>
        """
        let appID = (Bundle.main.bundleIdentifier ?? "fr.lequartheuremaths.app").lowercased()
        view.loadHTMLString(html, baseURL: URL(string: "https://\(appID)/"))
    }
}

// Pour éviter une correction erronée, seuls les formats de données compris intégralement sont proposés.
func plainNumber(_ input: String) -> Double? {
    let clean = input.replacingOccurrences(of: "[\\s\\u00A0\\u202F()%€]", with: "", options: .regularExpression)
        .replacingOccurrences(of: "°C?$", with: "", options: .regularExpression)
        .replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "–", with: "-")
        .replacingOccurrences(of: ",", with: ".")
    guard clean.range(of: "^[+-]?[0-9]+(\\.[0-9]+)?$", options: .regularExpression) != nil else { return nil }
    return Double(clean)
}
func fractionParts(_ input: String) -> (Int64, Int64)? {
    let raw = input.replacingOccurrences(of: "−", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
    let pieces = raw.components(separatedBy: "/").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    guard pieces.count == 2,
          pieces.allSatisfy({ $0.range(of: "^[+-]?[0-9]{1,10}$", options: .regularExpression) != nil }),
          let n = Int64(pieces[0]), let d = Int64(pieces[1]),
          abs(n) <= 1_000_000_000, abs(d) <= 1_000_000_000, d != 0 else { return nil }
    return (n, d)
}
func fractionAnswer(_ raw: String) -> String? {
    let parts = raw.components(separatedBy: ":")
    guard parts.count == 2, parts[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "f", fractionParts(parts[1]) != nil else { return nil }
    return parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
}
struct CompletionField { let index: Int; let answer: String; let choices: [String]; let fraction: Bool }
struct CompletionPiece { let text: String; let field: CompletionField? }
func completionPieces(_ body: String) -> [CompletionPiece]? {
    guard !body.contains("|") else { return nil }
    // Crochets littéraux \[..\] neutralisés comme sur le site avant de repérer les cas [..].
    let protégé = protegerMath(body)
    // Comme le site : un cas va du [ au ] suivant, sans autre crochet dans le contenu.
    let regex = try! NSRegularExpression(pattern: "\\[([^\\]]+)\\]")
    let whole = protégé as NSString
    let matches = regex.matches(in: protégé, range: NSRange(location: 0, length: whole.length))
    guard !matches.isEmpty else { return nil }
    var pieces: [CompletionPiece] = []; var offset = 0; var fieldIndex = 0
    for match in matches {
        let brut = whole.substring(with: NSRange(location: offset, length: match.range.location - offset))
        if brut.contains("[") || brut.contains("]") { return nil }
        let prefix = deprotegerMath(brut)
        if !prefix.isEmpty { pieces.append(CompletionPiece(text: prefix, field: nil)) }
        let raw = deprotegerMath(whole.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines))
        var choiceValues: [String] = []; var answer = raw; var isFraction = false
        if let fraction = fractionAnswer(raw) { answer = fraction; isFraction = true }
        else if raw.contains(";") {
            let parts = raw.components(separatedBy: ";").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            let marked = parts.filter { $0.hasPrefix("*") }
            guard marked.count == 1, parts.allSatisfy({ !$0.isEmpty }) else { return nil }
            answer = String(marked[0].dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
            choiceValues = parts.map { ($0.hasPrefix("*") ? String($0.dropFirst()) : $0).trimmingCharacters(in: .whitespacesAndNewlines) }
            guard !answer.isEmpty, !choiceValues.contains(""), Set(choiceValues).count == choiceValues.count else { return nil }
        }
        pieces.append(CompletionPiece(text: "", field: CompletionField(index: fieldIndex, answer: answer, choices: choiceValues, fraction: isFraction)))
        fieldIndex += 1; offset = match.range.location + match.range.length
    }
    let brutTail = whole.substring(from: offset)
    guard !brutTail.contains("[") && !brutTail.contains("]") else { return nil }
    let tail = deprotegerMath(brutTail)
    if !tail.isEmpty { pieces.append(CompletionPiece(text: tail, field: nil)) }
    return pieces
}
func completionEqual(_ actual: String, _ expected: String, fraction: Bool = false) -> Bool {
    if fraction {
        guard let (n, d) = fractionParts(actual), let (en, ed) = fractionParts(expected) else { return false }
        return abs(n) == abs(en) && n * ed == en * d
    }
    if let expectedNumber = plainNumber(expected) { return plainNumber(actual).map { abs($0 - expectedNumber) <= 1e-9 } ?? false }
    return actual.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR")) == expected.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
}
// Comme sur le site : tout le contenu est affiché. Les exercices dont la saisie
// n'a pas de sens sur l'écran (figures à tracer, console Python) restent lisibles
// en consultation dans la page de la notion.
func supportedExercise(_ e: Exercise) -> Bool {
    guard e.figure.isEmpty else { return false }
    if !e.image.isEmpty && courseImage(e.image) == nil && remoteImageURL(e.image) == nil { return false }
    let fields = [e.enonce, e.reponse, e.choix, e.aide, e.correction]
    guard !fields.contains(where: { $0.contains("[image]") }) else { return false }
    let kind = e.type.lowercased()
    if kind == "completer" { return completionPieces(e.choix) != nil }
    if kind != "ordre" && kind != "associer" && fields.contains(where: { $0.contains("[") }) { return false }
    let choices = e.choix.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    let answers = e.reponse.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    switch kind {
    case "ordre": return choices.count >= 2 && Set(choices).count == choices.count && choices.allSatisfy { !$0.hasPrefix("~") }
    case "associer":
        let pairs = choices.map { $0.replacingOccurrences(of: "→", with: "->").components(separatedBy: "->").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } }
        return pairs.count >= 2 && pairs.allSatisfy { $0.count == 2 && !$0[0].isEmpty && !$0[1].isEmpty } && Set(pairs.map { $0[0] }).count == pairs.count && Set(pairs.map { $0[1] }).count == pairs.count
    case "qcm": return choices.count >= 2 && Set(choices).count == choices.count && choices.filter { $0 == e.reponse.trimmingCharacters(in: .whitespacesAndNewlines) }.count == 1
    case "qcm-multiple": return choices.count >= 2 && Set(choices).count == choices.count && !answers.isEmpty && Set(answers).count == answers.count && answers.allSatisfy { choices.contains($0) }
    case "vrai-faux": return !choices.isEmpty && choices.count == answers.count && answers.allSatisfy { ["V", "F"].contains(String($0.uppercased().prefix(1))) }
    case "nombre": return plainNumber(e.reponse) != nil && (e.tolerance.isEmpty || (plainNumber(e.tolerance) ?? -1) >= 0)
    case "expression", "factoriser": return e.choix.isEmpty && !e.reponse.isEmpty && (try? MathExpression.compile(e.reponse)) != nil
    case "erreur":
        let marquées = choices.filter { $0.hasPrefix("*") }
        guard let why = erreurWhyOptions(e.reponse), choices.count >= 2, marquées.count == 1, Set(choices).count == choices.count else { return false }
        return Set(why.options).count == why.options.count && why.options.count >= 2
    default: return false
    }
}

// « Pourquoi ? [*…; …] » : la deuxième question d'un exercice « trouve l'erreur ».
func erreurWhyOptions(_ reponse: String) -> (options: [String], answer: String)? {
    guard let start = reponse.firstIndex(of: "["), let end = reponse.firstIndex(of: "]"), start < end else { return nil }
    let content = reponse[reponse.index(after: start)..<end]
    let parts = content.components(separatedBy: ";").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    let marked = parts.filter { $0.hasPrefix("*") }
    guard marked.count == 1 else { return nil }
    let answer = String(marked[0].dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
    let options = parts.map { $0.hasPrefix("*") ? String($0.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines) : $0 }
    guard !answer.isEmpty, Set(options).count == options.count, options.count >= 2 else { return nil }
    return (options.map { deprotegerMath($0) }, deprotegerMath(answer))
}

func typeLabel(_ type: String) -> String {
    switch type.lowercased() {
    case "tracer": return "Tracer"
    case "placer": return "Placer"
    case "python": return "Python"
    case "quadrillage": return "Quadrillage"
    case "erreur": return "Trouve l’erreur"
    case "factoriser": return "Factoriser"
    case "expression": return "Expression"
    case "cours": return "Cours"
    default: return type.capitalized
    }
}

struct TopicExerciseView: View {
    @EnvironmentObject private var progress: LocalProgress
    @EnvironmentObject private var appearance: AppearanceController
    let topic: String
    let files: [ExerciseFile]
    var videos: [String] = []
    var liens: [SiteLink] = []
    // « Mes automatismes » : niveau pour les colonnes ✅🚀🎯 et fichiers pour retrouver le cours par Réf.
    var niveauID: String = ""
    var estEntree: Bool = false
    var tousLesFichiers: [ExerciseFile] = []
    @State private var exercises: [ExerciseRecord] = []
    @State private var courses: [ExerciseRecord] = []
    // « Mes automatismes » : exercices groupés par palier et par titre d'automatisme.
    @State private var groupesAuto: [GroupeAutomatisme] = []
    @State private var confettis = false
    @State private var confettisJoue = false
    @State private var loading = true
    @State private var message: String?
    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 10) {
                    Label("NOTION", systemImage: "book.closed.fill").font(.caption.bold()).tracking(1).foregroundStyle(Color.white.opacity(0.85))
                    Text(topic).font(.title.bold()).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
                    Text("Comprendre, puis s’entraîner à son rythme.").font(.subheadline).foregroundStyle(Color.white.opacity(0.85))
                }.frame(maxWidth: .infinity, alignment: .leading).padding(22)
                    .background(SitePalette.heroGradient(), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                    .modifier(HeroDecor())
                    .id("haut")
                if !videos.isEmpty {
                    HStack { Text("Les vidéos").font(.title3.bold()); Spacer(); SiteBadge(title: "\(videos.count) vidéo\(videos.count > 1 ? "s" : "")", icon: "play.rectangle") }
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(videos.enumerated()), id: \.offset) { index, videoID in
                            NavigationLink { VideoPlayerView(videoID: videoID) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "play.rectangle.fill").foregroundStyle(Color(red: 0.85, green: 0.22, blue: 0.27))
                                        .frame(width: 40, height: 40).background(Color(red: 0.85, green: 0.22, blue: 0.27).opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(videos.count == 1 ? "Regarder la vidéo" : "Regarder la vidéo \(index + 1)").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                        if progress.videosVues.contains(videoID) {
                                            Label("Visionnée", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.green)
                                        }
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(SitePalette.indigo)
                                }.padding(.vertical, 2)
                            }.buttonStyle(.plain)
                        }
                    }.padding(17).modifier(SiteCard())
                }
                if !liens.isEmpty {
                    HStack { Text("Pour aller plus loin").font(.title3.bold()); Spacer(); SiteBadge(title: "\(liens.count) lien\(liens.count > 1 ? "s" : "")", icon: "link") }
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(liens) { lien in
                            Button { ouvrirLien(lien.adresse) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: lien.interne ? "safari.fill" : "arrow.up.right.square.fill").foregroundStyle(SitePalette.indigo)
                                        .frame(width: 40, height: 40).background(SitePalette.indigo.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(lien.nom).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                        Text(lien.interne ? "Sur le site" : "Ouvre dans Safari").font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.secondary)
                                }.padding(.vertical, 2)
                            }.buttonStyle(.plain)
                        }
                    }.padding(17).modifier(SiteCard())
                }
                if loading {
                    ProgressView("Chargement des exercices…").frame(maxWidth: .infinity).padding(24).modifier(SiteCard())
                } else if let message {
                    Label(message, systemImage: "info.circle").font(.subheadline).frame(maxWidth: .infinity, alignment: .leading).padding(18).modifier(SiteCard())
                } else if files.isEmpty {
                    // Comme sur le site : sans fichier d'exercices, la notion montre ses vidéos
                    // ou annonce que la vidéo arrive bientôt.
                    if videos.isEmpty {
                        Label("La vidéo de cette notion arrive bientôt.", systemImage: "hourglass").font(.subheadline).frame(maxWidth: .infinity, alignment: .leading).padding(18).modifier(SiteCard())
                    }
                } else if estEntree {
                    // Comme le site : trois colonnes ✅ 🚀 🎯, un automatisme = une série de 5 questions.
                    let colonnes = colonnesAutomatismes(niveauID)
                    VStack(alignment: .leading, spacing: 14) {
                        HStack { Text("Les automatismes").font(.title3.bold()); Spacer(); SiteBadge(title: "\(groupesAuto.count) automatisme\(groupesAuto.count > 1 ? "s" : "")", icon: "bolt.fill") }
                        Text("Une série de 5 questions à chaque fois, avec des nombres qui changent : entraîne-toi jusqu'au réflexe.").font(.subheadline).foregroundStyle(.secondary)
                    }
                    if groupesAuto.isEmpty {
                        Label("Les automatismes de cette notion arrivent bientôt.", systemImage: "hourglass").font(.subheadline).frame(maxWidth: .infinity, alignment: .leading).padding(18).modifier(SiteCard())
                    }
                    ForEach(Array(colonnes.enumerated()), id: \.offset) { _, colonne in
                        let groupes = groupesAuto.filter { $0.palier == colonne.palier }
                        if !groupes.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack(spacing: 10) {
                                    Text(colonne.icone).font(.title3)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(colonne.nom).font(.headline)
                                        Text(colonne.petit).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text("\(groupes.count)").font(.caption.bold()).foregroundStyle(SitePalette.indigo).padding(8).background(SitePalette.indigo.opacity(0.12), in: Circle())
                                }
                                ForEach(Array(groupes.enumerated()), id: \.offset) { _, groupe in
                                    NavigationLink {
                                        AutomatismDrillView(titre: groupe.titre, palier: colonne.palier, niveauID: niveauID, groupe: groupe.records, tousLesFichiers: tousLesFichiers)
                                    } label: {
                                        HStack(spacing: 13) {
                                            Text(colonne.icone).font(.headline)
                                                .frame(width: 44, height: 44).background(SitePalette.indigo.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(titreAutomatismeAffiche(groupe.titre)).font(.headline).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
                                                Text("\(groupe.records.count) question\(groupe.records.count > 1 ? "s" : "") · série de 5 à chaque fois").font(.caption).foregroundStyle(.secondary)
                                            }
                                            Spacer()
                                            Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(SitePalette.indigo)
                                        }.padding(16).modifier(SiteCard())
                                    }.buttonStyle(.plain)
                                }
                            }.padding(17).modifier(SiteCard())
                        }
                    }
                    Label("Progression enregistrée sur cet appareil, sans synchronisation avec le site.", systemImage: "iphone")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button { withAnimation { proxy.scrollTo("haut", anchor: .top) } } label: {
                        Label("Revenir au début de la notion", systemImage: "arrow.up")
                            .font(.footnote.bold()).frame(maxWidth: .infinity).padding(11)
                            .background(SitePalette.indigo.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }.buttonStyle(.plain)
                } else {
                    let paliers: [(badge: String, titre: String, records: [ExerciseRecord])] = [
                        ("🌱", "Palier 1 · Je démarre", exercises.filter { $0.exercise.palier == "1" || $0.exercise.palier == nil || $0.exercise.palier == "" }),
                        ("🏃", "Palier 2 · Je progresse", exercises.filter { $0.exercise.palier == "2" }),
                        ("🏆", "Palier 3 · Je vais plus loin", exercises.filter { $0.exercise.palier == "3" }),
                        ("🛠", "Renforcement", exercises.filter { $0.exercise.palier == "R" })
                    ]
                    let comptes = exercises.filter { !horsCompte($0.exercise) }.count
                    if !courses.isEmpty {
                        HStack { Text("📖 Le cours pas à pas").font(.title3.bold()); Spacer(); SiteBadge(title: "\(courses.count) étape\(courses.count > 1 ? "s" : "")", icon: "book") }
                        ForEach(Array(courses.enumerated()), id: \.offset) { index, course in
                            NavigationLink { SimpleCourseView(exercise: course.exercise) } label: {
                                HStack(spacing: 13) {
                                    Image(systemName: "book.fill").font(.headline).foregroundStyle(SitePalette.indigo)
                                        .frame(width: 46, height: 46).background(SitePalette.indigo.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("Le cours pas à pas").font(.headline).foregroundStyle(.primary)
                                        Text("Étape \(index + 1)").font(.subheadline).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(SitePalette.indigo)
                                }.padding(17).modifier(SiteCard())
                            }.buttonStyle(.plain)
                        }
                    }
                    if !exercises.isEmpty {
                        HStack { Text("S’entraîner").font(.title3.bold()); Spacer(); SiteBadge(title: "\(comptes) exercice\(comptes > 1 ? "s" : "")", icon: "pencil") }
                    }
                    if exercises.isEmpty && courses.isEmpty && videos.isEmpty {
                        Label("La vidéo de cette notion arrive bientôt.", systemImage: "hourglass").font(.subheadline).frame(maxWidth: .infinity, alignment: .leading).padding(18).modifier(SiteCard())
                    }
                    ForEach(Array(paliers.enumerated()), id: \.offset) { _, palier in
                        if !palier.records.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack(spacing: 8) {
                                    Text(palier.badge).font(.headline)
                                    Text(palier.titre).font(.headline).foregroundStyle(SitePalette.indigo)
                                    Spacer()
                                    Text("\(palier.records.count)").font(.caption.bold()).foregroundStyle(SitePalette.indigo)
                                        .padding(8).background(SitePalette.indigo.opacity(0.12), in: Circle())
                                }
                                ForEach(Array(palier.records.enumerated()), id: \.offset) { index, exercise in
                                    CarteExerciceNotion(record: exercise, numero: index + 1)
                                }
                            }.padding(17).modifier(SiteCard())
                        }
                    }
                    Label("Progression enregistrée sur cet appareil, sans synchronisation avec le site.", systemImage: "iphone")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button { withAnimation { proxy.scrollTo("haut", anchor: .top) } } label: {
                        Label("Revenir au début de la notion", systemImage: "arrow.up")
                            .font(.footnote.bold()).frame(maxWidth: .infinity).padding(11)
                            .background(SitePalette.indigo.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }.buttonStyle(.plain)
                }
            }.frame(maxWidth: 760).padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 32)
        }.scrollIndicators(.hidden).background(SiteBackground())
        .navigationTitle(topic).navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .onReceive(progress.$records) { _ in verifierConfettis() }
        .overlay(alignment: .top) { if confettis { ConfettisView().allowsHitTesting(false) } }
        }
    }
    private func verifierConfettis() {
        let jouables = exercises.filter { !horsCompte($0.exercise) }
        guard !jouables.isEmpty, jouables.allSatisfy({ progress.records[$0.source + "|" + $0.identity]?.solved == true }) else { return }
        guard !confettisJoue else { return }
        confettisJoue = true
        confettis = true
        Task { try? await Task.sleep(nanoseconds: 2_600_000_000); confettis = false }
    }
    private func load() async {
        defer { loading = false }
        // Sans fichier d'exercices, la notion montre quand même ses vidéos (comme le site).
        guard !files.isEmpty else { return }
        do {
            var found: [ExerciseRecord] = []
            for file in files {
                guard file.fichier.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil else { throw URLError(.fileDoesNotExist) }
                guard let decoded = CatalogStore.shared.decodedExercise(file.fichier) else { throw URLError(.fileDoesNotExist) }
                var variants: [String: [ExerciseVariant]] = [:]
                if let variantData = CatalogStore.shared.variantData(file.fichier),
                   let parsed = try? JSONDecoder().decode([String: [ExerciseVariant]].self, from: variantData) { variants = parsed }
                let keyCounts = Dictionary(decoded.exercices.map { (exerciseKey($0), 1) }, uniquingKeysWith: +)
                found += decoded.exercices.enumerated().compactMap { index, original in
                    guard canonicalChapter(original.sousPartie) == canonicalChapter(topic) else { return nil }
                    let alternatives = (variants[String(index)] ?? []).map { original.applying($0) }
                    let displayed = alternatives.randomElement() ?? original.withVariables(tirerVariables(original.variables))
                    let key = exerciseKey(original)
                    let identity = keyCounts[key, default: 0] > 1 ? "\(key)-\(index)" : key
                    return ExerciseRecord(exercise: displayed, source: file.fichier, identity: identity, alternatives: alternatives)
                }
            }
            exercises = found.filter { !supportedCourse($0.exercise) }
            courses = found.filter { supportedCourse($0.exercise) }
            if estEntree {
                // Comme le site : groupes par (palier, titre d'automatisme), hors cours et renforcement.
                var index: [String: Int] = [:]
                groupesAuto = []
                for record in found where !supportedCourse(record.exercise) && record.exercise.palier != "R" && !estNotionAuto(record.exercise.sousPartie) {
                    let palierTexte = record.exercise.palier ?? "1"
                    let palier = (palierTexte == "1" || palierTexte.isEmpty) ? 1 : (Int(palierTexte) ?? 1)
                    let cle = "\(palier)|\(titreAuto(record.exercise))"
                    if let i = index[cle] { groupesAuto[i].records.append(record) }
                    else { index[cle] = groupesAuto.count; groupesAuto.append(GroupeAutomatisme(notion: topic, palier: palier, titre: titreAuto(record.exercise), records: [record])) }
                }
            }
        } catch { message = "Impossible de charger les exercices inclus dans l’application." }
    }
}

// Carte d'un exercice dans la page de la notion : jouable, ou en consultation
// (figures à tracer, Python…) ; le numéro suit les paliers, comme sur le site.
struct CarteExerciceNotion: View {
    @EnvironmentObject private var progress: LocalProgress
    let record: ExerciseRecord
    let numero: Int
    @State private var montreCorrection = false
    var body: some View {
        let state = progress.records[record.source + "|" + record.identity]
        if supportedExercise(record.exercise) {
            NavigationLink { NativeExerciseView(record: record) } label: {
                HStack(spacing: 13) {
                    Text("\(numero)").font(.headline.bold()).foregroundStyle(SitePalette.indigo)
                        .frame(width: 44, height: 44).background(SitePalette.indigo.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Exercice \(numero)").font(.headline).foregroundStyle(.primary)
                        Text(state?.solved == true ? "Réussi" : (state?.attempts ?? 0) > 0 ? "Déjà essayé" : "À découvrir")
                            .font(.caption).foregroundStyle(state?.solved == true ? Color.green : Color.secondary)
                    }
                    Spacer()
                    Image(systemName: state?.solved == true ? "checkmark.circle.fill" : "arrow.right")
                        .foregroundStyle(state?.solved == true ? Color.green : SitePalette.indigo)
                }.padding(16).modifier(SiteCard())
            }.buttonStyle(.plain)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                SiteBadge(title: typeLabel(record.exercise.type), icon: "doc.text")
                if !record.exercise.image.isEmpty { CourseImageView(name: record.exercise.image) }
                MathOrTextView(text: record.exercise.enonce)
                if !record.exercise.correction.isEmpty {
                    Divider()
                    Button { withAnimation(.easeInOut(duration: 0.2)) { montreCorrection.toggle() } } label: {
                        HStack {
                            Label("La correction", systemImage: "checkmark.circle.fill").font(.subheadline.bold()).foregroundStyle(SitePalette.indigo)
                            Spacer()
                            Image(systemName: montreCorrection ? "chevron.up" : "chevron.down").font(.caption.bold()).foregroundStyle(SitePalette.indigo)
                        }
                    }.buttonStyle(.plain).accessibilityLabel(montreCorrection ? "Masquer la correction" : "Voir la correction")
                    if montreCorrection { MathOrTextView(text: record.exercise.correction) }
                }
                if !record.exercise.aide.isEmpty { MathOrTextView(text: record.exercise.aide, font: .subheadline) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(17).modifier(SiteCard())
        }
    }
}

struct ExercisePanel<Content: View>: View {
    let title: String?
    @ViewBuilder let content: Content
    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title; self.content = content()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let title { Text(title).font(.headline).foregroundStyle(SitePalette.indigo) }
            content
        }.frame(maxWidth: .infinity, alignment: .leading).padding(20).modifier(SiteCard())
    }
}

struct AnswerRow: View {
    let text: String
    let selected: Bool
    var prefix: String? = nil
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            if let prefix { Text(prefix).font(.subheadline.bold()).foregroundStyle(SitePalette.indigo).frame(width: 22) }
            else { Image(systemName: selected ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(selected ? SitePalette.indigo : Color.secondary) }
            if text.contains("$") { MathText(text: text) }
            else { Text(deprotegerMath(text)).foregroundStyle(.primary).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true) }
            Spacer(minLength: 0)
        }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).padding(.horizontal, 13).padding(.vertical, 5)
            .background(SitePalette.indigo.opacity(selected ? 0.14 : 0.045), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(SitePalette.indigo.opacity(selected ? 0.7 : 0.15), lineWidth: selected ? 2 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 14))
    }
}

// Carte d'une question tirée (série flash ou drill d'automatisme) : jouable, ou en consultation.
struct CarteQuestionTiree: View {
    @EnvironmentObject private var progress: LocalProgress
    let record: ExerciseRecord
    let numero: Int
    @State private var montreCorrection = false
    // Automatisme : l'énoncé affiche la consigne sans sa ligne de titre. Questions flash : l'énoncé complet.
    var sansTitre: Bool = false
    private var affiche: Exercise {
        let tire = record.alternatives.randomElement() ?? record.exercise.withVariables(tirerVariables(record.exercise.variables))
        return sansTitre ? avecConsigne(tire) : tire
    }
    var body: some View {
        if supportedExercise(record.exercise) {
            NavigationLink { NativeExerciseView(record: ExerciseRecord(exercise: affiche, source: record.source, identity: record.identity, alternatives: record.alternatives, original: sansTitre ? avecConsigne(record.exercise) : record.exercise)) } label: {
                let state = progress.records[record.source + "|" + record.identity]
                HStack(spacing: 13) {
                    Text("\(numero)").font(.headline.bold()).foregroundStyle(SitePalette.indigo)
                        .frame(width: 44, height: 44).background(SitePalette.indigo.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Question \(numero)").font(.headline).foregroundStyle(.primary)
                        Text(state?.solved == true ? "Réussie" : (state?.attempts ?? 0) > 0 ? "Déjà essayée" : "À découvrir")
                            .font(.caption).foregroundStyle(state?.solved == true ? Color.green : Color.secondary)
                    }
                    Spacer()
                    Image(systemName: state?.solved == true ? "checkmark.circle.fill" : "arrow.right")
                        .foregroundStyle(state?.solved == true ? Color.green : SitePalette.indigo)
                }.padding(16).modifier(SiteCard())
            }.buttonStyle(.plain)
        } else {
            let tire = affiche
            VStack(alignment: .leading, spacing: 12) {
                SiteBadge(title: typeLabel(record.exercise.type), icon: "doc.text")
                if !tire.image.isEmpty { CourseImageView(name: tire.image) }
                MathOrTextView(text: tire.enonce)
                if !record.exercise.correction.isEmpty {
                    Divider()
                    Button { withAnimation(.easeInOut(duration: 0.2)) { montreCorrection.toggle() } } label: {
                        HStack {
                            Label("La correction", systemImage: "checkmark.circle.fill").font(.subheadline.bold()).foregroundStyle(SitePalette.indigo)
                            Spacer()
                            Image(systemName: montreCorrection ? "chevron.up" : "chevron.down").font(.caption.bold()).foregroundStyle(SitePalette.indigo)
                        }
                    }.buttonStyle(.plain).accessibilityLabel(montreCorrection ? "Masquer la correction" : "Voir la correction")
                    if montreCorrection { MathOrTextView(text: record.exercise.correction) }
                }
                if !record.exercise.aide.isEmpty { MathOrTextView(text: record.exercise.aide, font: .subheadline) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(17).modifier(SiteCard())
        }
    }
}

// ⚡ Série de questions flash : 5 questions tirées dans la réserve du chapitre,
// nouvelle série sur demande (comme le site).
struct FlashSeriesView: View {
    @EnvironmentObject private var appearance: AppearanceController
    @EnvironmentObject private var progress: LocalProgress
    let titre: String
    let pool: [ExerciseRecord]
    @State private var serie: [ExerciseRecord] = []
    @State private var serieID = UUID()
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Label("QUESTIONS FLASH", systemImage: "bolt.fill").font(.caption.bold()).tracking(1).foregroundStyle(Color.white.opacity(0.85))
                    Text("Réviser en 2 minutes").font(.system(.title, design: .rounded).weight(.heavy)).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
                    Text("5 questions rapides mélangées sur le chapitre « \(titre) ». Une nouvelle série à chaque fois.").font(.subheadline).foregroundStyle(Color.white.opacity(0.85))
                }.frame(maxWidth: .infinity, alignment: .leading).padding(22)
                    .background(SitePalette.heroGradient(), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                    .modifier(HeroDecor())
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("La série").font(.title3.bold())
                        Spacer()
                        SiteBadge(title: "\(serie.count) question\(serie.count > 1 ? "s" : "")", icon: "bolt.fill")
                    }
                    ForEach(Array(serie.enumerated()), id: \.element.identity) { index, record in
                        CarteQuestionTiree(record: record, numero: index + 1)
                    }
                    Button { tirer() } label: {
                        Label("Nouvelle série de questions", systemImage: "arrow.triangle.2.circlepath")
                            .font(.subheadline.bold()).frame(maxWidth: .infinity).padding(13)
                            .background(SitePalette.indigo.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }.buttonStyle(.plain)
                }.padding(17).modifier(SiteCard())
            }.frame(maxWidth: 760).padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 32)
            .id(serieID)
        }.scrollIndicators(.hidden).background(SiteBackground())
        .navigationTitle("Questions flash").navigationBarTitleDisplayMode(.inline)
        .onAppear { if serie.isEmpty { tirer() } }
    }
    // Comme le site : 5 questions d'exercices différents (même consigne = même exercice), dans l'ordre du chapitre.
    private func tirer() {
        let melange = pool.shuffled()
        var pris: [ExerciseRecord] = []
        var vus: Set<String> = []
        for record in melange where pris.count < 5 && !vus.contains(record.exercise.enonce) {
            vus.insert(record.exercise.enonce); pris.append(record)
        }
        for record in melange where pris.count < 5 && !pris.contains(where: { $0.identity == record.identity }) {
            pris.append(record)
        }
        let rang = pool.enumerated().reduce(into: [String: Int]()) { acc, paire in
            let existant = acc[paire.element.identity] ?? 9999
            acc[paire.element.identity] = min(existant, paire.offset)
        }
        pris.sort { (rang[$0.identity] ?? 9999) < (rang[$1.identity] ?? 9999) }
        serie = pris
        serieID = UUID()
    }
}

// 🏁 Marathon d'un chapitre : 10 exercices mélangés, le score suit tes réussites enregistrées.
struct MarathonView: View {
    @EnvironmentObject private var appearance: AppearanceController
    @EnvironmentObject private var progress: LocalProgress
    let titre: String
    let pool: [ExerciseRecord]
    @State private var serie: [ExerciseRecord] = []
    @State private var serieID = UUID()
    private var reussis: Int { serie.filter { progress.records[$0.source + "|" + $0.identity]?.solved == true }.count }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Label("MARATHON", systemImage: "flag.checkered").font(.caption.bold()).tracking(1).foregroundStyle(Color.white.opacity(0.85))
                    Text("Jusqu’au bout !").font(.system(.title, design: .rounded).weight(.heavy)).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
                    Text("10 exercices mélangés du chapitre « \(titre) ». Le score suit tes réussites enregistrées.").font(.subheadline).foregroundStyle(Color.white.opacity(0.85))
                }.frame(maxWidth: .infinity, alignment: .leading).padding(22)
                    .background(SitePalette.heroGradient(), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                    .modifier(HeroDecor())
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Le parcours").font(.title3.bold())
                        Spacer()
                        SiteBadge(title: "\(reussis)/\(serie.count) réussi\(serie.count > 1 ? "s" : "")", icon: "checkmark.circle.fill")
                    }
                    ForEach(Array(serie.enumerated()), id: \.element.identity) { index, record in
                        CarteQuestionTiree(record: record, numero: index + 1)
                    }
                    Button { tirer() } label: {
                        Label("Nouveau marathon", systemImage: "arrow.triangle.2.circlepath")
                            .font(.subheadline.bold()).frame(maxWidth: .infinity).padding(13)
                            .background(SitePalette.indigo.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }.buttonStyle(.plain)
                }.padding(17).modifier(SiteCard())
            }.frame(maxWidth: 760).padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 32)
            .id(serieID)
        }.scrollIndicators(.hidden).background(SiteBackground())
        .navigationTitle("Marathon").navigationBarTitleDisplayMode(.inline)
        .onAppear { if serie.isEmpty { tirer() } }
    }
    private func tirer() {
        serie = Array(pool.shuffled().prefix(min(10, pool.count)))
        serieID = UUID()
    }
}

// 🎯 Drill d'un automatisme : 5 questions tirées dans le groupe, nouvelle série sur demande,
// cours retrouvé par sa Réf dans les fichiers du niveau (comme le site).
struct AutomatismDrillView: View {
    @EnvironmentObject private var appearance: AppearanceController
    @EnvironmentObject private var progress: LocalProgress
    let titre: String
    let palier: Int
    let niveauID: String
    let groupe: [ExerciseRecord]
    let tousLesFichiers: [ExerciseFile]
    @State private var serie: [ExerciseRecord] = []
    @State private var serieID = UUID()
    @State private var coursOuvert = false
    @State private var coursCharge = false
    @State private var coursTrouve: CoursTrouve? = nil
    private var colonne: (palier: Int, icone: String, nom: String, petit: String) {
        let colonnes = colonnesAutomatismes(niveauID)
        return colonnes.first { $0.palier == palier } ?? colonnes[0]
    }
    private var ref: String? { groupe.first.flatMap { refCoursAuto($0.exercise) } }
    private var rappel: String { groupe.first?.exercise.aide ?? "" }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Label("AUTOMATISME", systemImage: "bolt.fill").font(.caption.bold()).tracking(1).foregroundStyle(Color.white.opacity(0.85))
                    Text(colonne.icone + "  " + titreAutomatismeAffiche(titre)).font(.system(.title, design: .rounded).weight(.heavy)).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
                    Text("\(colonne.nom) · \(colonne.petit)").font(.subheadline).foregroundStyle(Color.white.opacity(0.85))
                }.frame(maxWidth: .infinity, alignment: .leading).padding(22)
                    .background(SitePalette.heroGradient(), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                    .modifier(HeroDecor())
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("La série").font(.title3.bold())
                        Spacer()
                        SiteBadge(title: "\(serie.count) question\(serie.count > 1 ? "s" : "")", icon: "bolt.fill")
                    }
                    if ref != nil || !rappel.isEmpty {
                        Button { ouvrirCours() } label: {
                            Label(ref != nil ? "Revoir le cours" : "Rappel", systemImage: "book.fill")
                                .font(.subheadline.bold()).padding(10)
                                .background(SitePalette.indigo.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }.buttonStyle(.plain)
                        if coursOuvert { panneauCours }
                    }
                    ForEach(Array(serie.enumerated()), id: \.element.identity) { index, record in
                        CarteQuestionTiree(record: record, numero: index + 1, sansTitre: true)
                    }
                    Button { tirer() } label: {
                        Label("5 autres questions", systemImage: "arrow.triangle.2.circlepath")
                            .font(.subheadline.bold()).frame(maxWidth: .infinity).padding(13)
                            .background(SitePalette.indigo.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }.buttonStyle(.plain)
                }.padding(17).modifier(SiteCard())
            }.frame(maxWidth: 760).padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 32)
            .id(serieID)
        }.scrollIndicators(.hidden).background(SiteBackground())
        .navigationTitle("Automatisme").navigationBarTitleDisplayMode(.inline)
        .onAppear { if serie.isEmpty { tirer() } }
    }
    // Comme le site : 5 questions ; si le groupe en a moins, on complète avec celles à nombres aléatoires.
    private func tirer() {
        let melange = groupe.shuffled()
        var pris = Array(melange.prefix(5))
        let avecVariables = melange.filter { !$0.exercise.variables.isEmpty }
        if pris.count < 5, !avecVariables.isEmpty {
            for k in 0..<(5 - pris.count) { pris.append(avecVariables[k % avecVariables.count]) }
        }
        let rang = groupe.enumerated().reduce(into: [String: Int]()) { acc, paire in
            let existant = acc[paire.element.identity] ?? 9999
            acc[paire.element.identity] = min(existant, paire.offset)
        }
        pris.sort { (rang[$0.identity] ?? 9999) < (rang[$1.identity] ?? 9999) }
        serie = pris
        serieID = UUID()
    }
    private func ouvrirCours() {
        if !coursCharge { chargerCours(); coursCharge = true }
        coursOuvert.toggle()
    }
    // Comme le site : le cours pas à pas est retrouvé par sa Réf, dans tous les fichiers du site
    // (un automatisme de 4e peut renvoyer au cours de 6e ou de 5e).
    private func chargerCours() {
        guard let ref else { return }
        for file in tousLesFichiers {
            guard let doc = CatalogStore.shared.decodedExercise(file.fichier),
                  doc.exercices.contains(where: { $0.ref == ref }) else { continue }
            let lignes = doc.exercices.filter { $0.palier == "C" }
            if !lignes.isEmpty { coursTrouve = CoursTrouve(niveau: file.niveau, notion: lignes.first?.sousPartie ?? "", fichier: file.fichier, lignes: lignes) }
            break
        }
    }
    @ViewBuilder private var panneauCours: some View {
        if let cours = coursTrouve {
            VStack(alignment: .leading, spacing: 12) {
                Text("Cours de \(levelName(cours.niveau)) · \(cours.notion)").font(.subheadline.bold()).foregroundStyle(SitePalette.indigo)
                ForEach(Array(cours.lignes.enumerated()), id: \.offset) { _, ligne in
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(courseBlocks(ligne.enonce)) { block in
                            if block.kind == "retenir" { Label("À retenir", systemImage: "star.fill").font(.subheadline.bold()).foregroundStyle(SitePalette.indigo) }
                            if block.kind == "exemple" { Label("Exemple", systemImage: "pencil.line").font(.subheadline.bold()).foregroundStyle(SitePalette.indigo) }
                            CourseText(text: block.text)
                        }
                        if !ligne.image.isEmpty { CourseImageView(name: ligne.image) }
                    }.padding(13).background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                NavigationLink {
                    TopicExerciseView(topic: cours.notion, files: tousLesFichiers.filter { $0.fichier == cours.fichier }, videos: [], liens: [], niveauID: cours.niveau)
                } label: {
                    Text("Voir toute la notion →").font(.subheadline.bold()).foregroundStyle(SitePalette.indigo)
                }.buttonStyle(.plain)
            }
        } else if !rappel.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Label("Rappel", systemImage: "book.fill").font(.subheadline.bold()).foregroundStyle(SitePalette.indigo)
                MathOrTextView(text: rappel)
            }
        }
    }
}

// 🎉 Brève pluie de confettis quand une notion est terminée.
struct ConfettisView: View {
    // Tirage fait une seule fois : les confettis ne sautent plus si la vue parente se redessine.
    @State private var particules: [(x: CGFloat, delai: Double, taille: CGFloat, couleur: Color, rond: Bool)] = ConfettisView.fabriquer()
    @State private var tombe = false
    @Environment(\.accessibilityReduceMotion) private var mouvementReduit
    private static func fabriquer() -> [(x: CGFloat, delai: Double, taille: CGFloat, couleur: Color, rond: Bool)] {
        let couleurs: [Color] = [
            Color(red: 21/255, green: 128/255, blue: 61/255), Color(red: 124/255, green: 58/255, blue: 237/255),
            Color(red: 194/255, green: 65/255, blue: 12/255), Color(red: 190/255, green: 24/255, blue: 93/255),
            Color(red: 14/255, green: 116/255, blue: 144/255), Color(red: 29/255, green: 78/255, blue: 216/255)]
        return (0..<28).map { i in
            (x: CGFloat.random(in: 0.04...0.96), delai: Double.random(in: 0...0.7),
             taille: CGFloat.random(in: 7...13), couleur: couleurs[i % couleurs.count], rond: Bool.random())
        }
    }
    var body: some View {
        if mouvementReduit {
            Color.clear.allowsHitTesting(false)
        } else {
        GeometryReader { geo in
            ForEach(Array(particules.enumerated()), id: \.offset) { _, p in
                RoundedRectangle(cornerRadius: p.rond ? p.taille / 2 : 2)
                    .fill(p.couleur)
                    .frame(width: p.taille, height: p.taille)
                    .rotationEffect(.degrees(tombe ? 320 : 40))
                    .position(x: p.x * geo.size.width, y: tombe ? geo.size.height + 60 : -30)
                    .opacity(tombe ? 0.12 : 1)
                    .animation(.easeIn(duration: 1.5).delay(p.delai), value: tombe)
            }
        }.onAppear { tombe = true }
        }
    }
}

// 🎉 Célébration plein écran façon Duolingo/WeWard : fond assombri, gros cercle à coche
// avec anneaux concentriques, étoiles scintillantes, confettis et titre doré brillant.
struct PleinEcranSucces: View {
    var titre: String = "Bravo !"
    var sousTitre: String = "Exercice réussi"
    var symbole: String = "checkmark"
    var couleur: Color = Color(red: 0.16, green: 0.72, blue: 0.35)
    var onFermer: (() -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var mouvementReduit
    @Environment(\.accessibilityReduceTransparency) private var transparenceReduite
    @State private var entre = false
    @State private var coche = false
    @State private var brillance = false
    @State private var ferme = false
    private func fermer() {
        guard !ferme else { return }
        ferme = true
        onFermer?()
    }
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if !transparenceReduite { Rectangle().fill(.ultraThinMaterial).ignoresSafeArea() }
            LinearGradient(colors: [Color(red: 0.10, green: 0.60, blue: 0.32).opacity(0.26), Color(red: 0.95, green: 0.50, blue: 0.10).opacity(0.18)],
                           startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            if !transparenceReduite { Color.black.opacity(0.22).ignoresSafeArea() }
            ConfettisView().allowsHitTesting(false)
            VStack(spacing: 14) {
                ZStack {
                    if !mouvementReduit {
                    AnneauPulse(delai: 0, couleur: couleur)
                    AnneauPulse(delai: 0.5, couleur: couleur)
                    AnneauPulse(delai: 1.0, couleur: couleur)
                    Scintillement(texte: "✦", x: -84, y: -62, taille: 20, delai: 0.1)
                    Scintillement(texte: "✦", x: 82, y: -70, taille: 15, delai: 0.55)
                    Scintillement(texte: "✧", x: -72, y: 58, taille: 16, delai: 0.9)
                    Scintillement(texte: "✦", x: 90, y: 52, taille: 22, delai: 1.3)
                    Scintillement(texte: "✧", x: 0, y: -98, taille: 14, delai: 0.7)
                    }
                    Circle().fill(couleur).frame(width: 126, height: 126)
                        .shadow(color: couleur.opacity(0.5), radius: 26, y: 6)
                    Image(systemName: symbole).font(.system(size: 60, weight: .black)).foregroundStyle(.white)
                        .scaleEffect(mouvementReduit || coche ? 1 : 0.15)
                        .opacity(coche ? 1 : 0)
                }
                .frame(width: 130, height: 130)
                Text(titre).font(.system(size: 44, weight: .heavy))
                    .foregroundStyle(LinearGradient(colors: [Color(red: 1.0, green: 0.85, blue: 0.30), Color(red: 0.98, green: 0.55, blue: 0.10), Color(red: 1.0, green: 0.85, blue: 0.30)],
                                                    startPoint: brillance ? .topLeading : .bottomTrailing,
                                                    endPoint: brillance ? .bottomTrailing : .topLeading))
                Text(sousTitre).font(.headline).foregroundStyle(.white.opacity(0.8))
            }
            .padding(.bottom, 60)
            .scaleEffect(mouvementReduit || entre ? 1 : 0.6)
            .opacity(entre ? 1 : 0)
        }
        .onTapGesture { fermer() }
        .animation(mouvementReduit ? .easeInOut(duration: 0.25) : .spring(response: 0.4, dampingFraction: 0.6), value: entre)
        .animation(mouvementReduit ? .easeInOut(duration: 0.25) : .spring(response: 0.35, dampingFraction: 0.5).delay(0.12), value: coche)
        .animation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true), value: brillance)
        .onAppear {
            entre = true; coche = true; brillance = !mouvementReduit
            Task { try? await Task.sleep(nanoseconds: 3_200_000_000); fermer() }
        }
    }
}

// Un anneau qui s'étend en continu autour du cercle de réussite.
private struct AnneauPulse: View {
    let delai: Double
    let couleur: Color
    @State private var parti = false
    var body: some View {
        Circle().stroke(couleur.opacity(0.65), lineWidth: 3)
            .scaleEffect(parti ? 2.3 : 0.9)
            .opacity(parti ? 0 : 0.75)
            .animation(.easeOut(duration: 1.7).repeatForever(autoreverses: false).delay(delai), value: parti)
            .onAppear { parti = true }
    }
}

// Une étoile qui scintille en continu.
private struct Scintillement: View {
    let texte: String
    let x: CGFloat, y: CGFloat, taille: CGFloat, delai: Double
    @State private var vif = false
    var body: some View {
        Text(texte).font(.system(size: taille)).foregroundStyle(Color(red: 1.0, green: 0.78, blue: 0.25))
            .scaleEffect(vif ? 1.25 : 0.4)
            .opacity(vif ? 1 : 0.25)
            .offset(x: x, y: y)
            .animation(.easeInOut(duration: 0.85).repeatForever(autoreverses: true).delay(delai), value: vif)
            .onAppear { vif = true }
    }
}

struct NativeExerciseView: View {
    let record: ExerciseRecord
    @EnvironmentObject private var progress: LocalProgress
    @State private var exercise: Exercise
    init(record: ExerciseRecord) {
        self.record = record
        let base = record.original ?? record.exercise
        _exercise = State(initialValue: base.withVariables(tirerVariables(base.variables)))
        _shuffled = State(initialValue: record.exercise.choix.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.shuffled())
    }
    @State private var shuffled: [String]
    @State private var arranged: [String] = []
    @State private var matches: [Int: String] = [:]
    @State private var selected: Set<String> = []
    @State private var answers: [Int: Bool] = [:]
    @State private var number = ""
    @State private var expressionInput = ""
    @State private var selectedWhy: String? = nil
    @State private var completed: [Int: String] = [:]
    @State private var checked = false
    @State private var wasCorrect = false
    @State private var hint = false
    private var kind: String { exercise.type.lowercased() }
    private var choices: [String] { exercise.choix.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } }
    private var expected: [String] { exercise.reponse.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } }
    private var pairs: [[String]] { choices.map { $0.replacingOccurrences(of: "→", with: "->").components(separatedBy: "->").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } } }
    private var completionFields: [CompletionField] { (completionPieces(exercise.choix) ?? []).compactMap(\.field) }
    private var canVerify: Bool {
        switch kind {
        case "ordre": return arranged.count == choices.count
        case "associer": return matches.count == pairs.count && pairs.indices.allSatisfy { !(matches[$0] ?? "").isEmpty }
        case "completer": return !completionFields.isEmpty && completionFields.allSatisfy { !(completed[$0.index] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        case "nombre": return plainNumber(number) != nil
        case "vrai-faux": return answers.count == choices.count
        case "expression", "factoriser": return !expressionInput.isEmpty
        case "erreur": return !selected.isEmpty && selectedWhy != nil
        default: return !selected.isEmpty
        }
    }
    private func isCorrect() -> Bool {
        switch kind {
        case "ordre": return arranged == choices
        case "associer": return pairs.indices.allSatisfy { matches[$0] == pairs[$0][1] }
        case "completer": return completionFields.allSatisfy { completionEqual(completed[$0.index] ?? "", $0.answer, fraction: $0.fraction) }
        case "nombre": guard let a = plainNumber(number), let b = plainNumber(exercise.reponse) else { return false }; return abs(a - b) <= (plainNumber(exercise.tolerance) ?? 0) + 1e-9
        case "vrai-faux": return choices.indices.allSatisfy { answers[$0] == expected[$0].uppercased().hasPrefix("V") }
        case "expression", "factoriser": return expressionsMathEgales(expressionInput, exercise.reponse) == true
        case "erreur":
            let marquées = choices.filter { $0.hasPrefix("*") }.map { deprotegerMath(String($0.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)) }
            guard let why = erreurWhyOptions(exercise.reponse) else { return false }
            return selected == Set(marquées) && selectedWhy == why.answer
        default: return selected == Set(expected)
        }
    }
    private var correctionText: String {
        if !exercise.correction.isEmpty { return exercise.correction }
        switch kind {
        case "completer": return "Réponses : " + completionFields.map(\.answer).joined(separator: " · ")
        case "ordre": return choices.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        case "associer": return pairs.map { $0[0] + " → " + $0[1] }.joined(separator: "\n")
        case "vrai-faux": return zip(choices, expected).map { pair in pair.0 + " : " + pair.1 }.joined(separator: "\n")
        default: return "Réponse : " + exercise.reponse
        }
    }
    var body: some View {
        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            HStack {
                SiteBadge(title: "À TOI DE JOUER", icon: "pencil.and.outline")
                Spacer()
                Image(systemName: "sparkles").foregroundStyle(SitePalette.violet)
            }
            ExercisePanel {
                if !exercise.image.isEmpty { CourseImageView(name: exercise.image).accessibilityLabel("Illustration de l’exercice") }
                MathOrTextView(text: exercise.enonce, font: .headline)
            }
            ExercisePanel("Ta réponse") {
                if kind == "ordre" {
                    Text("Appuie sur les étapes dans le bon ordre ; touche une étape choisie pour la retirer.").font(.footnote)
                    ForEach(shuffled, id: \.self) { choice in
                        Button {
                            checked = false
                            if let index = arranged.firstIndex(of: choice) { arranged.remove(at: index) } else { arranged.append(choice) }
                        } label: {
                            AnswerRow(text: choice, selected: arranged.contains(choice), prefix: arranged.firstIndex(of: choice).map { "\($0 + 1)" })
                        }.buttonStyle(.plain).accessibilityValue(arranged.contains(choice) ? "Sélectionné" : "Non sélectionné")
                    }
                } else if kind == "associer" {
                    ForEach(Array(pairs.enumerated()), id: \.offset) { index, pair in
                        VStack(alignment: .leading) {
                            Text(pair[0])
                            Picker("Associer", selection: Binding(get: { matches[index] ?? "" }, set: { matches[index] = $0; checked = false })) {
                                Text("Choisir…").tag("")
                                ForEach(pairs.map { $0[1] }.sorted(), id: \.self) { choice in Text(choice).tag(choice) }
                            }
                        }
                    }
                } else if kind == "completer" {
                    ForEach(Array((completionPieces(exercise.choix) ?? []).enumerated()), id: \.offset) { _, piece in
                        if let field = piece.field {
                            if field.choices.isEmpty {
                                TextField(field.fraction ? "Fraction : numérateur/dénominateur" : "Réponse", text: Binding(get: { completed[field.index] ?? "" }, set: { completed[field.index] = $0; checked = false }))
                                    .padding(14).background(SitePalette.indigo.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                            } else {
                                Picker("Choisir", selection: Binding(get: { completed[field.index] ?? "" }, set: { completed[field.index] = $0; checked = false })) {
                                    Text("Choisir…").tag("")
                                    ForEach(field.choices, id: \.self) { choice in Text(choice).tag(choice) }
                                }
                            }
                        } else if piece.text.contains("$") { MathText(text: piece.text) }
                        else { Text(piece.text) }
                    }
                } else if kind == "nombre" {
                    TextField("Écris ta réponse", text: $number).keyboardType(.numbersAndPunctuation).onChange(of: number) { _ in checked = false }
                        .padding(14).background(SitePalette.indigo.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                } else if kind == "vrai-faux" {
                    ForEach(Array(choices.enumerated()), id: \.offset) { index, choice in
                        VStack(alignment: .leading) {
                            MathOrTextView(text: choice, font: .subheadline)
                            HStack {
                                Button { answers[index] = true; checked = false } label: { Label("Vrai", systemImage: answers[index] == true ? "largecircle.fill.circle" : "circle") }
                                Button { answers[index] = false; checked = false } label: { Label("Faux", systemImage: answers[index] == false ? "largecircle.fill.circle" : "circle") }
                            }.buttonStyle(.borderless)
                        }
                    }
                } else if kind == "expression" || kind == "factoriser" {
                    Text(kind == "factoriser" ? "Factorise au maximum. Écris 3x pour 3 × x et x^2 pour x²." : "Écris l’expression réduite. Écris 3x pour 3 × x et x^2 pour x².").font(.footnote)
                    TextField("Ton expression", text: $expressionInput).autocorrectionDisabled().textInputAutocapitalization(.never)
                        .padding(14).background(SitePalette.indigo.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                } else if kind == "erreur" {
                    Text("Sélectionne la première ligne fausse, puis explique pourquoi.").font(.footnote)
                    ForEach(choices, id: \.self) { choice in
                        let label = deprotegerMath(choice.hasPrefix("*") ? String(choice.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines) : choice)
                        Button {
                            checked = false; selected = [label]
                        } label: { AnswerRow(text: label, selected: selected.contains(label)) }
                            .buttonStyle(.plain)
                    }
                    if let why = erreurWhyOptions(exercise.reponse) {
                        Picker("Pourquoi ?", selection: $selectedWhy) {
                            Text("Choisir…").tag(nil as String?)
                            ForEach(why.options, id: \.self) { option in Text(deprotegerMath(option)).tag(Optional(option)) }
                        }
                    }
                } else {
                    ForEach(choices, id: \.self) { choice in
                        Button {
                            checked = false
                            if kind == "qcm" { selected = [choice] }
                            else if selected.contains(choice) { selected.remove(choice) } else { selected.insert(choice) }
                        } label: { AnswerRow(text: choice, selected: selected.contains(choice)) }
                            .buttonStyle(.plain).accessibilityValue(selected.contains(choice) ? "Sélectionné" : "Non sélectionné")
                    }
                }
                Button {
                    let premiere = !checked
                    wasCorrect = isCorrect(); checked = true
                    // Un seul enregistrement par tentative : spammer « Vérifier » ne gonfle plus les compteurs.
                    if premiere { progress.record(key: record.source + "|" + record.identity, correct: wasCorrect) }
                    if AppearanceController.shared.haptics {
                        let retour = UINotificationFeedbackGenerator()
                        retour.notificationOccurred(wasCorrect ? .success : .warning)
                    }
                } label: {
                    Label("Vérifier ma réponse", systemImage: "checkmark.circle.fill")
                        .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 13)
                }.buttonStyle(.borderedProminent).tint(SitePalette.indigo).disabled(!canVerify)
            }
            if checked {
                ExercisePanel {
                    Label(wasCorrect ? "Bonne réponse !" : "Ce n’est pas encore ça", systemImage: wasCorrect ? "checkmark.circle.fill" : "arrow.triangle.2.circlepath.circle.fill")
                        .font(.headline).foregroundStyle(wasCorrect ? Color.green : SitePalette.indigo)
                    if correctionText.contains("$") { MathText(text: correctionText) }
                    else { Text(deprotegerMath(correctionText)).lineSpacing(4) }
                }
            }
            if !exercise.aide.isEmpty {
                ExercisePanel { Button { hint.toggle() } label: {
                    HStack { Label(hint ? "Masquer le coup de pouce" : "Coup de pouce", systemImage: "lightbulb.fill").font(.headline); Spacer(); Image(systemName: hint ? "chevron.up" : "chevron.down").font(.caption.bold()) }
                }; if hint { Group {
                    if exercise.aide.contains("$") { MathText(text: exercise.aide) }
                    else { Text(deprotegerMath(exercise.aide)).lineSpacing(4) }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(14).background(SitePalette.indigo.opacity(0.08), in: RoundedRectangle(cornerRadius: 14)) } }
            }
            if !record.exercise.variables.isEmpty || record.alternatives.count > 1 {
                ExercisePanel { Button("Refaire avec d’autres nombres") {
                    let base = record.original ?? record.exercise
                    if !base.variables.isEmpty {
                        exercise = base.withVariables(tirerVariables(base.variables))
                    } else {
                        let other = record.alternatives.filter { $0.enonce != exercise.enonce || $0.choix != exercise.choix || $0.reponse != exercise.reponse }
                        if let next = other.randomElement() { exercise = next }
                    }
                    selected = []; answers = [:]; completed = [:]; arranged = []; matches = [:]; number = ""; expressionInput = ""; selectedWhy = nil; checked = false; hint = false
                    shuffled = exercise.choix.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.shuffled()
                } }
            }
          }.frame(maxWidth: 760).padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 32)
        }.scrollIndicators(.hidden).background(SiteBackground()).navigationTitle("Exercice").navigationBarTitleDisplayMode(.inline)
    }
}

// Référence fixe lorsqu’elle existe ; sinon FNV-1a sur les unités UTF-16, comme le site.
func exerciseKey(_ exercise: Exercise) -> String {
    if let ref = exercise.ref?.lowercased(), ref.range(of: "^[0-9a-f]{8}$", options: .regularExpression) != nil { return ref }
    let text = [exercise.type.lowercased(), exercise.enonce, exercise.choix, exercise.reponse]
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.joined(separator: "\u{1}")
    var hash: UInt32 = 0x811c9dc5
    for unit in text.utf16 { hash = (hash ^ UInt32(unit)) &* 0x01000193 }
    return String(format: "%08x", hash)
}

// Cache mémoire des illustrations : chaque image n'est décodée qu'une fois,
// sous-échantillonnée et décodée immédiatement (plus de re-décodage au défilement).
private let cacheImages: NSCache<NSString, UIImage> = {
    let c = NSCache<NSString, UIImage>()
    c.countLimit = 140
    return c
}()

func courseImage(_ name: String) -> UIImage? {
    guard name.range(of: "^[A-Za-z0-9_.-]+\\.png$", options: .regularExpression) != nil else { return nil }
    if let memo = cacheImages.object(forKey: name as NSString) { return memo }
    guard let url = Bundle.main.url(forResource: name, withExtension: nil, subdirectory: "Content/images") else { return nil }
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: 1200]
    guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
    let image = UIImage(cgImage: cg)
    cacheImages.setObject(image, forKey: name as NSString)
    return image
}
func supportedCourse(_ e: Exercise) -> Bool {
    guard e.type.lowercased() == "cours", e.figure.isEmpty else { return false }
    if !e.image.isEmpty && courseImage(e.image) == nil && remoteImageURL(e.image) == nil { return false }
    if e.image.isEmpty && e.enonce.contains("[image]") { return false }
    return !e.enonce.contains("[arbre]")
}
func readableCourse(_ text: String) -> String {
    text.replacingOccurrences(of: "[retenir]", with: "\nÀ retenir\n")
        .replacingOccurrences(of: "[/retenir]", with: "\n")
        .replacingOccurrences(of: "[exemple]", with: "\nExemple\n")
        .replacingOccurrences(of: "[/exemple]", with: "\n")
        .replacingOccurrences(of: "**", with: "")
        .replacingOccurrences(of: "(?m)^#{1,3}\\s*", with: "", options: .regularExpression)
}
struct CourseBlock: Identifiable {
    let id: Int
    let kind: String
    let text: String
}
func courseBlocks(_ source: String) -> [CourseBlock] {
    // Crochets littéraux \[..\] neutralisés avant de repérer les balises du cours.
    let protégé = protegerMath(source)
    guard let regex = try? NSRegularExpression(pattern: "\\[(?:/?retenir|/?exemple|image)\\]") else { return [CourseBlock(id: 0, kind: "text", text: protégé)] }
    let ns = protégé as NSString
    var blocks: [CourseBlock] = [], position = 0, kind = "text"
    for match in regex.matches(in: source, range: NSRange(location: 0, length: ns.length)) {
        let segment = ns.substring(with: NSRange(location: position, length: match.range.location - position)).trimmingCharacters(in: .whitespacesAndNewlines)
        if !segment.isEmpty { blocks.append(CourseBlock(id: blocks.count, kind: kind, text: segment)) }
        let tag = ns.substring(with: match.range)
        if tag == "[image]" { blocks.append(CourseBlock(id: blocks.count, kind: "image", text: "")) }
        else if tag == "[retenir]" { kind = "retenir" }
        else if tag == "[exemple]" { kind = "exemple" }
        else { kind = "text" }
        position = match.range.location + match.range.length
    }
    let tail = ns.substring(from: position).trimmingCharacters(in: .whitespacesAndNewlines)
    if !tail.isEmpty { blocks.append(CourseBlock(id: blocks.count, kind: kind, text: tail)) }
    return blocks
}
struct CourseText: View {
    let text: String
    var body: some View {
        let lines = text.components(separatedBy: "\n")
        let first = lines.first ?? ""
        let hasHeading = first.hasPrefix("# ") || first.hasPrefix("## ") || first.hasPrefix("### ")
        VStack(alignment: .leading, spacing: 10) {
            if hasHeading {
                Text(deprotegerMath(String(first.drop(while: { $0 == "#" || $0 == " " })))).font(.title3.bold()).foregroundStyle(SitePalette.indigo)
            }
            let body = hasHeading ? lines.dropFirst().joined(separator: "\n") : text
            if !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if body.contains("$") { MathText(text: readableCourse(body)) }
                else { Text(deprotegerMath(readableCourse(body))).lineSpacing(5).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
struct SimpleCourseView: View {
    @EnvironmentObject private var appearance: AppearanceController
    let exercise: Exercise
    var body: some View {
        let blocks = courseBlocks(exercise.enonce)
        let image = courseImage(exercise.image)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SheetHero(title: "Le cours pas à pas", subtitle: "Lis, comprends et avance à ton rythme.", icon: "book.fill")
                if !exercise.image.isEmpty && !blocks.contains(where: { $0.kind == "image" }) {
                    CourseImageView(name: exercise.image).accessibilityLabel("Illustration du cours").padding(14).modifier(SiteCard())
                }
                ForEach(blocks) { block in
                    if block.kind == "image" {
                        CourseImageView(name: exercise.image).accessibilityLabel("Illustration du cours").padding(14).modifier(SiteCard())
                    } else {
                        VStack(alignment: .leading, spacing: 12) {
                            if block.kind == "retenir" { Label("À retenir", systemImage: "star.fill").font(.headline).foregroundStyle(SitePalette.indigo) }
                            if block.kind == "exemple" { Label("Exemple", systemImage: "pencil.line").font(.headline).foregroundStyle(SitePalette.indigo) }
                            CourseText(text: block.text)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(20).modifier(SiteCard())
                    }
                }
            }.frame(maxWidth: 700, alignment: .leading).padding(16).padding(.bottom, 16)
        }.scrollIndicators(.hidden).background(SiteBackground()).navigationTitle("Cours").navigationBarTitleDisplayMode(.inline)
    }
}

struct LocalAttempt: Codable { var attempts: Int; var solved: Bool }
// 🔥 Une fête plein écran quand la série de jours d'affilée augmente d'1.
struct FeteSerie: Identifiable {
    let jours: Int
    var id: Int { jours }
    var titre: String { "Série de \(jours) " + (jours > 1 ? "jours" : "jour") + " !" }
}

@MainActor final class LocalProgress: ObservableObject {
    @Published private(set) var records: [String: LocalAttempt]
    @Published private(set) var favorites: Set<String>
    @Published private(set) var videosVues: Set<String>
    @Published private(set) var lastChapterID: String?
    @Published var feteSerie: FeteSerie?
    @Published private(set) var niveauPrefere: String
    private let key = "local.progress.v1"
    private let lastChapterKey = "local.lastChapter.v1"
    init() {
        favorites = Set(UserDefaults.standard.stringArray(forKey: "local.favorites.v1") ?? [])
        videosVues = Set(UserDefaults.standard.stringArray(forKey: "local.videos.v1") ?? [])
        annonceVueID = UserDefaults.standard.string(forKey: "local.annonce.vu")
        niveauPrefere = UserDefaults.standard.string(forKey: "local.niveau.prefere") ?? ""
        streakJours = UserDefaults.standard.integer(forKey: "local.streak.n")
        daily = UserDefaults.standard.object(forKey: "local.daily.v1") as? [String: Int] ?? [:]
        defis = UserDefaults.standard.stringArray(forKey: "local.challenges.v1") ?? []
        lastChapterID = UserDefaults.standard.string(forKey: lastChapterKey)
        if let data = UserDefaults.standard.data(forKey: "local.progress.v1"),
           let value = try? JSONDecoder().decode([String: LocalAttempt].self, from: data) { records = value }
        else { records = [:] }
    }
    func marquerVideoVue(_ id: String) {
        guard !videosVues.contains(id) else { return }
        videosVues.insert(id)
        UserDefaults.standard.set(Array(videosVues).sorted(), forKey: "local.videos.v1")
    }
    func marquerAnnonceVue(_ id: String) {
        annonceVueID = id
        UserDefaults.standard.set(id, forKey: "local.annonce.vu")
    }
    @Published private(set) var annonceVueID: String?
    @Published private(set) var streakJours: Int
    @Published private(set) var daily: [String: Int]
    @Published private(set) var defis: [String]
    func record(key: String, correct: Bool) {
        var item = records[key] ?? LocalAttempt(attempts: 0, solved: false)
        item.attempts += 1; item.solved = item.solved || correct; records[key] = item
        if let data = try? JSONEncoder().encode(records) { UserDefaults.standard.set(data, forKey: self.key) }
        actualiserStreak()
        if correct { enregistrerJour() }
    }
    // 📅 Exercices réussis par jour, pour la semaine affichée dans Mon espace.
    private func enregistrerJour() {
        var jour = daily
        jour[Self.cleJour(Date()), default: 0] += 1
        daily = jour
        UserDefaults.standard.set(daily, forKey: "local.daily.v1")
    }
    static func cleJour(_ date: Date) -> String {
        let formatteur = DateFormatter()
        formatteur.dateFormat = "yyyy-MM-dd"
        formatteur.locale = Locale(identifier: "en_US_POSIX")
        return formatteur.string(from: date)
    }
    // 🔥 Série de jours : un jour compte dès qu'un exercice est travaillé.
    private func actualiserStreak() {
        let formatteur = DateFormatter()
        formatteur.dateFormat = "yyyy-MM-dd"
        formatteur.locale = Locale(identifier: "en_US_POSIX")
        let aujourd = formatteur.string(from: Date())
        let hier = formatteur.string(from: Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date())
        let dernier = UserDefaults.standard.string(forKey: "local.streak.last")
        guard dernier != aujourd else { return }
        let ancien = streakJours
        let total = (dernier == hier) ? UserDefaults.standard.integer(forKey: "local.streak.n") + 1 : 1
        UserDefaults.standard.set(total, forKey: "local.streak.n")
        UserDefaults.standard.set(aujourd, forKey: "local.streak.last")
        streakJours = total
        if total > ancien {
            // 🎉 La série augmente d'1 : grand écran de célébration, après un court instant.
            let fete = FeteSerie(jours: total)
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                feteSerie = fete
            }
        }
    }
    func reset() {
        records = [:]
        UserDefaults.standard.removeObject(forKey: key)
        UserDefaults.standard.removeObject(forKey: "local.streak.n")
        UserDefaults.standard.removeObject(forKey: "local.streak.last")
        UserDefaults.standard.removeObject(forKey: "local.daily.v1")
        UserDefaults.standard.removeObject(forKey: "local.challenges.v1")
        streakJours = 0
        daily = [:]
        defis = []
        feteSerie = nil
    }
    // 🎯 Un défi réussi est daté : un par jour au plus.
    func marquerDefi(_ date: String) {
        guard !defis.contains(date) else { return }
        defis.append(date)
        UserDefaults.standard.set(defis, forKey: "local.challenges.v1")
    }
    func fermerFete() { feteSerie = nil }
    // Niveau choisi à l'accueil : mémorisé sur l'appareil pour personnaliser le départ.
    func definirNiveauPrefere(_ id: String) {
        niveauPrefere = id
        UserDefaults.standard.set(id, forKey: "local.niveau.prefere")
    }
    func toggleFavorite(_ chapterID: String) {
        if favorites.contains(chapterID) { favorites.remove(chapterID) } else { favorites.insert(chapterID) }
        UserDefaults.standard.set(Array(favorites).sorted(), forKey: "local.favorites.v1")
    }
    func visit(chapterID: String) {
        guard lastChapterID != chapterID else { return }
        lastChapterID = chapterID
        UserDefaults.standard.set(chapterID, forKey: lastChapterKey)
    }
    var solvedCount: Int { records.values.filter(\.solved).count }
    var attemptCount: Int { records.values.reduce(0) { $0 + $1.attempts } }
}
struct MySpaceView: View {
    @ObservedObject var catalog: Catalog
    @EnvironmentObject private var progress: LocalProgress
    @EnvironmentObject private var appearance: AppearanceController
    @State private var confirm = false
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    SheetHero(title: "Mon espace", subtitle: "Retrouve tes favoris et tes progrès.", icon: "person.crop.circle.fill")
                    HStack { Text("Mes favoris").font(.title3.bold()); Spacer(); SiteBadge(title: "Sur cet appareil", icon: "bookmark") }
                    if progress.favorites.isEmpty {
                        Label("Ajoute un chapitre à tes favoris pour le retrouver ici.", systemImage: "bookmark")
                            .font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(18).modifier(SiteCard())
                    } else {
                        let favoriteChapters = catalog.chapters.filter { progress.favorites.contains($0.id) }
                        ForEach(favoriteChapters) { chapter in
                            NavigationLink { ChapterView(chapter: chapter, exerciseFiles: catalog.exerciseFiles) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "bookmark.fill").foregroundStyle(SitePalette.indigo).frame(width: 38, height: 38).background(SitePalette.indigo.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(chapterParts(chapter.chapitre).title).font(.headline).foregroundStyle(.primary)
                                        Text(levelName(chapter.niveau) + " · " + chapter.section).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.right").foregroundStyle(SitePalette.indigo)
                                }.padding(16).modifier(SiteCard())
                            }.buttonStyle(.plain).accessibilityIdentifier("favorite.\(chapter.id)")
                        }
                        if favoriteChapters.isEmpty {
                            Text("Aucun chapitre favori n’est présent dans ce catalogue.").font(.subheadline).foregroundStyle(.secondary).padding(18).modifier(SiteCard())
                        }
                    }
                    Text("Mon compte").font(.title3.bold())
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "person.crop.circle.badge.clock").font(.title2).foregroundStyle(SitePalette.indigo)
                            .frame(width: 46, height: 46).background(SitePalette.indigo.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Compte élève").font(.headline)
                            Text("La connexion avec un code élève et la synchronisation avec le site ne sont pas encore disponibles dans l’application.")
                                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(18).modifier(SiteCard())
                    HStack { Text("Ma progression").font(.title3.bold()); Spacer(); SiteBadge(title: "Sur cet appareil", icon: "iphone") }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                        progressTile(value: "\(progress.solvedCount)", title: "Exercices réussis", icon: "checkmark.circle.fill")
                        progressTile(value: "\(progress.videosVues.count)", title: "Vidéos vues", icon: "play.rectangle.fill")
                        progressTile(value: "\(progress.attemptCount)", title: "Tentatives", icon: "pencil")
                        progressTile(value: "\(progress.streakJours)", title: progress.streakJours > 1 ? "Jours d’affilé 🔥" : "Jour d’affilé 🔥", icon: "flame.fill")
                        progressTile(value: "\(Set(progress.defis.map { String($0.split(separator: "|").first ?? Substring($0)) }).count)", title: "Défis réussis 🎯", icon: "target")
                    }
                    Text("Cette semaine").font(.title3.bold())
                    HStack(spacing: 0) {
                        ForEach(0..<7, id: \.self) { i in jourSemaine(offset: 6 - i) }
                    }.padding(17).modifier(SiteCard())
                    Label("Ces résultats restent sur cet appareil ; ils ne sont pas synchronisés avec le site.", systemImage: "lock.shield")
                        .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(18).modifier(SiteCard())
                    Button("Effacer ma progression", role: .destructive) { confirm = true }.font(.subheadline.bold()).padding(.horizontal, 4)
                }.frame(maxWidth: 700).padding(16).padding(.bottom, 24)
            }.scrollIndicators(.hidden).background(SiteBackground())
            .navigationTitle("Mon espace").navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("Effacer toute la progression sur cet appareil ?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Effacer", role: .destructive) { progress.reset() }
            }
        }.tint(SitePalette.indigo)
    }
    private func fichier(_ source: String) -> ExerciseFile? {
        catalog.exerciseFiles.first { $0.fichier == source }
    }
    // Une colonne de la semaine : pastille intensifiée selon les réussites du jour.
    private func jourSemaine(offset: Int) -> some View {
        let date = Calendar.current.date(byAdding: .day, value: -offset, to: Calendar.current.startOfDay(for: Date())) ?? Date()
        let nombre = progress.daily[LocalProgress.cleJour(date)] ?? 0
        let lettre = Calendar.current.veryShortWeekdaySymbols[Calendar.current.component(.weekday, from: date) - 1]
        return VStack(spacing: 6) {
            Text(lettre).font(.caption2.bold()).foregroundStyle(offset == 0 ? SitePalette.indigo : Color.secondary)
            ZStack {
                Circle().fill(SitePalette.indigo.opacity(nombre > 0 ? min(0.22 + Double(nombre) * 0.14, 0.92) : 0.08)).frame(width: 30, height: 30)
                if nombre > 0 { Text("\(nombre)").font(.caption2.bold()).foregroundStyle(nombre > 3 ? Color.white : SitePalette.indigo) }
            }
        }.frame(maxWidth: .infinity)
    }
    private func progressTile(value: String, title: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: icon).foregroundStyle(SitePalette.indigo).font(.title3)
            Text(value).font(.title.bold()).foregroundStyle(.primary)
            Text(title).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, minHeight: 104, alignment: .leading).padding(16).modifier(SiteCard())
    }
}

#if DEBUG
// Only used by the automated simulator screenshots; absent from Release builds.
struct DesignPreviewView: View {
    let screen: String
    @StateObject private var catalog = Catalog()
    @StateObject private var progress = LocalProgress()
    @ObservedObject private var appearance = AppearanceController.shared
    var body: some View {
        NavigationStack {
            Group {
                if let chapter = catalog.chapters.first(where: { $0.niveau == "6e" }) {
                    switch screen {
                    case "level":
                        LevelView(level: Level.all[0], chapters: catalog.chapters.filter { $0.niveau == "6e" }, exerciseFiles: catalog.exerciseFiles)
                    case "chapter":
                        ChapterView(chapter: chapter, exerciseFiles: catalog.exerciseFiles)
                    case "topic":
                        TopicExerciseView(topic: chapter.sousParties[0].label, files: catalog.exerciseFiles.filter { $0.niveau == chapter.niveau && canonicalChapter($0.chapitre) == canonicalChapter(chapter.chapitre) }, videos: chapter.sousParties[0].videos.compactMap { youtubeID($0) })
                    case "exercise":
                        if let record = sampleExercise() { NativeExerciseView(record: record) } else { Text("Exercice indisponible") }
                    case "course":
                        if let course = sampleCourse() { SimpleCourseView(exercise: course) } else { Text("Cours indisponible") }
                    case "settings": SettingsView(catalog: catalog)
                    case "progress": MySpaceView(catalog: catalog)
                    case "legal": LegalInfoView(page: .mentions)
                    case "privacy": LegalInfoView(page: .privacy)
                    default: SiteHomeView(catalog: catalog)
                    }
                } else { ProgressView() }
            }
        }.environmentObject(progress).environmentObject(appearance).tint(SitePalette.indigo).task { await catalog.load() }
    }
    private func sampleCourse() -> Exercise? {
        guard let url = Bundle.main.url(forResource: "6e-n1-nombres-entiers", withExtension: "json", subdirectory: "Content/exercices"),
              let data = try? Data(contentsOf: url), let document = try? JSONDecoder().decode(ExerciseDocument.self, from: data) else { return nil }
        return document.exercices.first(where: { supportedCourse($0) })
    }
    private func sampleExercise() -> ExerciseRecord? {
        guard let url = Bundle.main.url(forResource: "6e-n1-nombres-entiers", withExtension: "json", subdirectory: "Content/exercices"),
              let data = try? Data(contentsOf: url),
              let document = try? JSONDecoder().decode(ExerciseDocument.self, from: data),
              let exercise = document.exercices.first(where: { supportedExercise($0) }) else { return nil }
        return ExerciseRecord(exercise: exercise, source: "preview", identity: "sample", alternatives: [])
    }
}
#endif
