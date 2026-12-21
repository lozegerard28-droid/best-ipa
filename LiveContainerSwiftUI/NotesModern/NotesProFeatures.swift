//
//  NotesProFeatures.swift
//  Note's
//
//  Note's 2.1 — Home Screen widgets, favourites Dock, adaptive grid metrics,
//  advanced security screens, storage cleaner and "Nouveautés" sheet.
//

import Combine
import Foundation
import PhotosUI
import SwiftUI
import UIKit

// MARK: - Brand Palette

enum NotesPalette {
    static let accent = Color(red: 0.98, green: 0.56, blue: 0.06)
    static let accentLight = Color(red: 1.0, green: 0.64, blue: 0.12)
    static let accentDeep = Color(red: 0.95, green: 0.44, blue: 0.02)

    static var accentGradient: LinearGradient {
        LinearGradient(colors: [accentLight, accentDeep], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

// MARK: - Liquid Glass Background (iOS 26 glass, material fallback)

struct NotesGlassBackground<S: Shape>: ViewModifier {
    let shape: S
    var interactive: Bool = false

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(interactive), in: shape)
        } else {
            content.background(.ultraThinMaterial, in: shape)
        }
    }
}

extension View {
    func notesGlass<S: Shape>(_ shape: S, interactive: Bool = false) -> some View {
        modifier(NotesGlassBackground(shape: shape, interactive: interactive))
    }
}

// MARK: - Haptics

enum NotesHomeKeys {
    static let widgets = "NotesHome_ShowWidgets"
    static let dock = "NotesHome_ShowDock"
    static let labels = "NotesHome_ShowLabels"
    static let iconSize = "NotesHome_IconSize"
    static let haptics = "NotesHome_Haptics"
    static let dockBundles = "NotesHome_DockBundles"
}

@MainActor
enum NotesHaptics {
    static var enabled: Bool {
        UserDefaults.standard.object(forKey: NotesHomeKeys.haptics) as? Bool ?? true
    }

    static func light() {
        guard enabled else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    static func medium() {
        guard enabled else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    static func selection() {
        guard enabled else { return }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    static func success() {
        guard enabled else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}

// MARK: - Home Screen Preferences (Note's 2.2 — simple, iOS-like)

enum NotesIconSizePreset: String, CaseIterable, Identifiable {
    /// Big icons with names (default).
    case standard
    /// iOS "Grandes" icons: even bigger, names hidden like on iPhone.
    case large

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: return "Standard"
        case .large: return "Grandes"
        }
    }

    var subtitle: String {
        switch self {
        case .standard: return "Grandes icônes avec leur nom"
        case .large: return "Icônes encore plus grandes, sans nom (comme sur iPhone)"
        }
    }
}

@MainActor
final class NotesHomePreferences: ObservableObject {
    static let shared = NotesHomePreferences()

    private static let keyDock = "NotesHome22_ShowDock"
    private static let keyLabels = "NotesHome22_ShowLabels"
    private static let keyIconSize = "NotesHome22_IconSize"
    private static let keyHaptics = NotesHomeKeys.haptics
    private static let keyDockBundles = NotesHomeKeys.dockBundles
    private static let keySearchPill = "NotesHome22_SearchPill"

    @Published var showDock: Bool {
        didSet { UserDefaults.standard.set(showDock, forKey: Self.keyDock) }
    }
    /// Only used with the Standard size (Grandes always hides names, like iOS).
    @Published var showLabels: Bool {
        didSet { UserDefaults.standard.set(showLabels, forKey: Self.keyLabels) }
    }
    @Published var iconSize: NotesIconSizePreset {
        didSet { UserDefaults.standard.set(iconSize.rawValue, forKey: Self.keyIconSize) }
    }
    @Published var hapticsEnabled: Bool {
        didSet { UserDefaults.standard.set(hapticsEnabled, forKey: Self.keyHaptics) }
    }
    @Published var showSearchPill: Bool {
        didSet { UserDefaults.standard.set(showSearchPill, forKey: Self.keySearchPill) }
    }
    @Published private(set) var dockBundles: [String] {
        didSet { UserDefaults.standard.set(dockBundles, forKey: Self.keyDockBundles) }
    }

    private init() {
        let d = UserDefaults.standard
        self.showDock = d.object(forKey: Self.keyDock) as? Bool ?? false
        self.showLabels = d.object(forKey: Self.keyLabels) as? Bool ?? true
        self.iconSize = NotesIconSizePreset(rawValue: d.string(forKey: Self.keyIconSize) ?? "") ?? .standard
        self.hapticsEnabled = d.object(forKey: Self.keyHaptics) as? Bool ?? true
        self.showSearchPill = d.object(forKey: Self.keySearchPill) as? Bool ?? true
        self.dockBundles = d.stringArray(forKey: Self.keyDockBundles) ?? []
    }

    /// Names are visible only in Standard size and when the toggle is on.
    var labelsVisible: Bool {
        iconSize == .standard && showLabels
    }

    var maxDockItems: Int {
        UIDevice.current.userInterfaceIdiom == .pad ? 8 : 4
    }

    static func dockKey(for app: LCAppModel) -> String {
        let rel = app.appInfo.relativeBundlePath ?? ""
        return rel.isEmpty ? app.bundleIdentifier : rel
    }

    func isInDock(_ app: LCAppModel) -> Bool {
        dockBundles.contains(Self.dockKey(for: app))
    }

    var isDockFull: Bool {
        dockBundles.count >= maxDockItems
    }

    func toggleDock(_ app: LCAppModel) {
        let key = Self.dockKey(for: app)
        if let idx = dockBundles.firstIndex(of: key) {
            dockBundles.remove(at: idx)
        } else if dockBundles.count < maxDockItems {
            dockBundles.append(key)
            if !showDock { showDock = true }
        }
        NotesHaptics.selection()
    }

    func dockApps(from apps: [LCAppModel]) -> [LCAppModel] {
        var result: [LCAppModel] = []
        for key in dockBundles {
            if let match = apps.first(where: { Self.dockKey(for: $0) == key }) {
                result.append(match)
            }
        }
        return result
    }

    func resetToDefaults() {
        showDock = false
        showLabels = true
        iconSize = .standard
        hapticsEnabled = true
        showSearchPill = true
    }
}

// MARK: - Adaptive Grid Metrics (detects the real available size: iPhone SE 1 → iPad Pro 13", portrait/landscape, Split View, Stage Manager)

struct NotesHomeGridMetrics: Equatable {
    let columns: Int
    let rows: Int
    let iconSize: CGFloat
    let horizontalPadding: CGFloat
    let rowSpacing: CGFloat
    let columnSpacing: CGFloat
    let labelWidth: CGFloat
    let labelFontSize: CGFloat
    let showLabels: Bool
    let isWide: Bool

    var perPage: Int { max(1, columns * rows) }

    var gridItems: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: columnSpacing, alignment: .top), count: max(1, columns))
    }

    var cellHeight: CGFloat {
        iconSize + (showLabels ? labelFontSize * 1.35 + 7 : 0)
    }

    static func make(size: CGSize, preset: NotesIconSizePreset, showLabels: Bool) -> NotesHomeGridMetrics {
        let width = max(size.width, 200)
        let height = max(size.height, 160)
        let isLandscape = width > height * 1.15
        let isWide = width >= 600
        let large = (preset == .large)
        let labels = showLabels && !large

        // Columns: iPhone 4 (portrait) like iOS; landscape / iPad get more.
        var columns: Int
        if !isWide {
            columns = isLandscape ? (width >= 780 ? 7 : 6) : 4
            if large && isLandscape { columns -= 1 }
        } else if isLandscape {
            columns = width >= 1180 ? 8 : (width >= 900 ? 7 : 6)
            if large { columns -= 1 }
        } else {
            columns = width >= 900 ? 6 : 5
            if large { columns -= 1 }
        }
        columns = max(3, columns)

        let padding: CGFloat = isWide ? min(90, width * 0.065) : max(14, min(30, width * 0.058))
        let usable = width - padding * 2
        let cellWidth = usable / CGFloat(columns)

        let factor: CGFloat = large ? 0.90 : 0.78
        let maxIcon: CGFloat = isWide ? (large ? 124 : 100) : (large ? 92 : 76)
        var icon = min(cellWidth * factor, maxIcon)

        let labelFont: CGFloat = isWide ? 13.5 : (width < 350 ? 11 : 12)
        let labelHeight: CGFloat = labels ? labelFont * 1.35 + 7 : 0
        let minRowSpacing: CGFloat = isWide ? 22 : (height < 420 ? 10 : 16)

        // Short screens (iPhone landscape, small split views): keep at least 2 rows visible.
        let minRows = height < 360 ? 2 : 3
        let maxIconForHeight = (height - CGFloat(minRows - 1) * minRowSpacing) / CGFloat(minRows) - labelHeight
        if maxIconForHeight > 30 { icon = min(icon, maxIconForHeight) }
        icon = max(36, icon.rounded())

        let cellHeight = icon + labelHeight
        var rows = Int((height + minRowSpacing) / (cellHeight + minRowSpacing))
        rows = max(1, min(rows, isWide ? 6 : 7))

        // Spread rows over the height like SpringBoard does (but never too airy).
        let free = height - CGFloat(rows) * cellHeight
        let spread = rows > 1 ? free / CGFloat(rows) : minRowSpacing
        let rowSpacing = max(minRowSpacing, min(spread, isWide ? 56 : 34))

        return NotesHomeGridMetrics(
            columns: columns,
            rows: rows,
            iconSize: icon,
            horizontalPadding: padding,
            rowSpacing: rowSpacing,
            columnSpacing: 6,
            labelWidth: max(icon + 6, cellWidth - 4),
            labelFontSize: labelFont,
            showLabels: labels,
            isWide: isWide
        )
    }
}

// MARK: - App Icon helper

struct NotesMiniAppIcon: View {
    @ObservedObject var model: LCAppModel
    let size: CGFloat
    let darkModeIcon: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let useDark = darkModeIcon && colorScheme == .dark
        let image: UIImage = model.appInfo.iconIsDarkIcon(useDark) ?? UIImage(named: "DefaultIcon") ?? UIImage()
        Image(uiImage: image)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fill)
            .scaleEffect(1.10)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.234, style: .continuous))
    }
}

// MARK: - Liquid Glass Dock (optional, off by default)

struct NotesGlassDock: View {
    let apps: [LCAppModel]
    let iconSize: CGFloat
    let darkModeIcon: Bool
    let onLaunch: (LCAppModel) -> Void
    let onRemove: (LCAppModel) -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: max(16, iconSize * 0.36)) {
            ForEach(apps, id: \.self) { app in
                Button {
                    Task { @MainActor in NotesHaptics.light() }
                    onLaunch(app)
                } label: {
                    NotesMiniAppIcon(model: app, size: iconSize, darkModeIcon: darkModeIcon)
                        .shadow(color: Color.black.opacity(0.22), radius: 6, x: 0, y: 3)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button {
                        onLaunch(app)
                    } label: {
                        Label("Ouvrir", systemImage: "play.fill")
                    }
                    Button(role: .destructive) {
                        onRemove(app)
                    } label: {
                        Label("Retirer du Dock", systemImage: "minus.circle")
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
        .notesGlass(RoundedRectangle(cornerRadius: iconSize * 0.42 + 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: iconSize * 0.42 + 14, style: .continuous)
                .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.14 : 0.45), lineWidth: 0.6)
        )
    }
}

// MARK: - Custom Wallpapers (one image for Light mode, one for Dark mode)

enum NotesWallpaperSlot: String, CaseIterable, Identifiable {
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .light: return "Mode clair"
        case .dark: return "Mode sombre"
        }
    }

    var icon: String {
        switch self {
        case .light: return "sun.max.fill"
        case .dark: return "moon.stars.fill"
        }
    }
}

@MainActor
final class NotesWallpaperStore: ObservableObject {
    static let shared = NotesWallpaperStore()

    @Published private(set) var lightImage: UIImage?
    @Published private(set) var darkImage: UIImage?
    @Published var dimInDarkMode: Bool {
        didSet { UserDefaults.standard.set(dimInDarkMode, forKey: "NotesWallpaper22_Dim") }
    }
    /// When only one image is set, use it for both appearances.
    @Published var shareSingleImage: Bool {
        didSet { UserDefaults.standard.set(shareSingleImage, forKey: "NotesWallpaper22_Share") }
    }

    private init() {
        let d = UserDefaults.standard
        dimInDarkMode = d.object(forKey: "NotesWallpaper22_Dim") as? Bool ?? true
        shareSingleImage = d.object(forKey: "NotesWallpaper22_Share") as? Bool ?? false
        lightImage = Self.load(.light)
        darkImage = Self.load(.dark)
    }

    nonisolated static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("NotesWallpapers", isDirectory: true)
    }

    nonisolated static func fileURL(_ slot: NotesWallpaperSlot) -> URL {
        folder.appendingPathComponent("wallpaper_\(slot.rawValue).jpg")
    }

    nonisolated private static func load(_ slot: NotesWallpaperSlot) -> UIImage? {
        guard let data = try? Data(contentsOf: fileURL(slot)) else { return nil }
        return UIImage(data: data)
    }

    var hasAnyImage: Bool { lightImage != nil || darkImage != nil }

    func image(for slot: NotesWallpaperSlot) -> UIImage? {
        slot == .light ? lightImage : darkImage
    }

    /// Image to display for the current appearance (nil = use the gradient theme).
    func displayImage(dark: Bool) -> UIImage? {
        if dark {
            return darkImage ?? (shareSingleImage ? lightImage : nil)
        }
        return lightImage ?? (shareSingleImage ? darkImage : nil)
    }

    /// True when the dark image is borrowed from the light slot (we dim it a bit more).
    func isBorrowed(dark: Bool) -> Bool {
        dark ? (darkImage == nil && lightImage != nil) : (lightImage == nil && darkImage != nil)
    }

    func set(_ image: UIImage, for slot: NotesWallpaperSlot) {
        let prepared = Self.downscale(image, maxPixel: 2800)
        do {
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            if let data = prepared.jpegData(compressionQuality: 0.9) {
                try data.write(to: Self.fileURL(slot), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
        } catch {
            NSLog("[Notes] wallpaper save failed: \(error)")
        }
        if slot == .light { lightImage = prepared } else { darkImage = prepared }
        Task { @MainActor in NotesHaptics.success() }
    }

    func remove(_ slot: NotesWallpaperSlot) {
        try? FileManager.default.removeItem(at: Self.fileURL(slot))
        if slot == .light { lightImage = nil } else { darkImage = nil }
    }

    nonisolated private static func downscale(_ image: UIImage, maxPixel: CGFloat) -> UIImage {
        let pxW = image.size.width * image.scale
        let pxH = image.size.height * image.scale
        let longest = max(pxW, pxH)
        guard longest > maxPixel, longest > 0 else { return image }
        let ratio = maxPixel / longest
        let target = CGSize(width: floor(pxW * ratio), height: floor(pxH * ratio))
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: target, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}

/// Photo picker without any permission prompt (PHPicker, iOS 14+).
struct NotesWallpaperPicker: UIViewControllerRepresentable {
    let onPick: (UIImage?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let onPick: (UIImage?) -> Void
        init(onPick: @escaping (UIImage?) -> Void) { self.onPick = onPick }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            guard let provider = results.first?.itemProvider, provider.canLoadObject(ofClass: UIImage.self) else {
                DispatchQueue.main.async { self.onPick(nil) }
                return
            }
            provider.loadObject(ofClass: UIImage.self) { object, _ in
                let image = object as? UIImage
                DispatchQueue.main.async { self.onPick(image) }
            }
        }
    }
}

/// Full-bleed wallpaper image (fills any screen size without distortion).
struct NotesWallpaperImageView: View {
    let image: UIImage
    var dim: Double = 0

    var body: some View {
        GeometryReader { geo in
            Image(uiImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
                .overlay(Color.black.opacity(dim))
        }
        .ignoresSafeArea()
    }
}

// MARK: - "Nouveautés" Sheet

struct NotesWhatsNewView: View {
    static let currentFeatureVersion = "3.5.7"
    private static let key = "NotesWhatsNew_SeenVersion"

    static var shouldPresent: Bool {
        UserDefaults.standard.string(forKey: key) != currentFeatureVersion
    }

    static func markPresented() {
        UserDefaults.standard.set(currentFeatureVersion, forKey: key)
    }

    let onClose: () -> Void

    private struct Feature: Identifiable {
        let id = UUID()
        let icon: String
        let color: Color
        let title: String
        let detail: String
    }

    private let features: [Feature] = [
        Feature(icon: "shield.lefthalf.filled", color: .blue, title: "Mode runner (SP-1) : Note's reste éveillé en arrière-plan comme le runner XCTest",
                detail: "Le mode runner se figeait juste après « démarrage du test iCTRL testStartServer » : iCTRL met son application en arrière-plan (UIApplication suspend) dès le chargement du module, et iOS suspendait Note's — serveur 8200 et sonde gelés. Note's prend maintenant la même assertion anti-suspension que le runner XCTest officiel (BKSProcessAssertion PreventSuspend + tâche de fond UIKit, mode d'arrière-plan continu), n'autorise suspend() que si cette assertion est valide et redemande l'autorisation des notifications avant le test (nécessaire pour approuver l'association iCTRL). Le diagnostic recopie en direct le journal iCTRL persisté (Library/Logs/iCTRL/ictrl-AAAA-MM-JJ.log), garde toutes les lignes même quand le thread principal est occupé et prolonge la sonde du port 8200 jusqu'à 5 minutes."),
        Feature(icon: "map.fill", color: .green, title: "Simulation GPS hors ligne complète : carte + itinéraires + limitations",
                detail: "Télécharger une carte dans Simulation GPS enregistre maintenant TOUT ce qu'il faut pour que l'itinéraire et la simulation de position marchent en mode avion : toutes les tuiles de la zone sur toute la plage de zoom (aucune troncature, zoom jusqu'à 17, sur-zoom automatique au-delà), le réseau routier OpenStreetMap complet (rues, chemins, sens uniques, accès, limitations de vitesse) et les limitations de vitesse. Les itinéraires (voiture, à pied, détours de distance minimale) sont calculés hors ligne par un moteur A* intégré quand OSRM/MapKit sont injoignables ; un bouton « Compléter » ajoute le réseau routier aux zones déjà téléchargées. Le popup de localisation propose maintenant « Toujours autoriser » et « Autoriser quand l'app est active » (iOS confirme ensuite son propre choix)."),
        Feature(icon: "wrench.and.screwdriver.fill", color: .orange, title: "Mode runner (SP-1) : suite XCTest configurée et test iCTRL lancé sur iOS 26/27",
                detail: "Le mode runner échouait sur iPhone récent : la suite XCTest du module iCTRL était créée avec 0 test, donc testStartServer n'était jamais exécuté et le port 8200 ne répondait pas. Note's pose maintenant une configuration XCTest active (module, bundle de test, application cible, mode UI, filtre XCTTestIdentifier « testStartServer ») puis construit la suite par toutes les voies d'XCTest (testSuiteForTestConfiguration:, testSuiteForBundlePath:, classe de test explicite) ; en dernier recours, il appelle directement la méthode testStartServer du module. Le diagnostic montre la classe trouvée, +testInvocations, la configuration posée, la voie retenue et le journal de debug interne d'XCTest."),
        Feature(icon: "square.and.arrow.down.on.square", color: .orange, title: "Multiples Note's : noms distincts, téléchargement direct et survie fiabilisée",
                detail: "Les copies Note's 2 et Note's 3 s'appellent enfin « Note's 2 » et « Note's 3 » sur l'écran d'accueil : les 39 fichiers de langue InfoPlist.strings qui imposaient « Note's » sont réécrits pour chaque variante. Dans Multiples Note's, un appui sur Note's 2 ou Note's 3 lit le lien actuel dans la source (apps.json), télécharge l'IPA dans les données temporaires de Note's avec la progression, puis ouvre la feuille de partage iOS (Enregistrer dans Fichiers, SideStore…) sans navigateur externe. Quand la survie multi-instance réveille Note's 2 puis Note's 3, chaque variante revient toute seule sur Note's après ~2,5 s. Enfin, le secours récupère le fichier d'appairage de la variante qui pilote via le relais local (127.0.0.1, pendant la session) et relance la reprise dès qu'il l'a : l'itinéraire doit continuer quand Note's est tuée."),
        Feature(icon: "wifi", color: .teal, title: "Contrôle à distance depuis un PC du même Wi-Fi (/remote)",
                detail: "Le serveur local de Note's écoute maintenant aussi sur le Wi-Fi (réglage « Accès depuis le réseau local (Wi-Fi) », activé par défaut, désactivable) : depuis un PC ou un Mac du même réseau, ouvre http://<ip de l'iPhone>:8201/remote (le lien et le jeton sont affichés dans Outils › Contrôle à distance ; le bouton « Copier le lien PC » copie le lien complet avec le jeton). Le jeton reste exigé pour toutes les actions. L'interface /remote est sur le port 8201 pour Note's (8211, 8221, 8231 pour les autres variantes) ; le port 8200 est le serveur interne du moteur iCTRL (JSON-RPC), il n'a pas /remote."),
        Feature(icon: "doc.on.doc.fill", color: .blue, title: "Copier et exporter tous les journaux et diagnostics",
                detail: "Chaque écran qui affiche un journal ou un diagnostic a maintenant des boutons « Copier » et « Exporter » : Console › App et Système, mode runner SP-1, diagnostic du socle natif, journal du translation layer Android, journal de macro, dernier essai JIT, Diagnostic JIT-Less, entitlements, journal des tentatives de déverrouillage, erreurs GPS et de connexion, diagnostic d'appairage, étapes de lancement Android et survie multi-instance. « Exporter » crée un fichier .txt daté et ouvre la feuille de partage (Fichiers, AirDrop, Mail…). Le mode runner SP-1 charge aussi les frameworks XCTest de la DDI grâce aux chemins de recherche @rpath (/System/Developer/usr/lib) et reconnaît le suffixe ajouté par SideStore au bundle id."),
        Feature(icon: "figure.run", color: .orange, title: "Mode runner (SP-1) : Note's héberge lui-même le moteur iCTRL",
                detail: "Build d'essai SP-1 (sans publication) : dans Outils › Contrôle à distance, « Démarrer le mode runner (SP-1) » ouvre la session XCTest depuis Note's lui-même (DDI montée), charge le module iCTRL officiel embarqué dans PlugIns/iCTRLUITests.xctest et démarre le serveur 127.0.0.1:8200 dans le processus de Note's : aucune seconde app à installer, plus d'ouverture de SideStore. iOS demande le code de l'iPhone (ou « Automation Mode ») une fois ; quand le port 8200 répond, tire la notification iCTRL et appuie sur « Autoriser ». Les lignes de diagnostic (lanceur, session, frameworks, erreurs testmanagerd, sonde :8200) sont dans la section et dans Console › App."),
        Feature(icon: "wand.and.stars", color: .indigo, title: "Moteur iCTRL : installation et démarrage automatiques au premier lancement",
                detail: "Le moteur iCTRL est déjà inclus dans Note's ; au premier lancement, Note's ouvre maintenant SideStore tout seul sur l'installation du runner (« Install »). Au retour dans Note's, plus rien à chercher : Note's prépare la DDI, démarre le moteur et lance l'association automatiquement (tire la notification iCTRL puis « Autoriser »). iOS impose que le moteur soit une app XCUITest signée à part : l'appui sur « Install » dans SideStore reste le seul geste en plus de l'installation de Note's. Les boutons de Outils › Contrôle à distance restent disponibles pour recommencer à la main."),
        Feature(icon: "hand.tap.fill", color: .indigo, title: "Contrôle à distance : boutons refaits et arrêt du serveur local réparé",
                detail: "Les boutons de Outils › Contrôle à distance sont maintenant des tuiles pleine largeur ou en grille à 2 colonnes, avec des libellés sur une ligne (fini le texte cassé verticalement). « Arrêter le serveur local » arrête vraiment le serveur : Note's n'ouvre plus qu'un seul écouteur à la fois, donc le port 127.0.0.1 est libéré et ne répond plus. « Ouvrir /remote » et « Installer le moteur iCTRL » attendent que le serveur écoute avant d'agir."),
        Feature(icon: "shippingbox.fill", color: .teal, title: "Moteur iCTRL embarqué : touchers, saisie et arbre sans rien télécharger",
                detail: "Le runner XCUITest « iCTRLUITests-Runner » (iCTRL, OpenMinis, Apache-2.0, v1.98.16) est maintenant INCLUS dans Note's. Dans Outils › Contrôle à distance › Moteur iCTRL : « Installer le moteur iCTRL » envoie l'IPA embarquée à SideStore (il la signe, y compris son test imbriqué, et l'installe), « Monter la DDI » prépare testmanagerd avec le tunnel de Note's (LocalDevVPN connecté + fichier d'appairage), puis « Démarrer le moteur » et « Associer ». Tout se fait depuis Note's, sans téléchargement. L'interface /remote a les mêmes boutons (Installer le moteur, Monter la DDI)."),
        Feature(icon: "hand.tap.fill", color: .teal, title: "iCTRL : touchers, glissements, saisie et arbre d'accessibilité",
                detail: "Note's pilote maintenant le moteur iCTRL (le runner XCUITest « iCTRLUITests-Runner », à installer une fois avec SideStore et à démarrer) : touchers, glissements, saisie de texte, bouton Maison, liste des apps et arbre d'accessibilité. Dans /remote, un pavé tactile envoie le toucher au même endroit sur l'écran ; chaque geste peut être enregistré dans une macro. iOS réserve ces droits au runner de test, Note's ne peut pas les exécuter lui-même : il relaie les commandes (Outils › Contrôle à distance › Moteur iCTRL, bouton « Associer »). Le serveur local de Note's passe sur 8201 (8211, 8221, 8231 pour les autres variantes) pour laisser 8200 au moteur iCTRL."),
        Feature(icon: "shield.checkered", color: .green, title: "Survie multi-instance : relais local entre les Note's",
                detail: "La survie ne dépend plus de l'App Group (qui manque quand les variantes sont signées séparément) : chaque Note's expose sa session GPS sur 127.0.0.1 (port fixe par variante) et les autres variantes l'interrogent chaque seconde. Si l'app qui pilote est tuée, une variante de secours reprend au même endroit (position tenue, ou itinéraire depuis le dernier point atteint) ; un Stop explicite arrête tout le monde. L'écran Outils › Survie multi-instance affiche le canal utilisé (« Relais local (127.0.0.1:18300) ») et les secours actifs."),
        Feature(icon: "rectangle.inset.filled", color: .orange, title: "Translation layer : la barre blanche au bord de l'app corrigée",
                detail: "Les apps Android qui peignent tout l'écran (Flutter, comme Le Quart d'Heure Maths) montraient parfois une barre blanche au bord droit : le fond blanc de la fenêtre Android restait visible à côté de la surface de l'app. Le compositeur efface maintenant cette bande dès que l'image de l'app couvre tout l'écran. Si elle revient, le journal du translation layer donne les tailles en cause (notes.tl.view.v4)."),
        Feature(icon: "safari.fill", color: .teal, title: "iCTRL : serveur local automatique et interface /remote",
                detail: "Le serveur local de Note's (127.0.0.1:8200) démarre maintenant tout seul avec l'app et reste joignable quand tu passes dans Safari grâce à l'audio silencieux. Le bouton « Ouvrir /remote » lance l'interface : capture d'écran en direct, liste des apps et des processus, ouverture d'une app, fermeture d'un processus, orientation. Le serveur n'écoute que sur cet iPhone (127.0.0.1) et demande le jeton affiché dans l'app."),
        Feature(icon: "record.circle", color: .purple, title: "Macros enregistrées depuis /remote",
                detail: "Dans l'interface /remote, coche « Enregistrer la macro » puis utilise les boutons de contrôle : chaque action (ouvrir une app, attendre, capture, fermer un processus) s'ajoute à la macro. Nomme-la, choisis N fois ou en boucle, enregistre, puis lance ou arrête. Les macros restent aussi lançables depuis l'app (Outils › Contrôle à distance › Macros iCTRL)."),
        Feature(icon: "shield.checkered", color: .green, title: "Survie multi-instance dans le menu Outils",
                detail: "L'écran « Survie multi-instance » est maintenant directement dans l'onglet Outils (section Survie) : variante, registre partagé, tâche, pilote, rôle et secours actifs. Le registre utilise le conteneur App Group de Note's (le même pour toutes les variantes) et chaque variante importe toute seule le fichier d'appairage depuis SideStore si besoin, pour que Note's 2 puisse vraiment reprendre le GPS."),
        Feature(icon: "rectangle.inset.filled", color: .orange, title: "Translation layer : plus de barre blanche au lancement",
                detail: "Les apps Android (surtout Flutter, comme Le Quart d'Heure Maths) affichaient parfois une barre blanche au bord droit au lancement : l'app démarrait avec une taille d'écran pas encore définitive. Note's attend maintenant la taille finale de la fenêtre pour lancer le moteur Java, et le compositeur adapte l'affichage à la taille réelle de la vue au lieu de laisser une bande non peinte."),
        Feature(icon: "dot.radiowaves.left.and.right", color: .teal, title: "iCTRL — moteur, serveur local et macros",
                detail: "Capture d'écran, liste des apps et des processus, lancement, arrêt et orientation depuis Outils › Contrôle à distance (iCTRL). Les macros « notes.macro/1 » enchaînent les étapes en boucle ou N fois. Les touchers et glissements à distance ne sont pas encore disponibles : la bibliothèque utilisée n'a pas de client HID."),
        Feature(icon: "square.stack.3d.up.fill", color: .indigo, title: "Note's 2 et Note's 3 à jour",
                detail: "Les trois variantes de Note's (Note's, Note's 2 et Note's 3) sont construites du même code et publiées ensemble à chaque version : installe celle que tu veux, ou les trois."),
        Feature(icon: "textformat.size", color: .blue, title: "Translation layer : texte net et qualité réglable",
                detail: "Le translation layer dessine maintenant à la résolution native de l'écran (3× sur iPhone Pro) au lieu de 2× agrandi par iOS : le texte des apps Android est net. Un menu Qualité dans la barre du translation layer choisit Native (défaut), 2×, 1,5× ou 1× pour les jeux lourds."),
        Feature(icon: "character.cursor.ibeam", color: .purple, title: "Rendu Android plus fidèle",
                detail: "Polices variables Roboto : toutes les graisses et l'italique sont appliqués. Les retours à la ligne tiennent compte de l'espacement des lettres. Deux correctifs du runtime (strerror_r pour OpenSSL, readdir_r pour les listes de fichiers) améliorent la compatibilité des apps."),
        Feature(icon: "exclamationmark.triangle", color: .orange, title: "Messages clairs pour les APK non pris en charge",
                detail: "Un APK x86/MIPS ou une application web (Capacitor, Cordova) affiche une explication nette, à la place d'un échec sec. Le code ARM 32 bits est traduit et les apps Java tournent sur le runtime Java : ces cas restent pris en charge.")
    ]

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Nouveautés")
                            .font(.system(size: 32, weight: .heavy, design: .rounded))
                        Text("Note's \(NotesVersion.short)")
                            .font(.system(size: 17, weight: .semibold, design: .rounded))
                            .foregroundColor(NotesPalette.accent)
                    }
                    .padding(.top, 8)

                    ForEach(features) { feature in
                        HStack(alignment: .top, spacing: 14) {
                            Image(systemName: feature.icon)
                                .font(.system(size: 19, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(width: 42, height: 42)
                                .background(feature.color, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(feature.title.loc)
                                    .font(.system(size: 16, weight: .semibold))
                                Text(feature.detail.loc)
                                    .font(.system(size: 14))
                                    .foregroundColor(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }

                    Button {
                        NotesHaptics.success()
                        onClose()
                    } label: {
                        Text("Continuer")
                            .font(.system(size: 17, weight: .semibold, design: .rounded))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 15)
                            .background(NotesPalette.accentGradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .padding(.top, 8)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 28)
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Fermer") { onClose() }
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }
}

// MARK: - Advanced Security Screen

struct NotesAdvancedSecurityView: View {
    @ObservedObject private var security = NotesSecurityManager.shared
    @State private var confirmClear = false

    private static let logFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateStyle = .medium
        f.timeStyle = .medium
        return f
    }()

    var body: some View {
        List {
            Section {
                Toggle(isOn: $security.hideWhenScreenCaptured) {
                    rowLabel(icon: "record.circle", color: .red, title: "Masquer pendant l'enregistrement d'écran")
                }
                .tint(NotesPalette.accent)

                Toggle(isOn: $security.lockOnScreenshot) {
                    rowLabel(icon: "camera.viewfinder", color: .indigo, title: "Verrouiller après une capture d'écran")
                }
                .tint(NotesPalette.accent)
                .disabled(!security.hasPasscodeConfigured)
            } header: {
                Text("Protection de l'écran")
            } footer: {
                Text("Le contenu de Note's est recouvert dès qu'un enregistrement, une recopie AirPlay ou un partage d'écran est détecté. Le verrouillage après capture nécessite un code secret.")
            }

            Section {
                Toggle(isOn: $security.escalatingLockoutEnabled) {
                    rowLabel(icon: "hourglass", color: .orange, title: "Délai progressif après erreurs")
                }
                .tint(NotesPalette.accent)

                Toggle(isOn: $security.intrusionJournalEnabled) {
                    rowLabel(icon: "list.bullet.rectangle.portrait.fill", color: .blue, title: "Journal des tentatives")
                }
                .tint(NotesPalette.accent)

                if let last = security.lastSuccessfulUnlock {
                    HStack {
                        rowLabel(icon: "checkmark.shield.fill", color: .green, title: "Dernier déverrouillage")
                        Spacer()
                        Text(Self.logFormatter.string(from: last))
                            .font(.system(size: 13))
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.trailing)
                    }
                }
            } header: {
                Text("Tentatives de déverrouillage")
            } footer: {
                Text("Après 5 codes erronés, la saisie est bloquée 30 s, puis 1, 2, 5 et 15 minutes. Si « Code erroné ouvre Notes » est actif sur le clavier principal, le leurre s'ouvre à la place pour rester discret.")
            }

            Section {
                if security.intrusionLog.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundColor(.green)
                        Text("Aucune tentative échouée enregistrée.")
                            .foregroundColor(.secondary)
                    }
                } else {
                    ForEach(Array(security.intrusionLog.prefix(50).enumerated()), id: \.offset) { _, date in
                        HStack(spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(.orange)
                                .font(.system(size: 13))
                            Text(Self.logFormatter.string(from: date))
                                .font(.system(size: 14, design: .rounded))
                        }
                    }
                    DiagnosticActionsRow(text: intrusionLogText, name: "journal-tentatives")
                    Button(role: .destructive) {
                        confirmClear = true
                    } label: {
                        Label("Effacer le journal", systemImage: "trash")
                    }
                }
            } header: {
                HStack {
                    Text("Journal")
                    Spacer()
                    if !security.intrusionLog.isEmpty {
                        Text("\(security.intrusionLog.count)")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Sécurité avancée")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Effacer le journal ?", isPresented: $confirmClear) {
            Button("Effacer", role: .destructive) { security.clearIntrusionLog() }
            Button("Annuler", role: .cancel) {}
        }
    }

    private var intrusionLogText: String {
        var lines = ["Journal des tentatives d'accès — Note's"]
        lines.append(contentsOf: security.intrusionLog.map { Self.logFormatter.string(from: $0) })
        return lines.joined(separator: "\n")
    }

    private func rowLabel(icon: String, color: Color, title: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 29, height: 29)
                .background(color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text(title.loc)
                .font(.system(size: 16))
                .foregroundColor(.primary)
        }
    }
}

// MARK: - Home Screen Customization Screen

struct NotesHomeCustomizationView: View {
    @ObservedObject private var prefs = NotesHomePreferences.shared
    @ObservedObject private var wallpapers = NotesWallpaperStore.shared
    @ObservedObject private var security = NotesSecurityManager.shared
    @Environment(\.colorScheme) private var colorScheme

    @State private var pickingSlot: NotesWallpaperSlot? = nil

    var body: some View {
        List {
            // Live preview of both appearances
            Section {
                HStack(spacing: 14) {
                    ForEach(NotesWallpaperSlot.allCases) { slot in
                        wallpaperPreview(slot)
                    }
                }
                .padding(.vertical, 6)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
            } header: {
                Text("Fond d'écran")
            } footer: {
                Text("Choisissez n'importe quelle image de votre photothèque, une pour le mode clair et une pour le mode sombre. Aucune autorisation d'accès aux photos n'est demandée.")
            }

            Section {
                ForEach(NotesWallpaperSlot.allCases) { slot in
                    Button {
                        pickingSlot = slot
                    } label: {
                        rowLabel(icon: slot.icon, color: slot == .light ? .orange : .indigo,
                                 title: wallpapers.image(for: slot) == nil
                                    ? (slot == .light ? "Choisir l'image du mode clair" : "Choisir l'image du mode sombre")
                                    : (slot == .light ? "Changer l'image du mode clair" : "Changer l'image du mode sombre"))
                    }
                    if wallpapers.image(for: slot) != nil {
                        Button(role: .destructive) {
                            withAnimation { wallpapers.remove(slot) }
                        } label: {
                            rowLabel(icon: "trash.fill", color: .red, title: slot == .light ? "Retirer l'image du mode clair" : "Retirer l'image du mode sombre")
                        }
                    }
                }

                Toggle(isOn: $wallpapers.shareSingleImage) {
                    rowLabel(icon: "circle.lefthalf.filled", color: .gray, title: "Même image si une seule est choisie")
                }
                .tint(NotesPalette.accent)

                Toggle(isOn: $wallpapers.dimInDarkMode) {
                    rowLabel(icon: "moon.fill", color: .purple, title: "Assombrir en mode sombre")
                }
                .tint(NotesPalette.accent)

                Picker(selection: $security.wallpaperTheme) {
                    ForEach(NotesWallpaperTheme.allCases) { theme in
                        Text(theme.title.loc).tag(theme)
                    }
                } label: {
                    rowLabel(icon: "paintpalette.fill", color: .pink, title: "Dégradé (sans image)")
                }
            }

            Section {
                ForEach(NotesIconSizePreset.allCases) { preset in
                    Button {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                            prefs.iconSize = preset
                        }
                        Task { @MainActor in NotesHaptics.selection() }
                    } label: {
                        HStack(spacing: 14) {
                            iconSizeSample(preset)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(LocalizedStringKey(preset.title))
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundColor(.primary)
                                Text(LocalizedStringKey(preset.subtitle))
                                    .font(.system(size: 13))
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            if prefs.iconSize == preset {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 21))
                                    .foregroundColor(NotesPalette.accent)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                if prefs.iconSize == .standard {
                    Toggle(isOn: $prefs.showLabels) {
                        rowLabel(icon: "textformat", color: .gray, title: "Noms sous les icônes")
                    }
                    .tint(NotesPalette.accent)
                }
            } header: {
                Text("Icônes")
            } footer: {
                Text("« Grandes » agrandit encore les icônes et masque leur nom, comme l'option Grandes icônes de l'iPhone. La grille s'adapte automatiquement à la taille de l'écran (iPhone, iPad, paysage, Split View).")
            }

            Section {
                Toggle(isOn: $prefs.showDock) {
                    rowLabel(icon: "dock.rectangle", color: .blue, title: "Dock de favoris")
                }
                .tint(NotesPalette.accent)

                Toggle(isOn: $prefs.showSearchPill) {
                    rowLabel(icon: "magnifyingglass", color: .teal, title: "Bouton Rechercher")
                }
                .tint(NotesPalette.accent)

                Toggle(isOn: $prefs.hapticsEnabled) {
                    rowLabel(icon: "waveform", color: .pink, title: "Retours haptiques")
                }
                .tint(NotesPalette.accent)
            } header: {
                Text("Écran d'accueil")
            } footer: {
                Text("Ajoutez une app au Dock par un appui long sur son icône › « Ajouter au Dock ».")
            }

            Section {
                Button(role: .destructive) {
                    prefs.resetToDefaults()
                } label: {
                    Label("Réinitialiser l'écran d'accueil", systemImage: "arrow.counterclockwise")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Écran d'accueil")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $pickingSlot) { slot in
            NotesWallpaperPicker { image in
                if let image {
                    wallpapers.set(image, for: slot)
                }
                pickingSlot = nil
            }
            .ignoresSafeArea()
        }
    }

    private func wallpaperPreview(_ slot: NotesWallpaperSlot) -> some View {
        let dark = (slot == .dark)
        let image = wallpapers.displayImage(dark: dark)
        return VStack(spacing: 8) {
            // The tile size is defined ONLY by this Color.clear (half of the row
            // width, real phone-like aspect). The content lives in an overlay so
            // a filled image can never inflate the list row.
            Color.clear
                .aspectRatio(0.462, contentMode: .fit)
                .overlay(
                    ZStack {
                        if let image {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFill()
                                .overlay(Color.black.opacity(dark && wallpapers.dimInDarkMode ? 0.28 : 0))
                        } else {
                            NotesAmbientWallpaper()
                                .environment(\.colorScheme, dark ? .dark : .light)
                        }
                        // Mini grid preview
                        VStack(spacing: 7) {
                            ForEach(0..<3, id: \.self) { _ in
                                HStack(spacing: 7) {
                                    ForEach(0..<4, id: \.self) { _ in
                                        RoundedRectangle(cornerRadius: prefs.iconSize == .large ? 5 : 4, style: .continuous)
                                            .fill(Color.white.opacity(0.85))
                                            .frame(width: prefs.iconSize == .large ? 17 : 14, height: prefs.iconSize == .large ? 17 : 14)
                                            .shadow(color: .black.opacity(0.2), radius: 1, x: 0, y: 1)
                                    }
                                }
                            }
                            Spacer(minLength: 0)
                            Capsule()
                                .fill(Color.white.opacity(0.35))
                                .frame(width: 44, height: 9)
                        }
                        .padding(.top, 22)
                        .padding(.bottom, 10)
                    }
                )
                // Clip on the BASE view: the tile bounds are the Color.clear
                // frame, so the filled image can never draw outside its tile
                // (clipping inside the overlay used the inflated image bounds).
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                )
                .onTapGesture { pickingSlot = slot }

            Label(LocalizedStringKey(slot.title), systemImage: slot.icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.secondary)
        }
    }

    private func iconSizeSample(_ preset: NotesIconSizePreset) -> some View {
        let side: CGFloat = preset == .large ? 40 : 32
        return RoundedRectangle(cornerRadius: side * 0.234, style: .continuous)
            .fill(NotesPalette.accentGradient)
            .frame(width: side, height: side)
            .overlay(
                Image(systemName: "app.fill")
                    .font(.system(size: side * 0.42, weight: .semibold))
                    .foregroundColor(.white)
            )
            .frame(width: 44)
    }

    private func rowLabel(icon: String, color: Color, title: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 29, height: 29)
                .background(color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text(LocalizedStringKey(title))
                .font(.system(size: 16))
                .foregroundColor(.primary)
        }
    }
}

// MARK: - Storage Overview & Cleaner

struct NotesStorageCleanerView: View {
    private struct Bucket: Identifiable {
        let id: String
        let title: String
        let icon: String
        let color: Color
        let url: URL
        var bytes: Int64?
    }

    @State private var buckets: [Bucket] = []
    @State private var tempBytes: Int64? = nil
    @State private var isComputing = false
    @State private var cleanedMessage: String? = nil

    var body: some View {
        List {
            Section {
                if buckets.isEmpty {
                    HStack {
                        ProgressView()
                        Text("Analyse en cours…").foregroundColor(.secondary)
                    }
                } else {
                    storageBar
                        .listRowInsets(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
                    ForEach(buckets) { bucket in
                        HStack(spacing: 12) {
                            Image(systemName: bucket.icon)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(width: 29, height: 29)
                                .background(bucket.color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            Text(bucket.title.loc)
                            Spacer()
                            if let bytes = bucket.bytes {
                                Text(Self.format(bytes))
                                    .foregroundColor(.secondary)
                                    .font(.system(size: 14, design: .rounded))
                            } else {
                                ProgressView()
                            }
                        }
                    }
                }
            } header: {
                Text("Espace utilisé par Note's")
            }

            Section {
                HStack {
                    Label("Fichiers temporaires", systemImage: "trash.circle.fill")
                    Spacer()
                    if let tempBytes {
                        Text(Self.format(tempBytes))
                            .foregroundColor(.secondary)
                    } else {
                        ProgressView()
                    }
                }
                Button {
                    cleanTemporaryFiles()
                } label: {
                    Label("Vider les fichiers temporaires", systemImage: "sparkles")
                }
                .disabled(isComputing)
            } header: {
                Text("Nettoyage")
            } footer: {
                Text(cleanedMessage ?? "Supprime les IPA téléchargées et extraites restées dans le dossier temporaire. Vos apps et leurs données ne sont jamais touchées.")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Nettoyage")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { refresh() }
    }

    private var storageBar: some View {
        let total = max(1, buckets.reduce(Int64(0)) { $0 + ($1.bytes ?? 0) })
        return VStack(alignment: .leading, spacing: 8) {
            Text(Self.format(total))
                .font(.system(size: 22, weight: .bold, design: .rounded))
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(buckets) { bucket in
                        let fraction = CGFloat(Double(bucket.bytes ?? 0) / Double(total))
                        Rectangle()
                            .fill(bucket.color)
                            .frame(width: max(0, geo.size.width * fraction))
                    }
                    Spacer(minLength: 0)
                }
                .clipShape(Capsule())
            }
            .frame(height: 10)
            .background(Color.primary.opacity(0.08), in: Capsule())
        }
    }

    private func refresh() {
        guard !isComputing else { return }
        isComputing = true
        let initial: [Bucket] = [
            Bucket(id: "apps", title: "Applications", icon: "square.grid.2x2.fill", color: .orange, url: LCPath.bundlePath, bytes: nil),
            Bucket(id: "data", title: "Données des apps", icon: "folder.fill", color: .blue, url: LCPath.dataPath, bytes: nil),
            Bucket(id: "group", title: "Groupes d'apps", icon: "person.3.fill", color: .purple, url: LCPath.appGroupPath, bytes: nil),
            Bucket(id: "tweaks", title: "Tweaks", icon: "wrench.and.screwdriver.fill", color: .gray, url: LCPath.tweakPath, bytes: nil)
        ]
        if buckets.isEmpty { buckets = initial }
        let urls = initial.map { $0.url }
        let tmpURL = FileManager.default.temporaryDirectory
        DispatchQueue.global(qos: .utility).async {
            let sizes = urls.map { NotesDiskUsage.directorySize($0) }
            let tmp = NotesDiskUsage.directorySize(tmpURL)
            DispatchQueue.main.async {
                var updated = initial
                for i in updated.indices { updated[i].bytes = sizes[i] }
                buckets = updated
                tempBytes = tmp
                isComputing = false
            }
        }
    }

    private func cleanTemporaryFiles() {
        isComputing = true
        let tmpURL = FileManager.default.temporaryDirectory
        DispatchQueue.global(qos: .utility).async {
            let before = NotesDiskUsage.directorySize(tmpURL)
            let fm = FileManager.default
            if let items = try? fm.contentsOfDirectory(at: tmpURL, includingPropertiesForKeys: nil, options: []) {
                for item in items {
                    try? fm.removeItem(at: item)
                }
            }
            let after = NotesDiskUsage.directorySize(tmpURL)
            DispatchQueue.main.async {
                tempBytes = after
                isComputing = false
                cleanedMessage = "\(NotesDiskUsage.format(max(0, before - after))) libérés."
                Task { @MainActor in
                    NotesHaptics.success()
                }
            }
        }
    }

    private static func format(_ bytes: Int64) -> String {
        NotesDiskUsage.format(bytes)
    }
}

enum NotesDiskUsage {
    static func directorySize(_ url: URL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isRegularFileKey],
            options: [],
            errorHandler: { _, _ in true }
        ) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isRegularFileKey]),
                  values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        return total
    }

    static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

// MARK: - Version comparison (Sources updates)

enum NotesVersionCompare {
    /// Returns true when `candidate` is strictly newer than `installed` ("1.10.2" > "1.9").
    static func isNewer(_ candidate: String, than installed: String) -> Bool {
        let a = components(candidate)
        let b = components(installed)
        guard !a.isEmpty, !b.isEmpty else { return false }
        let count = max(a.count, b.count)
        for i in 0..<count {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    private static func components(_ version: String) -> [Int] {
        var result: [Int] = []
        var current = ""
        for ch in version {
            if ch.isNumber {
                current.append(ch)
            } else if ch == "." || ch == "-" || ch == " " {
                if !current.isEmpty {
                    result.append(Int(current) ?? 0)
                    current = ""
                }
                if ch != "." { break }
            } else {
                if !current.isEmpty {
                    result.append(Int(current) ?? 0)
                    current = ""
                }
                break
            }
        }
        if !current.isEmpty { result.append(Int(current) ?? 0) }
        return result
    }
}
