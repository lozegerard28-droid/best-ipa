//
//  LiquidGlassDock.swift
//  Note's
//
//  Exact Native Apple iOS 26 UITabBarController ("Liquid Glass Apple de base" — Identical to calcul'ette)
//

import SwiftUI
import UIKit

/// Hosts the 4 tabs (Apps, Sources, Tweaks, Réglages) inside a genuine UIKit UITabBarController
/// configured identically to calcul'ette's TabBarController_V37 so iOS 26 renders Apple's native
/// hardware Liquid Glass tab bar, morphing glass lens cursor, and scroll-edge refraction.
struct NativeAppleLiquidGlassTabShell: UIViewControllerRepresentable {
    @Binding var selectedTab: LCTabIdentifier
    let isSecondaryLC: Bool
    let sharedModel: SharedModel
    let sortManager: LCAppSortManager
    let downloadHelper: DownloadHelper
    let sceneDelegate: SceneDelegate

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> NativeNotesTabBarController {
        let controller = NativeNotesTabBarController(
            isSecondaryLC: isSecondaryLC,
            sharedModel: sharedModel,
            sortManager: sortManager,
            downloadHelper: downloadHelper,
            sceneDelegate: sceneDelegate,
            onTabSelected: { newTab in
                if context.coordinator.parent.selectedTab != newTab {
                    context.coordinator.parent.selectedTab = newTab
                }
            }
        )
        controller.syncSelectedTab(selectedTab)
        return controller
    }

    func updateUIViewController(_ uiViewController: NativeNotesTabBarController, context: Context) {
        context.coordinator.parent = self
        uiViewController.syncSelectedTab(selectedTab)
        uiViewController.refreshAppearance()
    }

    final class Coordinator {
        var parent: NativeAppleLiquidGlassTabShell
        init(parent: NativeAppleLiquidGlassTabShell) {
            self.parent = parent
        }
    }
}

final class NativeNotesTabBarController: UITabBarController, UITabBarControllerDelegate {
    private let isSecondaryLC: Bool
    private let sharedModel: SharedModel
    private let sortManager: LCAppSortManager
    private let downloadHelper: DownloadHelper
    private let sceneDelegate: SceneDelegate
    private let onTabSelected: (LCTabIdentifier) -> Void

    private var orderedIdentifiers: [LCTabIdentifier] = []

    init(
        isSecondaryLC: Bool,
        sharedModel: SharedModel,
        sortManager: LCAppSortManager,
        downloadHelper: DownloadHelper,
        sceneDelegate: SceneDelegate,
        onTabSelected: @escaping (LCTabIdentifier) -> Void
    ) {
        self.isSecondaryLC = isSecondaryLC
        self.sharedModel = sharedModel
        self.sortManager = sortManager
        self.downloadHelper = downloadHelper
        self.sceneDelegate = sceneDelegate
        self.onTabSelected = onTabSelected
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        delegate = self
        setupTabs()
        refreshAppearance()
    }

    private func setupTabs() {
        var controllers: [UIViewController] = []
        var ids: [LCTabIdentifier] = []

        // 1. Apps (SpringBoard Home Screen Grid)
        let appsRoot = SpringBoardAppsView()
            .environmentObject(sharedModel)
            .environmentObject(sortManager)
            .environmentObject(downloadHelper)
            .environmentObject(sceneDelegate)
        let appsVC = UIHostingController(rootView: appsRoot)
        appsVC.view.backgroundColor = .clear
        appsVC.tabBarItem = UITabBarItem(
            title: NSLocalizedString("Apps", comment: ""),
            image: UIImage(systemName: "square.grid.2x2"),
            selectedImage: UIImage(systemName: "square.grid.2x2.fill")
        )
        // Ensure Apps view is loaded so 1-tap IPA installation from Sources is always listening
        appsVC.loadViewIfNeeded()
        controllers.append(appsVC)
        ids.append(.apps)

        if !isSecondaryLC {
            // 2. Sources (App Store Catalog)
            let sourcesRoot = ModernSourcesView()
                .environmentObject(sharedModel)
                .environmentObject(downloadHelper)
                .environmentObject(sceneDelegate)
            let sourcesVC = UIHostingController(rootView: sourcesRoot)
            sourcesVC.view.backgroundColor = .clear
            sourcesVC.tabBarItem = UITabBarItem(
                title: NSLocalizedString("Sources", comment: ""),
                image: UIImage(systemName: "sparkles.rectangle.stack"),
                selectedImage: UIImage(systemName: "sparkles.rectangle.stack.fill")
            )
            controllers.append(sourcesVC)
            ids.append(.sources)

            // 3. Tweaks (Dynamic Libraries Studio)
            let tweaksRoot = ModernTweaksView()
                .environmentObject(sharedModel)
                .environmentObject(sceneDelegate)
            let tweaksVC = UIHostingController(rootView: tweaksRoot)
            tweaksVC.view.backgroundColor = .clear
            tweaksVC.tabBarItem = UITabBarItem(
                title: NSLocalizedString("Tweaks", comment: ""),
                image: UIImage(systemName: "wrench.and.screwdriver"),
                selectedImage: UIImage(systemName: "wrench.and.screwdriver.fill")
            )
            controllers.append(tweaksVC)
            ids.append(.tweaks)

            // 3b. Outils (StikDebug natif : JIT, console, processus, GPS, scripts…)
            let toolsRoot = ModernStikToolsView()
                .environmentObject(sharedModel)
                .environmentObject(sceneDelegate)
            let toolsVC = UIHostingController(rootView: toolsRoot)
            toolsVC.view.backgroundColor = .clear
            toolsVC.tabBarItem = UITabBarItem(
                title: NSLocalizedString("Outils", comment: ""),
                image: UIImage(systemName: "terminal"),
                selectedImage: UIImage(systemName: "terminal.fill")
            )
            controllers.append(toolsVC)
            ids.append(.tools)

            // 3c. Android (bibliothèque APK/XAPK/APKM/APKS + OBB, intégrée Note's)
            let huskRoot = ModernAndroidView()
                .environmentObject(sharedModel)
                .environmentObject(sceneDelegate)
            let huskVC = UIHostingController(rootView: huskRoot)
            huskVC.view.backgroundColor = .clear
            huskVC.tabBarItem = UITabBarItem(
                title: NSLocalizedString("Android", comment: ""),
                image: UIImage(systemName: "gamecontroller"),
                selectedImage: UIImage(systemName: "gamecontroller.fill")
            )
            controllers.append(huskVC)
            ids.append(.husk)
        }

        // 4. Réglages
        let settingsRoot = ModernSettingsView()
            .environmentObject(sharedModel)
            .environmentObject(sceneDelegate)
        let settingsVC = UIHostingController(rootView: settingsRoot)
        settingsVC.view.backgroundColor = .clear
        settingsVC.tabBarItem = UITabBarItem(
            title: NSLocalizedString("Réglages", comment: ""),
            image: UIImage(systemName: "gearshape"),
            selectedImage: UIImage(systemName: "gearshape.fill")
        )
        controllers.append(settingsVC)
        ids.append(.settings)

        self.orderedIdentifiers = ids
        setViewControllers(controllers, animated: false)
        tabBar.isHidden = false
    }

    /// Exact same UITabBarAppearance setup as calcul'ette's TabBarController_V37:
    /// Lets iOS 26 render Apple's native base Liquid Glass tab bar & interactive lens cursor!
    func refreshAppearance() {
        let appearance = UITabBarAppearance()
        appearance.configureWithDefaultBackground()

        let selectedColor = UIColor.systemOrange
        let unselectedColor = UIColor.secondaryLabel

        for itemAppearance in [
            appearance.stackedLayoutAppearance,
            appearance.inlineLayoutAppearance,
            appearance.compactInlineLayoutAppearance
        ] {
            itemAppearance.selected.iconColor = selectedColor
            itemAppearance.selected.titleTextAttributes = [.foregroundColor: selectedColor]
            itemAppearance.normal.iconColor = unselectedColor
            itemAppearance.normal.titleTextAttributes = [.foregroundColor: unselectedColor]
        }

        tabBar.standardAppearance = appearance
        if #available(iOS 15.0, *) {
            tabBar.scrollEdgeAppearance = appearance
        }

        tabBar.tintColor = selectedColor
        tabBar.unselectedItemTintColor = unselectedColor
    }

    func syncSelectedTab(_ tab: LCTabIdentifier) {
        guard let idx = orderedIdentifiers.firstIndex(of: tab) else { return }
        if selectedIndex != idx {
            selectedIndex = idx
        }
    }

    func tabBarController(_ tabBarController: UITabBarController, shouldSelect viewController: UIViewController) -> Bool {
        if selectedViewController === viewController {
            let impact = UIImpactFeedbackGenerator(style: .light)
            impact.impactOccurred()
        }
        return true
    }

    func tabBarController(_ tabBarController: UITabBarController, didSelect viewController: UIViewController) {
        let idx = tabBarController.selectedIndex
        if idx >= 0 && idx < orderedIdentifiers.count {
            onTabSelected(orderedIdentifiers[idx])
        }
    }
}

// MARK: - Ambient iOS 26 Home Screen Wallpaper Surface

struct NotesAmbientWallpaper: View {
    var explicitTheme: NotesWallpaperTheme? = nil
    var allowImage: Bool = false
    @ObservedObject private var security = NotesSecurityManager.shared
    @ObservedObject private var wallpapers = NotesWallpaperStore.shared
    @Environment(\.colorScheme) private var colorScheme

    init(theme: NotesWallpaperTheme? = nil, allowImage: Bool = false) {
        self.explicitTheme = theme
        self.allowImage = allowImage
    }

    private var theme: NotesWallpaperTheme {
        explicitTheme ?? security.wallpaperTheme
    }

    var body: some View {
        let dark = (colorScheme == .dark)
        if allowImage, let image = wallpapers.displayImage(dark: dark) {
            let borrowed = wallpapers.isBorrowed(dark: dark)
            NotesWallpaperImageView(
                image: image,
                dim: dark && wallpapers.dimInDarkMode ? (borrowed ? 0.40 : 0.22) : 0.0
            )
        } else {
            gradientBody
        }
    }

    private var gradientBody: some View {
        ZStack {
            baseGradient
                .ignoresSafeArea()

            if theme != .pureMinimal {
                GeometryReader { geo in
                    ZStack {
                        Circle()
                            .fill(orbColor1)
                            .frame(width: geo.size.width * 0.92, height: geo.size.width * 0.92)
                            .blur(radius: 82)
                            .offset(x: -geo.size.width * 0.25, y: -geo.size.height * 0.20)

                        Circle()
                            .fill(orbColor2)
                            .frame(width: geo.size.width * 0.85, height: geo.size.width * 0.85)
                            .blur(radius: 90)
                            .offset(x: geo.size.width * 0.28, y: geo.size.height * 0.20)
                    }
                }
                .ignoresSafeArea()
            }
        }
    }

    private var baseGradient: LinearGradient {
        let dark = (colorScheme == .dark)
        switch theme {
        case .ios26Dynamic:
            return LinearGradient(
                colors: dark
                    ? [Color(red: 0.05, green: 0.06, blue: 0.10), Color(red: 0.09, green: 0.10, blue: 0.16), Color(red: 0.04, green: 0.05, blue: 0.08)]
                    : [Color(red: 0.95, green: 0.96, blue: 0.99), Color(red: 0.98, green: 0.96, blue: 0.93), Color(red: 0.93, green: 0.95, blue: 0.99)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .spatialBlue:
            return LinearGradient(
                colors: dark
                    ? [Color(red: 0.04, green: 0.09, blue: 0.18), Color(red: 0.07, green: 0.15, blue: 0.28), Color(red: 0.03, green: 0.06, blue: 0.12)]
                    : [Color(red: 0.86, green: 0.92, blue: 0.99), Color(red: 0.92, green: 0.96, blue: 1.0), Color(red: 0.83, green: 0.90, blue: 0.98)],
                startPoint: .top,
                endPoint: .bottom
            )
        case .auroraViolet:
            return LinearGradient(
                colors: dark
                    ? [Color(red: 0.10, green: 0.06, blue: 0.18), Color(red: 0.06, green: 0.12, blue: 0.20), Color(red: 0.05, green: 0.05, blue: 0.10)]
                    : [Color(red: 0.94, green: 0.91, blue: 0.99), Color(red: 0.90, green: 0.96, blue: 0.99), Color(red: 0.96, green: 0.93, blue: 0.98)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .warmSand:
            return LinearGradient(
                colors: dark
                    ? [Color(red: 0.12, green: 0.09, blue: 0.06), Color(red: 0.09, green: 0.08, blue: 0.08), Color(red: 0.06, green: 0.05, blue: 0.05)]
                    : [Color(red: 0.99, green: 0.95, blue: 0.89), Color(red: 0.97, green: 0.94, blue: 0.90), Color(red: 0.95, green: 0.92, blue: 0.88)],
                startPoint: .top,
                endPoint: .bottom
            )
        case .pureMinimal:
            return LinearGradient(
                colors: [Color(UIColor.systemGroupedBackground), Color(UIColor.systemGroupedBackground)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    private var orbColor1: Color {
        let dark = (colorScheme == .dark)
        switch theme {
        case .ios26Dynamic:
            return Color(red: 1.0, green: 0.60, blue: 0.12).opacity(dark ? 0.16 : 0.18)
        case .spatialBlue:
            return Color.cyan.opacity(dark ? 0.16 : 0.20)
        case .auroraViolet:
            return Color.purple.opacity(dark ? 0.22 : 0.18)
        case .warmSand:
            return Color.orange.opacity(dark ? 0.18 : 0.20)
        case .pureMinimal:
            return .clear
        }
    }

    private var orbColor2: Color {
        let dark = (colorScheme == .dark)
        switch theme {
        case .ios26Dynamic:
            return Color(red: 0.30, green: 0.60, blue: 1.0).opacity(dark ? 0.15 : 0.16)
        case .spatialBlue:
            return Color.blue.opacity(dark ? 0.20 : 0.18)
        case .auroraViolet:
            return Color.mint.opacity(dark ? 0.15 : 0.18)
        case .warmSand:
            return Color.yellow.opacity(dark ? 0.10 : 0.16)
        case .pureMinimal:
            return .clear
        }
    }
}

extension View {
    @ViewBuilder
    func notesHideScrollBackground() -> some View {
        if #available(iOS 16.0, *) {
            self.scrollContentBackground(.hidden)
        } else {
            self
        }
    }
}

