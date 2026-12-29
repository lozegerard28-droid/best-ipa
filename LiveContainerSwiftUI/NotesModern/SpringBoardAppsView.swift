//
//  SpringBoardAppsView.swift
//  Note's
//
//  Genuine iPhone Home Screen (SpringBoard) 4-Column App Grid — Zero Banners
//

import Combine
import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private struct ParentalBlockedInfo: Identifiable {
    let id = UUID()
    let bundleID: String
    let bundlePath: String
    let name: String
    let decision: NotesParentalDecision
}

struct SpringBoardAppsView: View, LCAppModelDelegate {
    @EnvironmentObject private var sharedModel: SharedModel
    @EnvironmentObject private var sharedAppSortManager: LCAppSortManager
    @EnvironmentObject var downloadHelper: DownloadHelper
    @ObservedObject private var security = NotesSecurityManager.shared
    @ObservedObject private var homePrefs = NotesHomePreferences.shared
    @ObservedObject private var wallpapers = NotesWallpaperStore.shared
    @ObservedObject private var parental = NotesParentalControlManager.shared
    @Environment(\.colorScheme) private var colorScheme

    @AppStorage("darkModeIcon", store: LCUtils.appGroupUserDefault) private var darkModeIcon = false

    @State private var didAppear = false
    @State private var isViewAppeared = false

    // Home Screen UI State
    @State private var currentPage: Int = 0
    @State private var isJiggling: Bool = false
    @State private var isSearching: Bool = false
    @State private var searchQuery: String = ""
    @FocusState private var searchFieldFocused: Bool

    // App Settings / Aux Sheets
    @State private var selectedAppForSettings: LCAppModel? = nil
    @State private var customSortSheetPresent = false
    @State private var helpSheetPresent = false

    // Contrôle parental : app bloquée au lancement
    @State private var parentalBlockedInfo: ParentalBlockedInfo? = nil

    // Uninstalling Confirmation State
    @State private var appPendingUninstall: LCAppModel? = nil
    @State private var showUninstallConfirm = false
    @State private var appPendingDataCleanup: LCAppModel? = nil
    @State private var showDeleteDataConfirm = false

    // IPA Import / URL / JIT / WebView State (100% LiveContainer Parity)
    @State private var choosingIPA = false
    @State private var choosingAndroid = false
    @State private var androidImporting = false
    @State private var androidImportStatus = ""
    @StateObject private var androidLibrary = AndroidLibrary.shared
    @State private var androidDetailEntry: AndroidLibraryEntry?
    @State private var androidLaunchEntry: AndroidLibraryEntry?
    @State private var errorShow = false
    @State private var errorInfo = ""

    @State private var installProgressVisible = false
    @State private var installProgressPercentage: Float = 0.0
    @State private var installStatusText: String = "Installation…"
    @State private var installObserver: NSKeyValueObservation?

    @State private var installOptions: [AppReplaceOption] = []
    @StateObject private var installReplaceAlert = AlertHelper<AppReplaceOption>()
    @StateObject private var installUrlInput = InputHelper()
    @StateObject private var webViewUrlInput = InputHelper()
    @StateObject private var jitAlert = YesNoHelper()
    @StateObject private var runWhenMultitaskAlert = YesNoHelper()
    @StateObject private var generatedIconStyleSelector = AlertHelper<GeneratedIconStyle>()

    @State private var jitLog = ""
    @State private var webViewOpened = false
    @State private var webViewURL: URL = URL(string: "about:blank")!
    @State private var safariViewOpened = false
    @State private var safariViewURL = URL(string: "https://apple.com")!

    /// Last computed page capacity of the adaptive grid (columns x rows for the current screen).
    @State private var lastPerPage: Int = 20

    private var visibleApps: [LCAppModel] {
        var list = sharedAppSortManager.sortedApps
        if sharedModel.isHiddenAppUnlocked {
            list.append(contentsOf: sharedAppSortManager.sortedHiddenApps)
        }
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return list }
        return list.filter { app in
            let name = app.appInfo.displayName() ?? ""
            let bid = app.appInfo.bundleIdentifier() ?? ""
            return name.localizedCaseInsensitiveContains(q) || bid.localizedCaseInsensitiveContains(q)
        }
    }

    /// Titres Android filtrés par la même recherche que les apps (nom ou package).
    private var filteredAndroidEntries: [AndroidLibraryEntry] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return androidLibrary.entries }
        return androidLibrary.entries.filter { entry in
            entry.name.localizedCaseInsensitiveContains(q) || entry.package.localizedCaseInsensitiveContains(q)
        }
    }

    /// La grille d'accueil a du contenu dès qu'il y a une app IPA OU un titre Android.
    private var hasHomeContent: Bool {
        !visibleApps.isEmpty || !androidLibrary.entries.isEmpty
    }

    /// Recherche sans aucun résultat ni côté apps ni côté Android.
    private var isSearchEmpty: Bool {
        isSearching
            && !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && visibleApps.isEmpty
            && filteredAndroidEntries.isEmpty
    }

    /// Apps pinned in the favourites Dock (only when not searching).
    private var dockApps: [LCAppModel] {
        guard homePrefs.showDock, !isSearching else { return [] }
        return homePrefs.dockApps(from: visibleApps)
    }

    /// Apps shown on the paged grid (Dock apps live in the Dock, like on iOS).
    private var gridApps: [LCAppModel] {
        let docked = dockApps
        guard !docked.isEmpty else { return visibleApps }
        return visibleApps.filter { !docked.contains($0) }
    }

    private func pagedApps(perPage: Int) -> [[LCAppModel]] {
        let all = gridApps
        let size = max(1, perPage)
        guard !all.isEmpty else { return [] }
        return stride(from: 0, to: all.count, by: size).map { start in
            Array(all[start..<min(start + size, all.count)])
        }
    }

    private var hasCertificate: Bool {
        LCSharedUtils.certificatePassword() != nil
    }

    var body: some View {
        ZStack {
            NotesAmbientWallpaper(allowImage: true)

            // Top-to-bottom SpringBoard Layout
            VStack(spacing: 0) {
                topGlassHeaderBar
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .padding(.bottom, 4)

                if installProgressVisible {
                    dynamicIslandInstallBanner
                        .padding(.horizontal, 22)
                        .padding(.bottom, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                if androidImporting {
                    androidImportBanner
                        .padding(.horizontal, 22)
                        .padding(.bottom, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                if isSearching {
                    spotlightSearchBar
                        .padding(.horizontal, 18)
                        .padding(.bottom, 10)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }

                // Main Home Screen Content Area (adaptive: iPhone SE → iPad Pro 13")
                if isSearchEmpty {
                    noSearchResultsView
                } else if !hasHomeContent {
                    emptySpringBoardState
                } else {
                    GeometryReader { geo in
                        adaptiveHomeContent(in: geo.size)
                    }
                }
            }
        }
        .onAppear {
            attachDelegates()
            if !isViewAppeared {
                isViewAppeared = true
                if let webpageUrlStr = UserDefaults.standard.string(forKey: "webPageToOpen") {
                    Task { await openWebView(urlString: webpageUrlStr) }
                    UserDefaults.standard.set(nil, forKey: "webPageToOpen")
                }
                if sharedModel.selectedTab == .apps, let link = sharedModel.deepLink {
                    sharedModel.deepLink = nil
                    handleURL(url: link)
                }
            }
        }
        .onChange(of: sharedModel.apps) { _ in
            attachDelegates()
            clampCurrentPage()
        }
        .onChange(of: sharedModel.hiddenApps) { _ in
            attachDelegates()
            clampCurrentPage()
        }
        .onChange(of: sharedModel.deepLink) { link in
            guard sharedModel.selectedTab == .apps, let link else { return }
            sharedModel.deepLink = nil
            handleURL(url: link)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.InstallAppNotification)) { obj in
            if let dict = obj.object as? [String: Any], let installUrl = dict["url"] as? URL {
                withAnimation(.spring(response: 0.36, dampingFraction: 0.80)) {
                    sharedModel.selectedTab = .apps
                }
                Task { await installFromUrl(urlStr: installUrl.absoluteString) }
            }
        }
        .betterFileImporter(
            isPresented: $choosingIPA,
            types: [.ipa, .tipa],
            multiple: false,
            callback: { fileUrls in
                guard let first = fileUrls.first else { return }
                Task { await startInstallApp(first) }
            },
            onDismiss: { choosingIPA = false }
        )
        .betterFileImporter(
            isPresented: $choosingAndroid,
            types: [.apkUTType, .xapkUTType, .apkmUTType, .apksUTType, .archive, .data],
            multiple: true,
            callback: { fileUrls in
                handleAndroidImport(fileUrls)
            },
            onDismiss: { choosingAndroid = false }
        )
        .alert("Erreur", isPresented: $errorShow) {
            Button("OK", role: .cancel) {}
            Button("Copier") {
                UIPasteboard.general.string = errorInfo
            }
        } message: {
            Text(errorInfo.loc)
        }
        .alert("Application existante", isPresented: $installReplaceAlert.show) {
            ForEach(installOptions, id: \.self) { opt in
                Button(role: opt.isReplace ? .destructive : nil) {
                    installReplaceAlert.close(result: opt)
                } label: {
                    Text(opt.isReplace ? "Remplacer (\(opt.nameOfFolderToInstall))" : "Installer en nouvelle copie")
                }
            }
            Button("Annuler", role: .cancel) {
                installReplaceAlert.close(result: nil)
            }
        } message: {
            Text("Cette application est déjà présente dans Note's. Que souhaitez-vous faire ?")
        }
        .alert("Multitâche actif", isPresented: $runWhenMultitaskAlert.show) {
            Button("Continuer", role: .destructive) {
                runWhenMultitaskAlert.close(result: true)
            }
            Button("Annuler", role: .cancel) {
                runWhenMultitaskAlert.close(result: false)
            }
        } message: {
            Text("Lancer cette application hors multitâche fermera les fenêtres multitâches en cours.")
        }
        .alert("Style d'icône raccourci", isPresented: $generatedIconStyleSelector.show) {
            Button("Clair") { generatedIconStyleSelector.close(result: .Light) }
            Button("Sombre") { generatedIconStyleSelector.close(result: .Dark) }
            Button("Original") { generatedIconStyleSelector.close(result: .Original) }
            Button("Annuler", role: .cancel) { generatedIconStyleSelector.close(result: nil) }
        }
        .alert(
            "Supprimer « \(appPendingUninstall?.displayName ?? "") » ?",
            isPresented: $showUninstallConfirm
        ) {
            Button("Supprimer l'app", role: .destructive) {
                if let target = appPendingUninstall {
                    Task { @MainActor in
                        if await notesRequireParentalAuthorization(for: .delete) {
                            proceedAfterUninstallConfirm(app: target)
                        } else {
                            appPendingUninstall = nil
                        }
                    }
                }
            }
            Button("Annuler", role: .cancel) {
                appPendingUninstall = nil
            }
        } message: {
            if appPendingUninstall?.uiIsShared == true {
                Text("Cette app est partagée entre tes Note's : elle sera supprimée de toutes les instances qui la partagent. Le paquet de l'application sera retiré de l'écran d'accueil.")
            } else {
                Text("Le paquet de l'application sera retiré de votre écran d'accueil Note's.")
            }
        }
        .alert(
            "Supprimer aussi les données ?",
            isPresented: $showDeleteDataConfirm
        ) {
            Button("Tout supprimer", role: .destructive) {
                if let target = appPendingDataCleanup {
                    Task { @MainActor in
                        if await notesRequireParentalAuthorization(for: .delete) {
                            performUninstall(app: target, deleteContainers: true)
                        }
                        appPendingDataCleanup = nil
                    }
                }
            }
            Button("Conserver les données") {
                if let target = appPendingDataCleanup {
                    Task { @MainActor in
                        if await notesRequireParentalAuthorization(for: .delete) {
                            performUninstall(app: target, deleteContainers: false)
                        }
                        appPendingDataCleanup = nil
                    }
                }
            }
        } message: {
            Text("Voulez-vous supprimer les conteneurs de sauvegarde liés à cette application ?")
        }
        .textFieldAlert(
            isPresented: $webViewUrlInput.show,
            title: "Ouvrir un lien ou schéma d'app",
            text: $webViewUrlInput.initVal,
            placeholder: "https:// ou scheme://",
            action: { webViewUrlInput.close(result: $0) },
            actionCancel: { _ in webViewUrlInput.close(result: nil) }
        )
        .textFieldAlert(
            isPresented: $installUrlInput.show,
            title: "Installer une IPA depuis une URL",
            text: $installUrlInput.initVal,
            placeholder: "https://exemple.com/app.ipa",
            action: { installUrlInput.close(result: $0) },
            actionCancel: { _ in installUrlInput.close(result: nil) }
        )
        .sheet(item: $parentalBlockedInfo) { info in
            NotesParentalBlockedSheet(
                appName: info.name,
                bundleID: info.bundleID,
                decision: info.decision,
                onUnlocked: {
                    parentalBlockedInfo = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        Task { @MainActor in
                            await launchAppWithBundleId(bundleId: info.bundlePath, container: nil, urlStr: nil, forceJIT: nil)
                        }
                    }
                },
                onClose: {
                    parentalBlockedInfo = nil
                }
            )
        }
        .sheet(item: $selectedAppForSettings) { appModel in
            NavigationView {
                LCAppSettingsView(model: appModel)
                    .navigationTitle(appModel.displayName)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Fermer") {
                                selectedAppForSettings = nil
                            }
                            .font(.system(size: 16, weight: .semibold))
                        }
                    }
            }
        }
        .sheet(isPresented: $jitAlert.show, onDismiss: {
            jitAlert.close(result: false)
        }) {
            jitEnablingModal
        }
        .onChange(of: jitAlert.show) { newValue in
            sharedModel.isJITModalOpen = newValue
        }
        .sheet(isPresented: $customSortSheetPresent) {
            LCCustomSortView()
        }
        .sheet(isPresented: $helpSheetPresent) {
            LCHelpView(isPresent: $helpSheetPresent)
        }
        .fullScreenCover(isPresented: $webViewOpened) {
            LCWebView(url: $webViewURL, isPresent: $webViewOpened, itmsServicesHandler: { urlStr in
                await installFromPlist(urlStr: urlStr)
            })
        }
        .fullScreenCover(isPresented: $safariViewOpened) {
            SafariView(url: $safariViewURL)
        }
        .sheet(item: $androidDetailEntry) { entry in
            AndroidAppDetailSheet(entry: entry) {
                androidDetailEntry = nil
            }
        }
        .fullScreenCover(item: $androidLaunchEntry) { entry in
            AndroidLaunchView(entry: entry)
        }
    }

    /// Import d'un APK/XAPK/APKM/APKS (+ OBB) : copie en arrière-plan dans
    /// Documents/Android (bandeau de progression), puis ajoute les titres à la
    /// bibliothèque (translation layer natif).
    private func handleAndroidImport(_ urls: [URL]) {
        guard !androidImporting else { return }
        androidImporting = true
        androidImportStatus = "Copie en cours…"
        AndroidImporter.prepareInBackground(
            urls: urls,
            into: androidLibrary,
            onProgress: { name in
                androidImportStatus = "Copie de \(name)…"
            },
            completion: { prepared in
                androidImporting = false
                androidImportStatus = ""
                if !prepared.errors.isEmpty {
                    errorInfo = "Import APK impossible : \(prepared.errors.joined(separator: " ; "))"
                    errorShow = true
                }
                if !prepared.packages.isEmpty {
                    AndroidImporter.commit(prepared, into: androidLibrary)
                    var text = "\(prepared.packages.count) titre(s) importé(s) en translation layer"
                    if !prepared.obbs.isEmpty { text += " · OBB rattaché(s)" }
                    LogManager.shared.addInfoLog("Android : \(text).")
                } else if !prepared.obbs.isEmpty {
                    var attached = 0
                    for obb in prepared.obbs where androidLibrary.attachOBB(named: obb) { attached += 1 }
                    if attached == 0 {
                        errorInfo = "OBB copié, mais aucune app correspondante dans la bibliothèque."
                        errorShow = true
                    }
                }
            }
        )
    }

    // MARK: - Adaptive Home Content (paged grid sized from the REAL available space, optional Dock)

    /// Labels in white over photos / dark mode, like SpringBoard.
    private var lightLabels: Bool {
        colorScheme == .dark || wallpapers.displayImage(dark: colorScheme == .dark) != nil
    }

    @ViewBuilder
    private func adaptiveHomeContent(in size: CGSize) -> some View {
        let docked = dockApps
        let isWide = size.width >= 600
        let dockIconSize: CGFloat = min(max(size.width / 6.4, 50), isWide ? 84 : 68)
        let dockHeight: CGFloat = docked.isEmpty ? 0 : dockIconSize + 28 + 10
        let bottomBarHeight: CGFloat = isSearching ? 0 : 44
        let gridHeight = max(120, size.height - dockHeight - bottomBarHeight - 12)
        let metrics = NotesHomeGridMetrics.make(
            size: CGSize(width: size.width, height: gridHeight),
            preset: homePrefs.iconSize,
            showLabels: homePrefs.labelsVisible
        )

        VStack(spacing: 0) {
            if isSearching {
                ScrollView(showsIndicators: false) {
                    LazyVGrid(columns: metrics.gridItems, spacing: metrics.rowSpacing) {
                        ForEach(visibleApps, id: \.self) { app in
                            makeAppIconCell(for: app, metrics: metrics)
                        }
                        ForEach(filteredAndroidEntries) { entry in
                            AndroidAppIconCell(entry: entry, metrics: metrics) {
                                if isJiggling {
                                    androidDetailEntry = androidLibrary.entry(withID: entry.id) ?? entry
                                } else {
                                    androidLaunchEntry = androidLibrary.entry(withID: entry.id) ?? entry
                                }
                            } onInfo: {
                                androidDetailEntry = androidLibrary.entry(withID: entry.id) ?? entry
                            }
                        }
                    }
                    .padding(.horizontal, metrics.horizontalPadding)
                    .padding(.top, 12)
                    .padding(.bottom, 120)
                }
            } else {
                let ipaPages = pagedApps(perPage: metrics.perPage)
                let perPage = max(1, metrics.perPage)
                let ipaTotal = ipaPages.reduce(0) { $0 + $1.count }
                let totalCount = ipaTotal + androidLibrary.entries.count
                let homePageCount = max(1, (totalCount + perPage - 1) / perPage)
                TabView(selection: $currentPage) {
                    ForEach(0..<homePageCount, id: \.self) { pageIdx in
                        VStack(spacing: 0) {
                            LazyVGrid(columns: metrics.gridItems, spacing: metrics.rowSpacing) {
                                if pageIdx < ipaPages.count {
                                    ForEach(ipaPages[pageIdx], id: \.self) { app in
                                        makeAppIconCell(for: app, metrics: metrics)
                                    }
                                }
                                ForEach(androidItems(onPage: pageIdx, perPage: perPage, ipaTotal: ipaTotal)) { entry in
                                    AndroidAppIconCell(entry: entry, metrics: metrics) {
                                        if isJiggling {
                                            androidDetailEntry = androidLibrary.entry(withID: entry.id) ?? entry
                                        } else {
                                            // Lancement direct avec la méthode choisie à l'import
                                            // (la vue de lancement active le JIT si besoin).
                                            androidLaunchEntry = androidLibrary.entry(withID: entry.id) ?? entry
                                        }
                                    } onInfo: {
                                        androidDetailEntry = androidLibrary.entry(withID: entry.id) ?? entry
                                    }
                                }
                            }
                            .padding(.horizontal, metrics.horizontalPadding)
                            .padding(.top, 10)

                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: isWide ? 1200 : .infinity)
                        .frame(maxWidth: .infinity)
                        .tag(pageIdx)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if isJiggling {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                    isJiggling = false
                                }
                            }
                        }
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .frame(height: gridHeight + 10)
                .onAppear {
                    lastPerPage = metrics.perPage
                    clampCurrentPage()
                }
                .onChange(of: metrics.perPage) { newValue in
                    lastPerPage = newValue
                    clampCurrentPage()
                }

                Spacer(minLength: 0)

                bottomPageAndSpotlightCapsule(pageCount: homePageCount)
                    .frame(height: bottomBarHeight - 8)
                    .padding(.bottom, docked.isEmpty ? 10 : 8)

                if !docked.isEmpty {
                    NotesGlassDock(
                        apps: docked,
                        iconSize: dockIconSize,
                        darkModeIcon: darkModeIcon,
                        onLaunch: { app in
                            Task { await launchAppModel(app, multitask: nil) }
                        },
                        onRemove: { app in
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
                                homePrefs.toggleDock(app)
                            }
                        }
                    )
                    .frame(maxWidth: isWide ? 760 : .infinity)
                    .padding(.horizontal, isWide ? 40 : 10)
                    .padding(.bottom, 10)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
    }

    // MARK: - Header, Spotlight & Empty Views

    private var topGlassHeaderBar: some View {
        HStack(spacing: 10) {
            // Quick privacy lock (opens the Notes decoy instantly)
            Button {
                security.lockNow(openDecoyDirectly: true)
            } label: {
                Image(systemName: security.isPasscodeEnabled ? "lock.fill" : "note.text")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.primary)
                    .frame(width: 42, height: 42)
                    .notesGlass(Circle(), interactive: true)
                    .overlay(alignment: .topTrailing) {
                        Circle()
                            .fill(hasCertificate ? Color.green : Color.orange)
                            .frame(width: 8, height: 8)
                            .offset(x: -3, y: 3)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Verrouiller"))

            Spacer()

            if isJiggling {
                Button {
                    Task { @MainActor in NotesHaptics.light() }
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
                        isJiggling = false
                    }
                } label: {
                    Text("OK")
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                        .foregroundColor(.primary)
                        .padding(.horizontal, 20)
                        .frame(height: 42)
                        .notesGlass(Capsule(), interactive: true)
                }
                .buttonStyle(.plain)
            } else {
                HStack(spacing: 0) {
                    if sharedModel.multiLCStatus != 2 {
                        Menu {
                            Button {
                                choosingIPA = true
                            } label: {
                                Label("Importer un fichier .ipa / .tipa", systemImage: "doc.badge.plus")
                            }
                            Button {
                                choosingAndroid = true
                            } label: {
                                Label("Importer un APK (.apk / .xapk / .apkm / .apks)", systemImage: "a.square.fill")
                            }
                            Button {
                                Task { await startInstallFromUrl() }
                            } label: {
                                Label("Installer via URL directe", systemImage: "link.badge.plus")
                            }
                            Button {
                                withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) {
                                    sharedModel.selectedTab = .sources
                                }
                            } label: {
                                Label("Parcourir les Sources", systemImage: "sparkles.rectangle.stack")
                            }
                            if UserDefaults.sideStoreExist() {
                                Divider()
                                Button {
                                    LCUtils.openSideStore(delegate: self)
                                } label: {
                                    Label("Ouvrir SideStore intégré", systemImage: "arrow.up.forward.app")
                                }
                            }
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundColor(.primary)
                                .frame(width: 46, height: 42)
                                .contentShape(Rectangle())
                        }
                    }

                    Menu {
                        Section {
                            Picker("Tri", selection: $sharedAppSortManager.appSortType) {
                                ForEach(AppSortType.allCases, id: \.self) { sortType in
                                    Label(sortType.displayName, systemImage: sortType.systemImage)
                                        .tag(sortType)
                                }
                            }
                            if sharedAppSortManager.appSortType == .custom {
                                Button {
                                    customSortSheetPresent = true
                                } label: {
                                    Label("Ordre personnalisé…", systemImage: "arrow.up.arrow.down")
                                }
                            }
                        }

                        Section {
                            if !visibleApps.isEmpty {
                                Button {
                                    withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
                                        isJiggling = true
                                    }
                                } label: {
                                    Label("Modifier l'écran d'accueil", systemImage: "apps.iphone")
                                }
                            }
                            Button {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                                    isSearching = true
                                }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                                    searchFieldFocused = true
                                }
                            } label: {
                                Label("Rechercher", systemImage: "magnifyingglass")
                            }
                            Button {
                                Task { await onOpenWebViewTapped() }
                            } label: {
                                Label("Ouvrir un lien ou schéma d'app", systemImage: "safari")
                            }
                        }

                        Section {
                            Button {
                                Task {
                                    if sharedModel.isHiddenAppUnlocked {
                                        sharedModel.isHiddenAppUnlocked = false
                                    } else {
                                        _ = try? await LCUtils.authenticateUser()
                                    }
                                }
                            } label: {
                                Label(
                                    sharedModel.isHiddenAppUnlocked ? "Re-masquer les apps secrètes" : "Afficher les apps masquées",
                                    systemImage: sharedModel.isHiddenAppUnlocked ? "eye.slash" : "eye"
                                )
                            }
                            if security.isPasscodeEnabled {
                                Button {
                                    security.lockNow(openDecoyDirectly: false)
                                } label: {
                                    Label("Verrouiller sur le clavier", systemImage: "lock.circle")
                                }
                            } else {
                                Button {
                                    security.openLocalNotesScratchpad()
                                } label: {
                                    Label("Ouvrir le bloc-notes local", systemImage: "note.text")
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(.primary)
                            .frame(width: 46, height: 42)
                            .contentShape(Rectangle())
                    }
                }
                .notesGlass(Capsule(), interactive: true)
            }
        }
    }

    private var androidImportBanner: some View {
        HStack(spacing: 12) {
            ProgressView()
                .scaleEffect(0.85)
            Text(androidImportStatus.isEmpty ? "Import Android en cours…" : androidImportStatus)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundColor(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.white.opacity(0.35), lineWidth: 0.8)
        )
        .shadow(color: Color.black.opacity(0.14), radius: 12, x: 0, y: 5)
    }

    private var dynamicIslandInstallBanner: some View {
        HStack(spacing: 12) {
            ProgressView()
                .scaleEffect(0.85)
                .tint(Color(red: 1.0, green: 0.60, blue: 0.08))

            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(installStatusText.loc)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundColor(.primary)
                    Spacer()
                    Text("\(Int(installProgressPercentage * 100)) %")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundColor(.secondary)
                }
                ProgressView(value: installProgressPercentage, total: 1.0)
                    .tint(Color(red: 1.0, green: 0.58, blue: 0.06))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.white.opacity(0.35), lineWidth: 0.8)
        )
        .shadow(color: Color.black.opacity(0.14), radius: 12, x: 0, y: 5)
    }

    private var spotlightSearchBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(.secondary)

                TextField("Rechercher une application…", text: $searchQuery)
                    .focused($searchFieldFocused)
                    .font(.system(size: 16))
                    .submitLabel(.search)

                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.secondary)
                    }
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 46)
            .notesGlass(Capsule())

            Button {
                searchQuery = ""
                searchFieldFocused = false
                withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                    isSearching = false
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.primary)
                    .frame(width: 46, height: 46)
                    .notesGlass(Circle(), interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Fermer"))
        }
        .frame(maxWidth: 680)
    }

    @ViewBuilder
    private func bottomPageAndSpotlightCapsule(pageCount: Int) -> some View {
        if pageCount > 1 || homePrefs.showSearchPill {
            Button {
                Task { @MainActor in NotesHaptics.light() }
                withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                    isSearching = true
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    searchFieldFocused = true
                }
            } label: {
                HStack(spacing: 7) {
                    if pageCount > 1 {
                        ForEach(0..<pageCount, id: \.self) { idx in
                            Circle()
                                .fill(idx == currentPage ? Color.white : Color.white.opacity(0.42))
                                .frame(width: 7, height: 7)
                                .animation(.easeInOut(duration: 0.2), value: currentPage)
                        }
                    } else {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Rechercher")
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                    }
                }
                .foregroundColor(.white)
                .padding(.horizontal, 14)
                .frame(height: 30)
                .background(Capsule().fill(Color.black.opacity(lightLabels ? 0.10 : 0.22)))
                .notesGlass(Capsule(), interactive: true)
                .shadow(color: .black.opacity(0.12), radius: 6, x: 0, y: 2)
            }
            .buttonStyle(.plain)
        }
    }

    private var noSearchResultsView: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "magnifyingglass")
                .font(.system(size: 38, weight: .light))
                .foregroundColor(.secondary.opacity(0.6))
            Text("Aucun résultat pour « \(searchQuery) »")
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 30)
            Text("Vérifiez l'orthographe ou cherchez dans le catalogue des Sources.")
                .font(.system(size: 13.5))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)
            Button {
                withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) {
                    sharedModel.selectedTab = .sources
                }
            } label: {
                Label("Chercher dans les Sources", systemImage: "sparkles.rectangle.stack")
                    .font(.system(size: 14.5, weight: .semibold, design: .rounded))
                    .foregroundColor(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(NotesPalette.accentGradient, in: Capsule())
            }
            .padding(.top, 4)
            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var emptySpringBoardState: some View {
        VStack(spacing: 20) {
            Spacer()

            ZStack {
                Circle()
                    .fill(Color.orange.opacity(colorScheme == .dark ? 0.18 : 0.14))
                    .frame(width: 124, height: 124)
                    .blur(radius: 26)

                Image("NotesBrandIcon")
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .scaleEffect(1.08)
                    .frame(width: 86, height: 86)
                    .clipShape(RoundedRectangle(cornerRadius: 21, style: .continuous))
                    .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.42 : 0.16), radius: 16, x: 0, y: 8)
            }

            VStack(spacing: 7) {
                Text("Votre écran d'accueil est prêt")
                    .font(.system(size: 21, weight: .bold, design: .rounded))
                    .foregroundColor(.primary)

                Text("Importez un fichier .ipa / .tipa, un APK (.apk / .xapk / .apkm / .apks), ou explorez vos dépôts AltStore dans Sources pour installer vos applications sans limite.")
                    .font(.system(size: 14))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 34)
            }

            HStack(spacing: 8) {
                emptyFeatureChip(icon: "checkmark.seal.fill", text: "ZSign JIT-Less")
                emptyFeatureChip(icon: "shippingbox.fill", text: "Multi-Conteneurs")
                emptyFeatureChip(icon: "macwindow", text: "Multitâche")
            }
            .padding(.horizontal, 12)

            if sharedModel.multiLCStatus != 2 {
                HStack(spacing: 12) {
                    Button {
                        choosingIPA = true
                    } label: {
                        Label("Importer .IPA", systemImage: "plus.app.fill")
                            .font(.system(size: 14.5, weight: .semibold, design: .rounded))
                            .foregroundColor(.white)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 11.5)
                            .background(
                                LinearGradient(
                                    colors: [
                                        Color(red: 1.0, green: 0.62, blue: 0.10),
                                        Color(red: 0.94, green: 0.44, blue: 0.02)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                in: Capsule()
                            )
                            .shadow(color: Color.orange.opacity(0.32), radius: 10, x: 0, y: 4)
                    }

                    Button {
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) {
                            sharedModel.selectedTab = .sources
                        }
                    } label: {
                        Label("Sources", systemImage: "sparkles.rectangle.stack")
                            .font(.system(size: 14.5, weight: .semibold, design: .rounded))
                            .foregroundColor(.primary)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 11.5)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.7))
                    }
                }
                .padding(.top, 4)
            }

            Spacer()
            Spacer().frame(height: 24)
        }
    }

    private func emptyFeatureChip(icon: String, text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundColor(Color(red: 0.98, green: 0.54, blue: 0.05))
            Text(text.loc)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundColor(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5.5)
        .background(.ultraThinMaterial, in: Capsule())
    }

    @ViewBuilder
    private func makeAppIconCell(for app: LCAppModel, metrics: NotesHomeGridMetrics) -> some View {
        SpringBoardAppIconCell(
            model: app,
            darkModeIcon: darkModeIcon,
            isJiggling: isJiggling,
            iconSize: metrics.iconSize,
            labelWidth: metrics.labelWidth,
            labelFontSize: metrics.labelFontSize,
            showLabel: metrics.showLabels,
            lightLabel: lightLabels,
            isInDock: homePrefs.isInDock(app),
            canAddToDock: !homePrefs.isDockFull,
            onTapIcon: {
                if isJiggling {
                    selectedAppForSettings = app
                } else {
                    Task { await launchAppModel(app, multitask: nil) }
                }
            },
            onLaunchMultitask: {
                Task { await launchAppModel(app, multitask: !app.shouldLaunchInMultitaskMode) }
            },
            onOpenAppSettings: {
                selectedAppForSettings = app
            },
            onForceResign: {
                Task {
                    do {
                        try await app.forceResign()
                    } catch {
                        errorInfo = error.localizedDescription
                        errorShow = true
                    }
                }
            },
            onOpenDataFolder: {
                if let folderName = app.uiSelectedContainer?.folderName,
                   let url = URL(string: "shareddocuments://\(LCPath.dataPath.path)/\(folderName)") {
                    UIApplication.shared.open(url)
                }
            },
            onCreateWebClip: {
                Task { await createWebClip(for: app) }
            },
            onCopyLaunchURL: {
                copyLaunchURL(for: app)
            },
            onToggleHidden: {
                Task { await app.toggleHidden() }
            },
            onEnterJiggleMode: {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
                    isJiggling = true
                }
            },
            onRequestDelete: {
                appPendingUninstall = app
                showUninstallConfirm = true
            },
            onToggleDock: {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
                    homePrefs.toggleDock(app)
                }
            }
        )
    }

    private var jitEnablingModal: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("lc.appBanner.waitForJitMsg".loc)
                        .font(.system(size: 14.5))
                    Text(jitLog)
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !jitLog.isEmpty {
                        DiagnosticActionsRow(text: jitLog, name: "journal-jit")
                    }
                }
                .padding()
            }
            .navigationTitle("En attente de JIT")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Annuler", role: .cancel) {
                        jitAlert.close(result: false)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Lancer maintenant") {
                        jitAlert.close(result: true)
                    }
                }
            }
        }
    }

    // MARK: - App Launch, Uninstall & Shortcuts

    private func attachDelegates() {
        for app in sharedModel.apps {
            app.delegate = self
        }
        for app in sharedModel.hiddenApps {
            app.delegate = self
        }
    }

    private func clampCurrentPage() {
        let ipaPagesForClamp = pagedApps(perPage: lastPerPage)
        let perPageForClamp = max(1, lastPerPage)
        let totalCountForClamp = ipaPagesForClamp.reduce(0) { $0 + $1.count } + androidLibrary.entries.count
        let maxPage = max(0, (totalCountForClamp + perPageForClamp - 1) / perPageForClamp - 1)
        if currentPage > maxPage {
            currentPage = maxPage
        }
    }

    /// Titres Android répartis sur les MÊMES pages que les apps (mêmes cases,
    /// badge APK sur l'icône) — placés après les apps IPA.
    private func androidItems(onPage pageIdx: Int, perPage: Int, ipaTotal: Int) -> [AndroidLibraryEntry] {
        let androidTotal = androidLibrary.entries.count
        guard androidTotal > 0 else { return [] }
        let totalCount = ipaTotal + androidTotal
        let pageStart = pageIdx * perPage
        let pageEnd = min(pageStart + perPage, totalCount)
        let lo = max(pageStart, ipaTotal)
        let hi = min(pageEnd, totalCount)
        guard lo < hi else { return [] }
        return Array(androidLibrary.entries[(lo - ipaTotal)..<(hi - ipaTotal)])
    }

    private func launchAppModel(_ app: LCAppModel, multitask: Bool?) async {
        let parentalKey = app.appInfo.bundleIdentifier() ?? app.appInfo.relativeBundlePath ?? ""
        let appName = app.appInfo.displayName() ?? "App"
        let parentalDecision = parental.decision(for: parentalKey, name: appName)
        if !parentalDecision.allowed {
            parental.logBlocked(appName: appName, reasonTitle: parentalDecision.title)
            if let rel = app.appInfo.relativeBundlePath {
                parentalBlockedInfo = ParentalBlockedInfo(bundleID: parentalKey, bundlePath: rel, name: appName, decision: parentalDecision)
            } else {
                errorInfo = parentalDecision.message
                errorShow = true
            }
            return
        }

        if #available(iOS 16.0, *),
           multitask == nil,
           let currentDataFolder = app.uiSelectedContainer?.folderName,
           MultitaskManager.isUsing(container: currentDataFolder) {
            var found = false
            if #available(iOS 16.1, *) {
                found = MultitaskWindowManager.openExistingAppWindow(dataUUID: currentDataFolder)
            }
            if !found {
                found = MultitaskDockManager.shared.bringMultitaskViewToFront(uuid: currentDataFolder)
            }
            if found { return }
        }

        if app.appInfo.isLocked && !sharedModel.isHiddenAppUnlocked {
            do {
                if !(try await LCUtils.authenticateUser()) { return }
            } catch {
                errorInfo = error.localizedDescription
                errorShow = true
                return
            }
        }

        parental.beginUsage(bundleID: parentalKey, name: appName)
        do {
            try await app.runApp(multitask: multitask)
        } catch {
            parental.cancelUsage()
            errorInfo = error.localizedDescription
            errorShow = true
        }
    }

    private func proceedAfterUninstallConfirm(app: LCAppModel) {
        appPendingUninstall = nil
        if !app.appInfo.containers.isEmpty {
            appPendingDataCleanup = app
            showDeleteDataConfirm = true
        } else {
            performUninstall(app: app, deleteContainers: false)
        }
    }

    private func performUninstall(app: LCAppModel, deleteContainers: Bool) {
        do {
            guard let bundlePath = app.appInfo.bundlePath() else { return }
            let fm = FileManager.default
            let containers = app.appInfo.containers
            try fm.removeItem(atPath: bundlePath)

            sharedModel.apps.removeAll { $0 == app }
            sharedModel.hiddenApps.removeAll { $0 == app }
            if homePrefs.isInDock(app) {
                homePrefs.toggleDock(app)
            }

            if deleteContainers {
                for container in containers {
                    let uuid = container.folderName
                    // containerURL pointe sur le bon dossier : Data/Application
                    // pour une app privée, LiveContainer/Data/Application du
                    // dossier partagé pour une app partagée. Un conteneur
                    // externe (favori d'un autre dossier) n'est jamais supprimé.
                    if container.storageBookMark == nil {
                        try? fm.removeItem(at: container.containerURL)
                    }
                    LCUtils.removeAppKeychain(dataUUID: uuid)
                    sharedModel.appDataFolderNames.removeAll { $0 == uuid }
                }
            }
            parental.log(kind: "delete", title: "App supprimée : \(app.displayName)", appName: app.displayName)
            parental.save()
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
        }
    }

    private func copyLaunchURL(for app: LCAppModel) {
        guard let rel = app.appInfo.relativeBundlePath else { return }
        if let folderName = app.uiSelectedContainer?.folderName {
            UIPasteboard.general.string = "livecontainer://livecontainer-launch?bundle-name=\(rel)&container-folder-name=\(folderName)"
        } else {
            UIPasteboard.general.string = "livecontainer://livecontainer-launch?bundle-name=\(rel)"
        }
    }

    private func createWebClip(for app: LCAppModel) async {
        let style: GeneratedIconStyle?
        if #available(iOS 18.0, *) {
            style = await generatedIconStyleSelector.open()
        } else {
            style = .Light
        }
        guard let style else { return }
        do {
            guard let profile = app.appInfo.generateWebClipConfig(
                withContainerId: app.uiSelectedContainer?.folderName,
                iconStyle: style
            ) else { return }
            let data = try PropertyListSerialization.data(fromPropertyList: profile, format: .xml, options: 0)
            safariViewURL = URL(string: "data:application/x-apple-aspen-config;base64,\(data.base64EncodedString())")!
            safariViewOpened = true
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
        }
    }

    // MARK: - IPA / URL Installation Pipeline (100% Real LiveContainer Engine)

    func startInstallApp(_ fileUrl: URL) async {
        guard await notesRequireParentalAuthorization(for: .install) else { return }
        do {
            await MainActor.run {
                self.installStatusText = "Extraction & signature…"
                self.installProgressVisible = true
            }
            try await installIpaFile(fileUrl)
            try? FileManager.default.removeItem(at: fileUrl)
        } catch {
            await MainActor.run {
                errorInfo = error.localizedDescription
                errorShow = true
                self.installProgressVisible = false
            }
        }
    }

    nonisolated func decompress(_ path: String, _ destination: String, _ progress: Progress) async -> Int32 {
        extract(path, destination, progress)
    }

    func installIpaFile(_ url: URL) async throws {
        let fm = FileManager()
        let installProgress = Progress.discreteProgress(totalUnitCount: 100)
        await MainActor.run {
            self.installProgressPercentage = 0.0
            self.installStatusText = "Installation de \(url.deletingPathExtension().lastPathComponent)…"
        }
        self.installObserver = installProgress.observe(\.fractionCompleted) { p, _ in
            DispatchQueue.main.async {
                self.installProgressPercentage = Float(p.fractionCompleted)
            }
        }
        let decompressProgress = Progress.discreteProgress(totalUnitCount: 100)
        installProgress.addChild(decompressProgress, withPendingUnitCount: 80)

        let payloadPath = fm.temporaryDirectory.appendingPathComponent("Payload")
        if fm.fileExists(atPath: payloadPath.path) {
            try fm.removeItem(at: payloadPath)
        }

        guard await decompress(url.path, fm.temporaryDirectory.path, decompressProgress) == 0 else {
            throw "lc.appList.urlFileIsNotIpaError".loc
        }

        let payloadContents = try fm.contentsOfDirectory(atPath: payloadPath.path)
        guard let appBundleName = payloadContents.first(where: { $0.hasSuffix(".app") }) else {
            throw "lc.appList.bundleNotFondError".loc
        }

        let appFolderPath = payloadPath.appendingPathComponent(appBundleName)
        guard let newAppInfo = LCAppInfo(bundlePath: appFolderPath.path) else {
            throw "lc.appList.infoPlistCannotReadError".loc
        }

        var appRelativePath = "\(newAppInfo.bundleIdentifier()!.sanitizeNonACSII()).app"
        var outputFolder = LCPath.bundlePath.appendingPathComponent(appRelativePath)
        var appToReplace: LCAppModel? = nil

        var sameBundleIdApp = sharedModel.apps.filter { $0.appInfo.bundleIdentifier()! == newAppInfo.bundleIdentifier() }
        if sameBundleIdApp.isEmpty {
            sameBundleIdApp = sharedModel.hiddenApps.filter { $0.appInfo.bundleIdentifier()! == newAppInfo.bundleIdentifier() }
            if !sameBundleIdApp.isEmpty && !sharedModel.isHiddenAppUnlocked {
                if !(try await LCUtils.authenticateUser()) {
                    self.installProgressVisible = false
                    return
                }
            }
        }

        if fm.fileExists(atPath: outputFolder.path) || !sameBundleIdApp.isEmpty {
            appRelativePath = "\(newAppInfo.bundleIdentifier()!)_\(Int(CFAbsoluteTimeGetCurrent())).app"
            var opts = [AppReplaceOption(isReplace: false, nameOfFolderToInstall: appRelativePath)]
            for existing in sameBundleIdApp {
                opts.append(AppReplaceOption(isReplace: true, nameOfFolderToInstall: existing.appInfo.relativeBundlePath, appToReplace: existing))
            }
            self.installOptions = opts

            guard let chosen = await installReplaceAlert.open() else {
                self.installProgressVisible = false
                try? fm.removeItem(at: payloadPath)
                return
            }
            if let rep = chosen.appToReplace, rep.uiIsShared {
                outputFolder = LCPath.lcGroupBundlePath.appendingPathComponent(chosen.nameOfFolderToInstall)
            } else {
                outputFolder = LCPath.bundlePath.appendingPathComponent(chosen.nameOfFolderToInstall)
            }
            appRelativePath = chosen.nameOfFolderToInstall
            appToReplace = chosen.appToReplace
            if chosen.isReplace {
                try fm.removeItem(at: outputFolder)
            }
        }

        try fm.moveItem(at: appFolderPath, to: outputFolder)
        let finalNewApp = LCAppInfo(bundlePath: outputFolder.path)
        finalNewApp?.relativeBundlePath = appRelativePath

        guard let finalNewApp else {
            errorInfo = "lc.appList.appInfoInitError".loc
            errorShow = true
            return
        }

        var signError: String? = nil
        var signSuccess = false
        await withUnsafeContinuation { c in
            if appToReplace?.uiDontSign ?? false || LCUtils.appGroupUserDefault.bool(forKey: "LCDontSignApp") {
                finalNewApp.dontSign = true
            }
            finalNewApp.patchExecAndSignIfNeed(completionHandler: { success, error in
                signError = error
                signSuccess = success
                c.resume()
            }, progressHandler: { signProgress in
                if let signProgress {
                    installProgress.addChild(signProgress, withPendingUnitCount: 20)
                }
            }, forceSign: false)
        }

        if let signError {
            errorInfo = signSuccess ? "\("lc.appList.signSuccessWithError".loc)\n\n\(signError)" : signError.loc
            errorShow = true
        }

        if let appToReplace {
            LCAppModel.copy(fromApp: appToReplace, toAppInfo: finalNewApp)
        } else {
            finalNewApp.spoofSDKVersion = true
        }
        finalNewApp.installationDate = Date.now

        await MainActor.run {
            let newAppModel = LCAppModel(appInfo: finalNewApp, delegate: self)
            if let appToReplace {
                if appToReplace.uiIsHidden {
                    sharedModel.hiddenApps.removeAll { $0 == appToReplace }
                    sharedModel.hiddenApps.append(newAppModel)
                } else {
                    sharedModel.apps.removeAll { $0 == appToReplace }
                    sharedModel.apps.append(newAppModel)
                }
            } else {
                sharedModel.apps.append(newAppModel)
                if let urlSchemes = finalNewApp.urlSchemes(), urlSchemes.count > 0 {
                    UserDefaults.lcShared().mutableArrayValue(forKey: "LCGuestURLSchemes")
                        .addObjects(from: urlSchemes as! [Any])
                }
            }
            let feedback = UINotificationFeedbackGenerator()
            feedback.notificationOccurred(.success)
            self.installProgressVisible = false
            NotesParentalControlManager.shared.log(kind: "install", title: "App installée : \(newAppModel.displayName)")
            NotesParentalControlManager.shared.save()
        }
    }

    func startInstallFromUrl() async {
        guard let installUrlStr = await installUrlInput.open(), !installUrlStr.isEmpty else { return }
        if let url = URL(string: installUrlStr), url.scheme?.lowercased() == "itms-services" {
            await installFromPlist(urlStr: installUrlStr)
            return
        }
        await installFromUrl(urlStr: installUrlStr)
    }

    func installFromPlist(urlStr: String) async {
        if self.installProgressVisible || sharedModel.multiLCStatus == 2 { return }
        var plistUrlStr = urlStr.trimmingCharacters(in: .whitespacesAndNewlines)
        if plistUrlStr.lowercased().hasPrefix("itms-services://") {
            if let comps = URLComponents(string: plistUrlStr),
               let urlParam = comps.queryItems?.first(where: { $0.name == "url" })?.value {
                plistUrlStr = urlParam
            } else {
                errorInfo = "lc.appList.plistInvalidError".loc
                errorShow = true
                return
            }
        }
        guard let plistUrl = URL(string: plistUrlStr) else {
            errorInfo = "lc.appList.urlInvalidError".loc
            errorShow = true
            return
        }
        do {
            let (data, _) = try await URLSession.shared.data(from: plistUrl)
            guard let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                  let items = plist["items"] as? [[String: Any]],
                  let assets = items.first?["assets"] as? [[String: Any]],
                  let ipaUrlStr = assets.first(where: { ($0["kind"] as? String) == "software-package" })?["url"] as? String else {
                errorInfo = "lc.appList.plistParseError".loc
                errorShow = true
                return
            }
            await installFromUrl(urlStr: ipaUrlStr)
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
        }
    }

    func installFromUrl(urlStr: String) async {
        if self.installProgressVisible { return }
        if sharedModel.multiLCStatus == 2 {
            errorInfo = "lc.appList.manageInPrimaryTip".loc
            errorShow = true
            return
        }
        guard await notesRequireParentalAuthorization(for: .install) else { return }
        guard var installUrl = URL(string: urlStr) else {
            errorInfo = "lc.appList.urlInvalidError".loc
            errorShow = true
            return
        }

        await MainActor.run {
            self.installStatusText = "Téléchargement de l'IPA…"
            self.installProgressPercentage = 0.0
            self.installProgressVisible = true
        }
        defer {
            Task { @MainActor in self.installProgressVisible = false }
        }

        if installUrl.isFileURL {
            let ext = installUrl.pathExtension.lowercased()
            guard ext == "ipa" || ext == "tipa" else {
                errorInfo = "lc.appList.urlFileIsNotIpaError".loc
                errorShow = true
                return
            }
            let fm = FileManager.default
            var didStartAccessing = false
            if !fm.isReadableFile(atPath: installUrl.path),
               let bookmarkData = LCUtils.appGroupUserDefault.data(forKey: "LCLaunchExtensionFileBookmark") {
                do {
                    var isStale = false
                    let resolved = try URL(
                        resolvingBookmarkData: bookmarkData,
                        options: URL.BookmarkResolutionOptions(rawValue: 1 << 10),
                        relativeTo: nil,
                        bookmarkDataIsStale: &isStale
                    )
                    installUrl = resolved
                    didStartAccessing = resolved.startAccessingSecurityScopedResource()
                } catch {
                    errorInfo = error.localizedDescription
                    errorShow = true
                    return
                }
            }
            if !fm.isReadableFile(atPath: installUrl.path) && !didStartAccessing {
                didStartAccessing = installUrl.startAccessingSecurityScopedResource()
            }
            defer {
                if didStartAccessing { installUrl.stopAccessingSecurityScopedResource() }
            }
            do {
                try await installIpaFile(installUrl)
                if let docDir = fm.urls(for: .documentDirectory, in: .userDomainMask).first {
                    let inboxURL = docDir.appendingPathComponent("Inbox")
                    if installUrl.deletingLastPathComponent().standardizedFileURL == inboxURL.standardizedFileURL {
                        try? fm.removeItem(at: installUrl)
                    }
                }
            } catch {
                errorInfo = error.localizedDescription
                errorShow = true
            }
            return
        }

        do {
            let fm = FileManager.default
            let fileName = installUrl.lastPathComponent.isEmpty ? "downloaded_app.ipa" : installUrl.lastPathComponent
            let destURL = fm.temporaryDirectory.appendingPathComponent(fileName)
            if fm.fileExists(atPath: destURL.path) {
                try fm.removeItem(at: destURL)
            }
            try await downloadHelper.download(url: installUrl, to: destURL)
            if downloadHelper.cancelled { return }
            try await installIpaFile(destURL)
            try? fm.removeItem(at: destURL)
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
        }
    }

    func onOpenWebViewTapped() async {
        guard let urlToOpen = await webViewUrlInput.open(), !urlToOpen.isEmpty else { return }
        await openWebView(urlString: urlToOpen)
    }

    func openWebView(urlString: String) async {
        guard var comps = URLComponents(string: urlString), comps.url != nil else {
            errorInfo = "lc.appList.urlInvalidError".loc
            errorShow = true
            return
        }
        if comps.scheme == nil || comps.scheme!.isEmpty {
            comps.scheme = "https"
        }
        if comps.scheme?.lowercased() == "itms-services" {
            await installFromPlist(urlStr: urlString)
            return
        }
        if comps.scheme != "https" && comps.scheme != "http" {
            var appToLaunch: LCAppModel? = nil
            var lists = [sharedModel.apps]
            if sharedModel.isHiddenAppUnlocked || !LCUtils.appGroupUserDefault.bool(forKey: "LCStrictHiding") {
                lists.append(sharedModel.hiddenApps)
            }
            outer: for list in lists {
                for app in list {
                    if let schemes = app.appInfo.urlSchemes() {
                        for rawScheme in schemes {
                            if let s = rawScheme as? String, s == comps.scheme {
                                appToLaunch = app
                                break outer
                            }
                        }
                    }
                }
            }
            guard let appToLaunch else {
                errorInfo = "lc.appList.schemeCannotOpenError %@".localizeWithFormat(comps.scheme!)
                errorShow = true
                return
            }
            do {
                try await appToLaunch.runApp(urlStr: comps.url!.absoluteString)
            } catch {
                errorInfo = error.localizedDescription
                errorShow = true
            }
            return
        }
        webViewURL = comps.url!
        webViewOpened = true
    }

    // MARK: - LCAppModelDelegate Conformance

    func closeNavigationView() {
        selectedAppForSettings = nil
    }

    func changeAppVisibility(app: LCAppModel) {
        DispatchQueue.main.async {
            if app.appInfo.isHidden {
                sharedModel.apps.removeAll { $0 == app }
                if !sharedModel.hiddenApps.contains(app) {
                    sharedModel.hiddenApps.append(app)
                }
                if let schemes = app.appInfo.urlSchemes() as? [Any] {
                    UserDefaults.lcShared().mutableArrayValue(forKey: "LCGuestURLSchemes")
                        .removeObjects(in: schemes)
                }
            } else {
                sharedModel.hiddenApps.removeAll { $0 == app }
                if !sharedModel.apps.contains(app) {
                    sharedModel.apps.append(app)
                }
                if let schemes = app.appInfo.urlSchemes() as? [Any] {
                    UserDefaults.lcShared().mutableArrayValue(forKey: "LCGuestURLSchemes")
                        .addObjects(from: schemes)
                }
            }
        }
    }

    func jitLaunch(appName: String, classicMode: UInt) async {
        await jitLaunch(withScript: "", appName: appName, classicMode: classicMode)
    }

    func jitLaunch(withScript script: String, appName: String, classicMode: UInt) async {
        await MainActor.run { jitLog = "" }
        let enableJITTask = Task {
            let ok = await LCUtils.askForJIT(withScript: script, appName: appName, classicMode: classicMode) { msg in
                Task { @MainActor in self.jitLog += "\(msg)\n" }
            }
            // Moteur intégré : le JIT est prêt, on lance l'app tout de suite
            // (les moteurs externes reviennent dans Note's puis l'utilisateur
            // touche « Lancer maintenant »).
            if ok, JITEnablerType.current(in: LCUtils.appGroupUserDefault) == .BuiltIn {
                await MainActor.run {
                    jitAlert.close(result: true)
                }
            }
        }
        guard let result = await jitAlert.open(), result else {
            UserDefaults.standard.removeObject(forKey: "selected")
            enableJITTask.cancel()
            return
        }
        LCSharedUtils.launchToGuestApp(withClassicMode: classicMode)
    }

    func jitLaunch(withPID pid: Int, withScript script: String?, appName: String) async {
        await MainActor.run {
            let encodedData = script?.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)
            if let jitEnabler = Optional(JITEnablerType.current(in: LCUtils.appGroupUserDefault)) {
                if jitEnabler == .BuiltIn {
                    // Moteur intégré (Note's) : attache le débogueur au PID de
                    // l'app (LiveProcess) depuis Note's, sans app externe.
                    Task {
                        let result = await LCUtils.enableBuiltInJIT(forPID: pid, script: script, appName: appName)
                        if !result.ok {
                            await MainActor.run {
                                errorInfo = result.summary
                                errorShow = true
                            }
                        }
                    }
                    return
                }
                if jitEnabler == .StosDebug || jitEnabler == .StosDebugLC {
                    let encoded = encodedData.map { "&script=\($0)" } ?? ""
                    if let url = URL(string: "stosdebug://enableJIT?bundleId=\(Bundle.main.bundleIdentifier!)&appName=\(appName)&pid=\(pid)&forcePID=true\(encoded)") {
                        if jitEnabler == .StosDebugLC {
                            Task { await openWebView(urlString: url.absoluteString) }
                        } else {
                            UIApplication.shared.open(url)
                        }
                    }
                    return
                }
                let encoded = encodedData.map { "&script-data=\($0)" } ?? ""
                if let url = URL(string: "stikjit://enable-jit?bundle-id=\(Bundle.main.bundleIdentifier!)&pid=\(pid)\(encoded)") {
                    if jitEnabler == .StikJITLC {
                        Task { await openWebView(urlString: url.absoluteString) }
                    } else {
                        UIApplication.shared.open(url)
                    }
                }
            }
        }
    }

    func showRunWhenMultitaskAlert() async -> Bool? {
        await runWhenMultitaskAlert.open()
    }

    // MARK: - Deep-Link Handler

    func handleURL(url: URL) {
        if url.isFileURL {
            Task { await installFromUrl(urlStr: url.absoluteString) }
            return
        }
        if url.scheme == "sidestore" && UserDefaults.sideStoreExist() {
            UserDefaults.standard.setValue(url.absoluteString, forKey: "launchAppUrlScheme")
            LCUtils.openSideStore(delegate: self)
            return
        }
        if url.host == "open-web-page" || url.host == "open-url" {
            if let comp = URLComponents(url: url, resolvingAgainstBaseURL: false),
               let val = comp.queryItems?.first?.value,
               let data = Data(base64Encoded: val),
               let decoded = String(data: data, encoding: .utf8) {
                Task { await openWebView(urlString: decoded) }
            }
        } else if url.host == "livecontainer-launch" {
            if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                var bundleId: String? = nil
                var containerName: String? = nil
                var forceJIT: Bool? = nil
                var urlStr: String? = nil
                for item in comps.queryItems ?? [] {
                    switch item.name {
                    case "bundle-name": bundleId = item.value
                    case "container-folder-name": containerName = item.value
                    case "jit":
                        if item.value == "true" { forceJIT = true }
                        else if item.value == "false" { forceJIT = false }
                    case "open-url":
                        if let v = item.value, let d = Data(base64Encoded: v), let s = String(data: d, encoding: .utf8) {
                            urlStr = s
                        }
                    default: break
                    }
                }
                if let bundleId, bundleId != "ui" {
                    Task {
                        await launchAppWithBundleId(bundleId: bundleId, container: containerName, urlStr: urlStr, forceJIT: forceJIT)
                    }
                }
            }
        } else if url.host == "install" {
            if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
               let installUrl = comps.queryItems?.first(where: { $0.name == "url" })?.value {
                Task { await installFromUrl(urlStr: installUrl) }
            }
        }
    }

    private func launchAppWithBundleId(bundleId: String, container: String?, urlStr: String?, forceJIT: Bool?) async {
        guard !bundleId.isEmpty else { return }
        var found = sharedModel.apps.first { $0.appInfo.relativeBundlePath == bundleId }
        if found == nil && !LCUtils.appGroupUserDefault.bool(forKey: "LCStrictHiding") {
            found = sharedModel.hiddenApps.first { $0.appInfo.relativeBundlePath == bundleId }
        }
        if found == nil && bundleId == "builtinSideStore" {
            found = LCAppModel(appInfo: BuiltInSideStoreAppInfo.shared, delegate: self)
        }
        guard let found else {
            errorInfo = "lc.appList.appNotFoundError".loc
            errorShow = true
            return
        }
        let appName = found.appInfo.displayName() ?? bundleId
        let parentalKey = found.appInfo.bundleIdentifier() ?? bundleId
        let parentalDecision = parental.decision(for: parentalKey, name: appName)
        if !parentalDecision.allowed {
            parental.logBlocked(appName: appName, reasonTitle: parentalDecision.title)
            parentalBlockedInfo = ParentalBlockedInfo(bundleID: parentalKey, bundlePath: bundleId, name: appName, decision: parentalDecision)
            return
        }
        parental.beginUsage(bundleID: parentalKey, name: appName)
        do {
            try await found.runApp(multitask: nil, containerFolderName: container, urlStr: urlStr, forceJIT: forceJIT)
        } catch {
            parental.cancelUsage()
            errorInfo = error.localizedDescription
            errorShow = true
        }
    }
}

// MARK: - Authentic iPhone SpringBoard Squircle App Icon Cell

private struct SpringBoardAppIconCell: View {
    @ObservedObject var model: LCAppModel
    let darkModeIcon: Bool
    let isJiggling: Bool
    var iconSize: CGFloat = 64
    var labelWidth: CGFloat = 74
    var labelFontSize: CGFloat = 11.5
    var showLabel: Bool = true
    var lightLabel: Bool = false
    var isInDock: Bool = false
    var canAddToDock: Bool = true

    let onTapIcon: () -> Void
    let onLaunchMultitask: () -> Void
    let onOpenAppSettings: () -> Void
    let onForceResign: () -> Void
    let onOpenDataFolder: () -> Void
    let onCreateWebClip: () -> Void
    let onCopyLaunchURL: () -> Void
    let onToggleHidden: () -> Void
    let onEnterJiggleMode: () -> Void
    let onRequestDelete: () -> Void
    var onToggleDock: () -> Void = {}

    @Environment(\.colorScheme) private var colorScheme
    @State private var jiggleToggle = false

    private var iconUIImage: UIImage {
        let useDark = darkModeIcon && colorScheme == .dark
        return model.appInfo.iconIsDarkIcon(useDark) ?? UIImage(named: "DefaultIcon") ?? UIImage()
    }

    private var isUsingMultitaskNow: Bool {
        if #available(iOS 16.0, *),
           let folder = model.uiSelectedContainer?.folderName {
            return MultitaskManager.isUsing(container: folder)
        }
        return false
    }

    var body: some View {
        VStack(spacing: 6) {
            ZStack(alignment: .topLeading) {
                Button(action: onTapIcon) {
                    ZStack {
                        let squircle = RoundedRectangle(cornerRadius: iconSize * 0.234, style: .continuous)

                        // Zoomed full-bleed borderless squircle (zero white edge border)
                        Image(uiImage: iconUIImage)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fill)
                            .scaleEffect(1.10)
                            .frame(width: iconSize, height: iconSize)
                            .clipShape(squircle)
                            .shadow(
                                color: Color.black.opacity(colorScheme == .dark ? 0.38 : 0.15),
                                radius: 7,
                                x: 0,
                                y: 4
                            )

                        // Authentic iOS SpringBoard Signing / Launching Overlay
                        if model.isSigningInProgress || model.isAppRunning {
                            squircle
                                .fill(Color.black.opacity(0.48))
                                .frame(width: iconSize, height: iconSize)
                                .overlay {
                                    if model.isSigningInProgress {
                                        SpringBoardPieProgress(progress: model.signProgress)
                                            .frame(width: iconSize * 0.53, height: iconSize * 0.53)
                                    } else {
                                        ProgressView()
                                            .progressViewStyle(.circular)
                                            .tint(.white)
                                    }
                                }
                        }

                        // Subtle JIT / Multitask Corner Pill
                        VStack {
                            Spacer()
                            HStack {
                                Spacer()
                                if isUsingMultitaskNow {
                                    Circle()
                                        .fill(Color.green)
                                        .frame(width: 9, height: 9)
                                        .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                                        .padding(3)
                                } else if model.uiIsJITNeeded {
                                    Image(systemName: "bolt.fill")
                                        .font(.system(size: 8, weight: .bold))
                                        .foregroundColor(.white)
                                        .padding(3.5)
                                        .background(Color.orange, in: Circle())
                                        .padding(2)
                                }
                            }
                        }
                        .frame(width: iconSize, height: iconSize)
                    }
                }
                .buttonStyle(SpringBoardIconPressStyle())
                .accessibilityLabel(Text(model.displayName))
                .contextMenu {
                    appContextMenu
                }

                // SpringBoard Jiggle "-" Delete Badge (apps privées et partagées)
                if isJiggling {
                    Button(action: onRequestDelete) {
                        Image(systemName: "minus")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.black.opacity(0.8))
                            .frame(width: 22, height: 22)
                            .background(Color(white: 0.88), in: Circle())
                            .shadow(color: .black.opacity(0.25), radius: 2, x: 0, y: 1)
                    }
                    .offset(x: -7, y: -7)
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .rotationEffect(.degrees(isJiggling ? (jiggleToggle ? 1.8 : -1.8) : 0))
            .onChange(of: isJiggling) { active in
                if active {
                    withAnimation(.easeInOut(duration: 0.13).repeatForever(autoreverses: true)) {
                        jiggleToggle = true
                    }
                } else {
                    withAnimation(.easeOut(duration: 0.15)) {
                        jiggleToggle = false
                    }
                }
            }
            .onAppear {
                if isJiggling {
                    withAnimation(.easeInOut(duration: 0.13).repeatForever(autoreverses: true)) {
                        jiggleToggle = true
                    }
                }
            }

            // Crisp Home Screen App Label
            if showLabel {
                Text(model.isSigningInProgress ? NSLocalizedString("Signature…", comment: "") : model.displayName)
                    .font(.system(size: labelFontSize, weight: .medium))
                    .foregroundColor(lightLabel ? .white : .primary)
                    .shadow(color: lightLabel ? Color.black.opacity(0.45) : .clear, radius: 2, x: 0, y: 1)
                    .lineLimit(1)
                    .frame(maxWidth: labelWidth)
            }
        }
    }

    @ViewBuilder
    private var appContextMenu: some View {
        Section {
            Button(action: onTapIcon) {
                Label("Ouvrir", systemImage: "play.fill")
            }

            if #available(iOS 16.0, *) {
                Button(action: onLaunchMultitask) {
                    Label(
                        model.shouldLaunchInMultitaskMode ? "Ouvrir en plein écran" : "Ouvrir en fenêtre multitâche",
                        systemImage: "macwindow.badge.plus"
                    )
                }
            }
        }

        if model.uiContainers.count > 1 {
            Menu {
                ForEach(model.uiContainers, id: \.folderName) { container in
                    Button {
                        model.uiSelectedContainer = container
                    } label: {
                        HStack {
                            Text(container.name)
                            if container == model.uiSelectedContainer {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                Label("Conteneur actif", systemImage: "shippingbox")
            }
        }

        Section {
            Button(action: onOpenAppSettings) {
                Label("Réglages de l'app", systemImage: "slider.horizontal.3")
            }

            Button(action: onForceResign) {
                Label("Re-signer (ZSign)", systemImage: "signature")
            }

            if !model.uiIsShared, model.uiSelectedContainer != nil {
                Button(action: onOpenDataFolder) {
                    Label("Dossier de données", systemImage: "folder")
                }
            }

            Menu {
                Button(action: onCreateWebClip) {
                    Label("Créer un raccourci écran d'accueil", systemImage: "appclip")
                }
                Button(action: onCopyLaunchURL) {
                    Label("Copier l'URL de lancement", systemImage: "link")
                }
            } label: {
                Label("Raccourcis", systemImage: "plus.app")
            }
        }

        Section {
            if isInDock {
                Button(action: onToggleDock) {
                    Label("Retirer du Dock", systemImage: "dock.arrow.down.rectangle")
                }
            } else if canAddToDock {
                Button(action: onToggleDock) {
                    Label("Ajouter au Dock", systemImage: "dock.arrow.up.rectangle")
                }
            }

            Button(action: onEnterJiggleMode) {
                Label("Modifier l'écran d'accueil", systemImage: "apps.iphone")
            }

            Button(action: onToggleHidden) {
                Label(model.uiIsHidden ? "Rendre visible" : "Masquer l'app", systemImage: model.uiIsHidden ? "eye" : "eye.slash")
            }

            Button(role: .destructive, action: onRequestDelete) {
                Label("Supprimer l'app", systemImage: "trash")
            }
        }
    }
}

extension LCAppModel: Identifiable {
    public var id: ObjectIdentifier {
        ObjectIdentifier(self)
    }
}

private struct SpringBoardIconPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.90 : 1.0)
            .brightness(configuration.isPressed ? -0.06 : 0.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

private struct SpringBoardPieProgress: View {
    var progress: Double

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.35), lineWidth: 2.2)
            Circle()
                .trim(from: 0, to: max(0.06, min(1.0, progress)))
                .stroke(Color.white, style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.12), value: progress)
        }
    }
}
