//
//  AndroidTranslationEngine.swift
//  Note's (StikKit)
//
//  Translation layer (M6) : le code ARM64 de l'app tourne nativement dans
//  Note's, sur le runtime natif de Husk 3.4 (compilé dans LiveContainerSwiftUI
//  comme dépendance de build vérifiée). Ce fichier prépare l'app — APK(s)
//  décompressés depuis un bundle, OBB, analyse husk_tl_scan, choix du moteur
//  (Unity, cocos2d-x, GameActivity, SDL3, Unreal, Rockstar, Godot,
//  NativeActivity, GameMaker, Dalvik/Java, Flutter) — puis rend un plan de
//  lancement pour AndroidTranslationScreen.
//
//  researched: yes — sources : Husk 3.4 src/app/Husk/TranslationLayer.swift
//  (TLReport.nativeEngine), TLUnityView.swift (screenEngine, drawsPortrait),
//  BundleUnpacker.swift (ordre des APK), TechnicalDetails.swift.
//

import Foundation
import UIKit

// MARK: - Qualité de rendu (résolution)

/// Résolution à laquelle le translation layer dessine sa surface.
/// Note's 2.8.6 : le défaut passe à la résolution native de l'écran (3× sur
/// iPhone Pro). Husk 3.4 reste à 2× par défaut, ce qui rasterisait tout en 2×
/// puis laissait iOS agrandir l'image : le texte paraissait mou. Les autres
/// choix reprennent ceux de Husk (haute 2×, moyenne 1,5×, basse 1×).
/// Marqueur CI : notes.tl.renderQuality
enum TLRenderQuality: String, CaseIterable, Identifiable {
    case native
    case high
    case medium
    case low

    static let defaultsKey = "notes.tl.renderQuality"
    static let logMarker = "notes.tl.renderQuality"

    var id: String { rawValue }

    static var current: TLRenderQuality {
        TLRenderQuality(rawValue: UserDefaults.standard.string(forKey: defaultsKey) ?? "") ?? .native
    }

    func save() {
        UserDefaults.standard.set(rawValue, forKey: Self.defaultsKey)
    }

    var title: String {
        switch self {
        case .native: return "Native"
        case .high: return "2×"
        case .medium: return "1,5×"
        case .low: return "1×"
        }
    }

    /// Libellé du sélecteur dans Réglages › Android (idée reprise du candidat 2b637a3 d'Agent A).
    var label: String {
        switch self {
        case .native: return "Native — net (recommandé)"
        case .high: return "Qualité (2×)"
        case .medium: return "Équilibrée (1,5×)"
        case .low: return "Performance (1×)"
        }
    }

    func detail(screenScale: CGFloat) -> String {
        switch self {
        case .native: return String(format: "%.0f× — résolution de l'écran, texte net", max(1, screenScale))
        case .high: return "2× — qualité par défaut de Husk 3.4"
        case .medium: return "1,5× — plus léger"
        case .low: return "1× — le plus rapide"
        }
    }

    /// Échelle demandée au runtime (pixels de la surface par point).
    func scale(screenScale: CGFloat) -> CGFloat {
        switch self {
        case .native: return max(1, screenScale)
        case .high: return 2
        case .medium: return 1.5
        case .low: return 1
        }
    }
}

// MARK: - Moteurs du runtime natif

/// Les moteurs que le runtime natif pilote. Chacun dessine dans une
/// CAMetalLayer via ANGLE (couche Metal de la puce).
enum TLNativeEngine: String {
    case unity           // jeux Unity (IL2CPP)
    case cocos           // jeux cocos2d-x (Geometry Dash)
    case minecraft       // jeux GameActivity (Minecraft)
    case sdl             // jeux SDL3 (dont DXVK / Vulkan sur MoltenVK)
    case gta             // Rockstar (GTA San Andreas)
    case ue4             // Unreal Engine 4 (Vulkan sur MoltenVK)
    case godot           // Godot 3/4
    case nativeactivity  // NativeActivity seul
    case gamemaker       // GameMaker (YoYo runner)
    case java            // applications Java (Dalvik de Husk) : libGDX, Flutter, outils…
    case flutter         // Flutter

    var displayName: String {
        switch self {
        case .unity: return "Unity"
        case .cocos: return "cocos2d-x"
        case .minecraft: return "GameActivity (Minecraft)"
        case .sdl: return "SDL3"
        case .gta: return "Rockstar (GTA)"
        case .ue4: return "Unreal Engine 4"
        case .godot: return "Godot"
        case .nativeactivity: return "NativeActivity"
        case .gamemaker: return "GameMaker"
        case .java: return "Runtime Java (Dalvik)"
        case .flutter: return "Flutter"
        }
    }

    /// Dossier de données propre au moteur (comme Husk : …-data).
    var dataFolder: String {
        switch self {
        case .unity: return "unity-data"
        case .minecraft: return "minecraft-data"
        case .sdl: return "sdl-data"
        case .ue4: return "ue4-data"
        case .gta: return "gta-data"
        case .godot: return "godot-data"
        case .nativeactivity: return "na-data"
        case .flutter: return "flutter-data"
        case .gamemaker: return "gm-data"
        case .java: return "java-data"
        case .cocos: return "cocos-data"
        }
    }
}

// MARK: - Rapport de husk_tl_scan (mêmes champs que Husk)

struct TLReport: Decodable {
    let ok: Bool
    let error: String?
    let verdict: String
    let summary: String
    let engine: String?
    let hasManifest: Bool
    let dexCount: Int
    let dexBytes: Int64
    let abis: [String]
    let systemLibraries: [String]
    let libraries: [TLLibrary]
}

struct TLLibrary: Decodable, Identifiable {
    let name: String
    let abi: String
    let apk: String
    let bytes: Int64
    let compressed: Bool
    let status: String
    let notes: [String]
    let maxAlign: Int?
    let pages: Int?
    let execPages: Int?
    let writePages: Int?
    let conflictPages: Int?
    let layout: String?
    let svc: Int?
    let tpidrReads: Int?
    let tpidrWrites: Int?
    let tls: Bool?
    let textrel: Bool?
    let relocations: Int?
    let tlsRelocations: Int?
    let unsupportedRelocations: Int?
    let packing: String?
    let imports: Int?
    let soname: String?
    let needed: [String]?

    var id: String { "\(apk)/\(abi)/\(name)" }
}

extension TLReport {
    /// Application web (Capacitor / Cordova) : non prise en charge par Note's.
    var isWebApp: Bool { engine == "Capacitor" || engine == "Cordova" }

    /// Le moteur qui pilote cette app, ou nil si elle n'est pas exécutable
    /// nativement. Même logique que Husk 3.4 (TLReport.nativeEngine).
    var nativeEngine: TLNativeEngine? {
        guard ok else { return nil }
        // Code natif pour d'autres processeurs uniquement (x86, MIPS, RISC-V) : rien ne peut le lancer ici.
        // Le code ARM 32 bits (armeabi-v7a / armeabi) est traduit en ARM64 par Husk (husk-tl-arm32.c).
        if !abis.isEmpty && !abis.contains("arm64-v8a") && !abis.contains("armeabi-v7a") && !abis.contains("armeabi") { return nil }
        // App avec du code Java et aucun code natif : runtime Java de Husk.
        if abis.isEmpty { return dexCount > 0 && !isWebApp ? .java : nil }
        if engine == "Unity 6" { return .java }
        if engine?.hasPrefix("Unity") == true { return .unity }
        if engine == "Cocos" { return libraries.contains(where: { $0.name == "libfmod.so" }) ? .cocos : .java }
        if engine == "Minecraft" { return .minecraft }
        if engine == "SDL", libraries.contains(where: { $0.name.hasPrefix("libdxvk") }) { return .sdl }
        if engine == "SDL" || engine == "Python" { return .java }
        if engine == "Unreal Engine" { return .ue4 }
        if engine == "Rockstar" { return .gta }
        if engine == "Godot" { return .godot }
        if engine == "NativeActivity" { return .nativeactivity }
        if engine == "Flutter" { return .java }
        if engine == "GameMaker" { return .gamemaker }
        if engine == "libGDX" || engine == "Java" || engine == "React Native" || engine == ".NET / Xamarin" { return .java }
        if engine == nil, dexCount > 0 { return .java }
        return nil
    }

    var nativeEngineName: String {
        switch nativeEngine {
        case .cocos: return "Cocos2d-x"
        case .minecraft: return "Minecraft"
        case .sdl: return "SDL"
        case .ue4: return "Unreal Engine"
        case .gta: return "Rockstar"
        case .godot: return "Godot"
        case .nativeactivity: return "NativeActivity"
        case .flutter: return "Flutter"
        case .gamemaker: return "GameMaker"
        case .java:
            if engine == "Flutter" { return "Flutter (runtime Java)" }
            if engine == "libGDX" { return "libGDX" }
            if engine == "SDL" { return "SDL" }
            if engine == "Unity 6" { return "Unity 6 (runtime Java)" }
            return "Android (runtime Java)"
        case .unity: return "Unity"
        case nil: return engine ?? "Translation layer"
        }
    }

    /// Explication honnête quand aucun moteur ne correspond.
    var unsupportedReason: String {
        guard ok else { return error ?? "APK illisible par le translation layer." }
        if isWebApp {
            return "Application web (\(engine ?? "web")) : non prise en charge dans Note's — le translation layer n'exécute pas les pages d'une WebView."
        }
        let arm = ["arm64-v8a", "armeabi-v7a", "armeabi"]
        if !abis.isEmpty && !abis.contains(where: { arm.contains($0) }) {
            return "Code natif pour un autre processeur (\(abis.joined(separator: ", "))) : le translation layer de Note's exige du code ARM (arm64 ou ARM 32 bits traduit)."
        }
        if abis.isEmpty && dexCount == 0 { return "Aucun code exécutable (ni Java, ni natif) dans cet APK." }
        if abis.isEmpty { return "APK sans code natif ni moteur reconnu — \(summary)" }
        return "Moteur non reconnu (\(engine ?? "inconnu")) — \(summary)"
    }
}

// MARK: - Plan de lancement

struct AndroidTranslationPlan: Identifiable {
    let id = UUID()
    /// APK principal (base).
    let apk: String
    /// Splits / packs d'assets de la même app.
    let extraApks: [String]
    /// Dossier de données du moteur (…/<moteur>-data).
    let dataDir: String
    let engine: TLNativeEngine
    let engineName: String
    /// Vrai si l'écran doit être en portrait.
    let portrait: Bool
    let summary: String
    /// Vrai si l'app n'embarque que du code natif ARM 32 bits (traduit en ARM64 par Husk).
    let translated32: Bool
}

// MARK: - Préparation (analyse + décompression)

final class AndroidTranslationEngine {
    enum PrepareOutcome {
        case ready(AndroidTranslationPlan)
        case failed(String)
    }

    static let shared = AndroidTranslationEngine()
    static let logMarker = "notes.android.translation"

    /// Dossier du translation layer : Documents/TranslationLayer/<app>/.
    static var root: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("TranslationLayer", isDirectory: true)
    }

    /// Stockage partagé des apps (ce que les jeux voient comme /sdcard).
    static var sharedStorage: URL {
        let url = root.appendingPathComponent("Shared Storage", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Prépare l'app et rend son plan. Synchrone : appeler hors du fil principal.
    func prepare(for entry: AndroidLibraryEntry) -> PrepareOutcome {
        let fm = FileManager.default
        // Dossier du titre : privé (Documents/Android) ou partagé (groupe d'apps, app partagée).
        let importDir = AndroidLibrary.shared.directory(for: entry)
        let source = importDir.appendingPathComponent(entry.fileName)
        guard fm.fileExists(atPath: source.path) else {
            return .failed("Fichier absent : \(entry.fileName). Réimporte l'APK.")
        }

        let appDir = Self.root.appendingPathComponent(entry.id.uuidString, isDirectory: true)
        let apksDir = appDir.appendingPathComponent("apks", isDirectory: true)
        let obbDir = appDir.appendingPathComponent("obb", isDirectory: true)
        do {
            try fm.createDirectory(at: apksDir, withIntermediateDirectories: true)
            try fm.createDirectory(at: obbDir, withIntermediateDirectories: true)
        } catch {
            return .failed("Dossier de travail impossible : \(error.localizedDescription)")
        }

        var apkPaths: [String] = []
        let format = entry.format.lowercased()
        if format == "apk" {
            apkPaths = [source.path]
        } else {
            // .xapk / .apkm / .apks : extraire les APK (et les OBB) du zip.
            let names = LCZipListEntries(source.path) ?? []
            for item in names {
                guard let name = item["name"] as? String else { continue }
                let lower = name.lowercased()
                let base = (name as NSString).lastPathComponent
                guard !base.isEmpty, base != ".", base != "..", !base.contains("/") else { continue }
                if lower.hasSuffix(".apk") {
                    let dest = apksDir.appendingPathComponent(base)
                    if !fm.fileExists(atPath: dest.path) {
                        _ = LCZipExtractEntryToFile(source.path, name, dest.path)
                    }
                } else if lower.hasSuffix(".obb") {
                    let dest = obbDir.appendingPathComponent(base)
                    if !fm.fileExists(atPath: dest.path) {
                        _ = LCZipExtractEntryToFile(source.path, name, dest.path)
                    }
                }
            }
            let namesInDir = (try? fm.contentsOfDirectory(atPath: apksDir.path)) ?? []
            apkPaths = Self.orderedAPKs(namesInDir.filter { $0.lowercased().hasSuffix(".apk") }
                .map { apksDir.appendingPathComponent($0).path })
        }
        guard !apkPaths.isEmpty else {
            return .failed("Aucun APK lisible dans « \(entry.fileName) ».")
        }

        // OBB importés séparément (main.<version>.<package>.obb) : copiés dans obb/.
        for name in entry.obbFileNames ?? [] {
            let safe = (name as NSString).lastPathComponent
            guard !safe.isEmpty, safe == name, safe != ".", safe != ".." else { continue }
            let dest = obbDir.appendingPathComponent(safe)
            if !fm.fileExists(atPath: dest.path) {
                try? fm.copyItem(at: importDir.appendingPathComponent(safe), to: dest)
            }
        }

        // Analyse (husk_tl_scan renvoie du JSON).
        let owned: [UnsafeMutablePointer<CChar>] = apkPaths.compactMap { strdup($0) }
        defer { owned.forEach { free($0) } }
        let pointers = owned.map { UnsafePointer<CChar>($0) }
        let raw = pointers.withUnsafeBufferPointer { buffer in
            husk_tl_scan(buffer.baseAddress, Int32(buffer.count))
        }
        guard let raw else {
            return .failed("Analyse de l'APK impossible (mémoire insuffisante).")
        }
        let json = String(cString: raw)
        husk_tl_free(raw)
        guard let report = try? JSONDecoder().decode(TLReport.self, from: Data(json.utf8)) else {
            return .failed("Rapport du translation layer illisible.")
        }
        guard report.ok else {
            return .failed(report.error ?? "APK illisible par le translation layer.")
        }
        guard let engine = report.nativeEngine else {
            return .failed(report.unsupportedReason)
        }

        let dataDir = appDir.appendingPathComponent(engine.dataFolder, isDirectory: true).path
        let apk = apkPaths[0]
        let extra = Array(apkPaths.dropFirst())
        let portrait = Self.drawsPortrait(engine: engine, apk: apk)
        // ARM 32 bits seulement : Husk le traduit en ARM64, on le dit dans le nom du moteur.
        let onlyARM32 = !report.abis.isEmpty && !report.abis.contains("arm64-v8a") && report.abis.contains(where: { $0 == "armeabi-v7a" || $0 == "armeabi" })
        let translated32 = onlyARM32
        let engineName = report.nativeEngineName + (translated32 ? " · 32 bits traduit" : "")
        LogManager.shared.addInfoLog("\(Self.logMarker) : \(entry.name) — moteur \(engineName), \(apkPaths.count) APK, \(portrait ? "portrait" : "paysage").")
        return .ready(AndroidTranslationPlan(apk: apk, extraApks: extra, dataDir: dataDir,
                                             engine: engine, engineName: engineName,
                                             portrait: portrait, summary: report.summary,
                                             translated32: translated32))
    }

    /// Ordre des APK d'un bundle : la base d'abord (manifeste confirmé), puis
    /// les splits ARM64 et packs d'assets, enfin les splits de langue/densité.
    /// Même logique que Husk (BundleUnpacker.orderedAPKs).
    static func orderedAPKs(_ paths: [String]) -> [String] {
        let names = paths.map { ($0 as NSString).lastPathComponent }
        func isSplitName(_ n: String) -> Bool {
            if n == "base.apk" || n == "base-master.apk" { return false }
            return n.hasPrefix("config.") || n.hasPrefix("split_") || n.hasPrefix("asset_pack") || n.hasPrefix("base-") || n.hasPrefix("install_time")
        }
        func rank(_ name: String) -> Int {
            let n = name.lowercased()
            let named = names.contains { other in
                let o = other.lowercased()
                guard o != n, o.hasSuffix(".apk") else { return false }
                return n.hasPrefix(String(o.dropLast(4)) + ".")
            }
            if !isSplitName(n) && !named { return 0 }
            if n.contains("arm64") { return 1 }
            if n.hasPrefix("asset_pack") || n.hasPrefix("install_time") || (named && !n.contains(".config.")) { return 2 }
            return 3
        }
        let ranked = paths.map { path -> (path: String, priority: Int) in
            let name = (path as NSString).lastPathComponent
            let fallback = rank(name)
            var priority = fallback
            if let manifest = LCZipReadEntry(path, "AndroidManifest.xml", 8 << 20) {
                if let split = ApkMetadata.isSplit(manifest) {
                    priority = split ? (fallback == 0 ? 2 : fallback) : -1
                }
            }
            return (path, priority)
        }
        return ranked.sorted {
            $0.priority != $1.priority ? $0.priority < $1.priority : $0.path < $1.path
        }.map { $0.path }
    }

    /// Portrait ou paysage, comme Husk (sans réglage utilisateur : le manifeste décide).
    static func drawsPortrait(engine: TLNativeEngine, apk: String) -> Bool {
        apk.withCString { p in
            switch engine {
            case .java:
                return husk_apk_orientation(p) != 0
            case .gamemaker:
                let o = husk_gamemaker_orientation(p)
                return o == 1 || (o < 0 && husk_sdl_apk_is_portrait(p) != 0)
            case .sdl, .nativeactivity, .unity, .godot:
                return husk_sdl_apk_is_portrait(p) != 0
            default:
                return false
            }
        }
    }
}
