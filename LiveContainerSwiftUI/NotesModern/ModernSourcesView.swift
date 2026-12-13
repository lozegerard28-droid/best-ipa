//
//  ModernSourcesView.swift
//  Note's
//
//  Apple App Store-Style Sources & IPA Discovery Hub
//

import Foundation
import SwiftUI
import UIKit

struct ModernSourcesView: View {
    @StateObject private var viewModel = AltStoreSourcesViewModel()
    @EnvironmentObject private var sharedModel: SharedModel
    @Environment(\.colorScheme) private var colorScheme

    @State private var selectedSegment: SourcesSegment = .catalogue
    @State private var searchQuery: String = ""
    @State private var showAddSourceSheet = false
    @State private var newSourceURLText = ""
    @State private var isAddingSource = false
    @State private var errorMessage: String? = nil
    @State private var selectedCatalogEntry: CatalogEntry? = nil
    @State private var isViewAppeared = false

    enum SourcesSegment: String, CaseIterable, Identifiable {
        case catalogue = "Catalogue"
        case updates = "Mises à jour"
        case depots = "Dépôts"
        var id: String { rawValue }
    }

    struct CatalogEntry: Identifiable, Hashable {
        var id: String { "\(sourceURL.absoluteString)::\(app.bundleIdentifier)::\(app.name)" }
        let sourceName: String
        let sourceURL: URL
        let app: AltStoreSourceApp
    }

    struct SourceUpdateItem: Identifiable {
        var id: String { entry.id }
        let entry: CatalogEntry
        let installed: LCAppModel
        let installedVersion: String
        let newVersion: String
        let downloadURL: URL
    }

    /// Installed apps for which a connected repository publishes a newer version.
    private var availableUpdates: [SourceUpdateItem] {
        var installedApps = sharedModel.apps
        if sharedModel.isHiddenAppUnlocked {
            installedApps.append(contentsOf: sharedModel.hiddenApps)
        }
        guard !installedApps.isEmpty else { return [] }
        var bestByBundle: [String: CatalogEntry] = [:]
        for item in viewModel.sources {
            guard let source = item.source else { continue }
            for app in source.apps {
                guard let newVersion = app.latestVersion?.version else { continue }
                let entry = CatalogEntry(sourceName: source.name, sourceURL: item.url, app: app)
                if let current = bestByBundle[app.bundleIdentifier],
                   let currentVersion = current.app.latestVersion?.version,
                   !NotesVersionCompare.isNewer(newVersion, than: currentVersion) {
                    continue
                }
                bestByBundle[app.bundleIdentifier] = entry
            }
        }
        var result: [SourceUpdateItem] = []
        for installed in installedApps {
            guard let entry = bestByBundle[installed.bundleIdentifier],
                  let latest = entry.app.latestVersion else { continue }
            let installedVersion: String = installed.appInfo.version() ?? ""
            guard !installedVersion.isEmpty,
                  NotesVersionCompare.isNewer(latest.version, than: installedVersion) else { continue }
            if result.contains(where: { $0.entry.id == entry.id }) { continue }
            result.append(SourceUpdateItem(
                entry: entry,
                installed: installed,
                installedVersion: installedVersion,
                newVersion: latest.version,
                downloadURL: latest.downloadURL
            ))
        }
        return result.sorted { $0.entry.app.name.localizedCaseInsensitiveCompare($1.entry.app.name) == .orderedAscending }
    }

    private func updateItem(for entry: CatalogEntry) -> SourceUpdateItem? {
        availableUpdates.first { $0.entry.app.bundleIdentifier == entry.app.bundleIdentifier }
    }

    private var allCatalogEntries: [CatalogEntry] {
        var list: [CatalogEntry] = []
        for item in viewModel.sources {
            guard let source = item.source else { continue }
            for app in source.apps {
                list.append(CatalogEntry(sourceName: source.name, sourceURL: item.url, app: app))
            }
        }
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return list }
        return list.filter { entry in
            entry.app.name.localizedCaseInsensitiveContains(trimmed) ||
            entry.app.bundleIdentifier.localizedCaseInsensitiveContains(trimmed) ||
            (entry.app.subtitle?.localizedCaseInsensitiveContains(trimmed) ?? false) ||
            entry.sourceName.localizedCaseInsensitiveContains(trimmed)
        }
    }

    var body: some View {
        NavigationView {
            ZStack {
                NotesAmbientWallpaper()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        // Segmented Apple Pill Control
                        Picker("Affichage", selection: $selectedSegment) {
                            ForEach(SourcesSegment.allCases) { seg in
                                Text(segmentTitle(seg)).tag(seg)
                            }
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal, 18)
                        .padding(.top, 4)

                        if viewModel.sources.isEmpty {
                            emptySourcesHeroCard
                                .padding(.horizontal, 18)
                                .padding(.top, 18)
                        } else if selectedSegment == .catalogue {
                            catalogueContent
                        } else if selectedSegment == .updates {
                            updatesContent
                        } else {
                            repositoriesListContent
                        }
                    }
                    .padding(.bottom, 32)
                    .frame(maxWidth: 920)
                    .frame(maxWidth: .infinity)
                }
                .refreshable {
                    await viewModel.refreshAllSources()
                }
            }
            .navigationTitle("Sources")
            .searchable(text: $searchQuery, prompt: "Apps, identifiants, dépôts…")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if viewModel.isRefreshingAll {
                        ProgressView()
                    } else if !viewModel.sources.isEmpty {
                        Button {
                            Task { await viewModel.refreshAllSources() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 15.5, weight: .semibold))
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showAddSourceSheet = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus")
                                .font(.system(size: 13.5, weight: .bold))
                            Text("Ajouter")
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            LinearGradient(
                                colors: [
                                    Color(red: 1.0, green: 0.62, blue: 0.10),
                                    Color(red: 0.95, green: 0.44, blue: 0.02)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            in: Capsule()
                        )
                    }
                }
            }
            .sheet(isPresented: $showAddSourceSheet) {
                addRepositorySheet
            }
            .sheet(item: $selectedCatalogEntry) { entry in
                AppStoreProductDetailSheet(
                    entry: entry,
                    installedApp: findInstalledApp(bundleID: entry.app.bundleIdentifier),
                    onInstallURL: { downloadURL in
                        selectedCatalogEntry = nil
                        triggerInstall(downloadURL: downloadURL)
                    }
                )
            }
            .alert("Sources", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .onAppear {
            viewModel.loadSourcesIfNeeded()
            if !isViewAppeared {
                isViewAppeared = true
                if sharedModel.selectedTab == .sources, let link = sharedModel.deepLink {
                    sharedModel.deepLink = nil
                    handleDeepLink(link)
                }
            }
        }
        .onChange(of: sharedModel.deepLink) { link in
            guard sharedModel.selectedTab == .sources, let link else { return }
            sharedModel.deepLink = nil
            handleDeepLink(link)
        }
    }

    // MARK: - Subviews

    private func segmentTitle(_ seg: SourcesSegment) -> String {
        if seg == .updates {
            let count = availableUpdates.count
            return count > 0 ? "Mises à jour (\(count))" : "Mises à jour"
        }
        return seg.rawValue
    }

    @ViewBuilder
    private var updatesContent: some View {
        let updates = availableUpdates
        if updates.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 40))
                    .foregroundColor(.green)
                    .padding(.top, 36)
                Text("Toutes vos apps sont à jour")
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                Text("Note's compare les versions installées avec celles de vos dépôts. Tirez pour actualiser ou touchez ↻.")
                    .font(.system(size: 13.5))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 36)
            }
            .frame(maxWidth: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Disponibles")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                    Spacer()
                    Text("\(updates.count)")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundColor(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(Color.red, in: Capsule())
                }
                .padding(.horizontal, 18)

                VStack(spacing: 0) {
                    ForEach(Array(updates.enumerated()), id: \.element.id) { idx, item in
                        updateRow(item)
                        if idx < updates.count - 1 {
                            Divider().padding(.leading, 86)
                        }
                    }
                }
                .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .padding(.horizontal, 18)

                Text("La mise à jour remplace le paquet de l'app ; ses données et conteneurs sont conservés.")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 22)
            }
        }
    }

    private func updateRow(_ item: SourceUpdateItem) -> some View {
        HStack(spacing: 14) {
            SourceAsyncSquircleIcon(url: item.entry.app.iconURL, size: 56)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.entry.app.name)
                    .font(.system(size: 16, weight: .semibold))
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text("v\(item.installedVersion)")
                        .foregroundColor(.secondary)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(.secondary)
                    Text("v\(item.newVersion)")
                        .foregroundColor(Color(red: 0.96, green: 0.50, blue: 0.02))
                        .fontWeight(.semibold)
                }
                .font(.system(size: 12.5, design: .rounded))
                .lineLimit(1)
                Text(item.entry.sourceName)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary.opacity(0.8))
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button {
                triggerInstall(downloadURL: item.downloadURL)
            } label: {
                Text("METTRE À JOUR")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6.5)
                    .background(NotesPalette.accentGradient, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .onTapGesture {
            selectedCatalogEntry = item.entry
        }
    }

    private var emptySourcesHeroCard: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle()
                    .fill(Color.orange.opacity(0.14))
                    .frame(width: 78, height: 78)
                Image(systemName: "sparkles.rectangle.stack.fill")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundColor(Color(red: 0.96, green: 0.52, blue: 0.04))
            }

            VStack(spacing: 6) {
                Text("Ajoutez vos dépôts AltStore / SideStore")
                    .font(.system(size: 19, weight: .bold, design: .rounded))
                    .multilineTextAlignment(.center)
                Text("Collez l'URL d'une source JSON compatible AltStore ou SideStore pour parcourir et installer vos IPA en un toucher.")
                    .font(.system(size: 14))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
            }

            Button {
                showAddSourceSheet = true
            } label: {
                Label("Ajouter une source JSON", systemImage: "link.badge.plus")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundColor(.white)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                    .background(
                        LinearGradient(
                            colors: [
                                Color(red: 1.0, green: 0.62, blue: 0.10),
                                Color(red: 0.95, green: 0.44, blue: 0.02)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        in: Capsule()
                    )
            }
        }
        .padding(.vertical, 34)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
        .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    @ViewBuilder
    private var catalogueContent: some View {
        if allCatalogEntries.isEmpty {
            VStack(spacing: 10) {
                if viewModel.sources.contains(where: { $0.isLoading }) {
                    ProgressView("Chargement des dépôts…")
                        .padding(.top, 40)
                } else {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 34))
                        .foregroundColor(.secondary.opacity(0.5))
                        .padding(.top, 36)
                    Text("Aucune application trouvée")
                        .font(.system(size: 16.5, weight: .semibold))
                        .foregroundColor(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
        } else {
            // Featured Horizontal Cards if not searching
            if searchQuery.isEmpty && allCatalogEntries.count >= 2 {
                VStack(alignment: .leading, spacing: 10) {
                    Text("À la une")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .padding(.horizontal, 18)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) {
                            ForEach(Array(allCatalogEntries.prefix(5))) { entry in
                                featuredCard(for: entry)
                            }
                        }
                        .padding(.horizontal, 18)
                    }
                }
            }

            // App Store Vertical List
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Toutes les applications")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                    Spacer()
                    Text("\(allCatalogEntries.count)")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                }
                .padding(.horizontal, 18)

                VStack(spacing: 0) {
                    ForEach(Array(allCatalogEntries.enumerated()), id: \.element.id) { idx, entry in
                        appStoreRow(for: entry)
                        if idx < allCatalogEntries.count - 1 {
                            Divider().padding(.leading, 86)
                        }
                    }
                }
                .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .padding(.horizontal, 18)
            }
        }
    }

    private func featuredCard(for entry: CatalogEntry) -> some View {
        let tint = entry.app.tintColor ?? Color(red: 0.96, green: 0.52, blue: 0.05)
        return Button {
            selectedCatalogEntry = entry
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                Text(entry.sourceName.uppercased())
                    .font(.system(size: 10.5, weight: .bold))
                    .tracking(0.8)
                    .foregroundColor(tint)

                HStack(spacing: 12) {
                    SourceAsyncSquircleIcon(url: entry.app.iconURL, size: 54)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.app.name)
                            .font(.system(size: 16.5, weight: .bold, design: .rounded))
                            .foregroundColor(.primary)
                            .lineLimit(1)
                        Text(entry.app.subtitle ?? entry.app.developerName ?? entry.app.bundleIdentifier)
                            .font(.system(size: 12.5))
                            .foregroundColor(.secondary)
                            .lineLimit(2)
                    }
                }

                Spacer(minLength: 0)

                HStack {
                    if let ver = entry.app.latestVersion?.version {
                        Text("v\(ver)")
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    getOrOpenCapsule(for: entry)
                }
            }
            .padding(16)
            .frame(width: 268, height: 152)
            .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(tint.opacity(0.18), lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
    }

    private func appStoreRow(for entry: CatalogEntry) -> some View {
        Button {
            selectedCatalogEntry = entry
        } label: {
            HStack(spacing: 14) {
                SourceAsyncSquircleIcon(url: entry.app.iconURL, size: 56)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(entry.app.name)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(.primary)
                            .lineLimit(1)
                        if entry.app.isBeta {
                            Text("BETA")
                                .font(.system(size: 9, weight: .bold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Color.orange.opacity(0.18), in: Capsule())
                                .foregroundColor(.orange)
                        }
                    }

                    Text(entry.app.subtitle ?? entry.app.developerName ?? entry.sourceName)
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                        .lineLimit(1)

                    HStack(spacing: 8) {
                        if let v = entry.app.latestVersion?.version {
                            Text("v\(v)")
                        }
                        if let bytes = entry.app.latestVersion?.size, bytes > 0 {
                            Text("• \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))")
                        }
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary.opacity(0.8))
                }

                Spacer(minLength: 8)

                getOrOpenCapsule(for: entry)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func getOrOpenCapsule(for entry: CatalogEntry) -> some View {
        let installed = findInstalledApp(bundleID: entry.app.bundleIdentifier)
        if installed != nil, let update = updateItem(for: entry) {
            Button {
                triggerInstall(downloadURL: update.downloadURL)
            } label: {
                Text("MAJ")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 6.5)
                    .background(NotesPalette.accentGradient, in: Capsule())
            }
            .buttonStyle(.plain)
        } else if let dl = entry.app.latestVersion?.downloadURL {
            // Toujours installable : plusieurs copies possibles. Grisé quand l'app
            // est déjà installée, pour comprendre l'état au premier coup d'œil.
            let dejaInstalle = installed != nil
            Button {
                triggerInstall(downloadURL: dl)
            } label: {
                Text(dejaInstalle ? "INSTALLER" : "OBTENIR")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundColor(dejaInstalle ? Color.secondary : Color(red: 0.96, green: 0.50, blue: 0.02))
                    .padding(.horizontal, 15)
                    .padding(.vertical, 6.5)
                    .background(dejaInstalle ? Color.secondary.opacity(0.14) : Color.primary.opacity(0.08), in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    private var repositoriesListContent: some View {
        VStack(spacing: 12) {
            ForEach(viewModel.sources, id: \.id) { item in
                HStack(spacing: 14) {
                    SourceAsyncSquircleIcon(url: item.primaryIconURL, size: 48)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.displayName)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(.primary)
                            .lineLimit(1)

                        if let err = item.error {
                            Text(err)
                                .font(.system(size: 12))
                                .foregroundColor(.red)
                                .lineLimit(2)
                        } else {
                            Text("\(item.source?.apps.count ?? 0) applications • \(item.url.host ?? item.url.absoluteString)")
                                .font(.system(size: 12.5))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer()

                    if item.isLoading {
                        ProgressView()
                    } else {
                        Menu {
                            Button {
                                Task { await viewModel.refreshSource(item) }
                            } label: {
                                Label("Actualiser", systemImage: "arrow.clockwise")
                            }
                            Button {
                                UIPasteboard.general.string = item.url.absoluteString
                            } label: {
                                Label("Copier l'URL", systemImage: "doc.on.doc")
                            }
                            Button(role: .destructive) {
                                viewModel.removeSource(item)
                            } label: {
                                Label("Supprimer le dépôt", systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle.fill")
                                .font(.system(size: 22))
                                .symbolRenderingMode(.hierarchical)
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .padding(14)
                .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .contentShape(Rectangle())
                .onTapGesture {
                    // Comme sur SideStore : le tap hors du menu ouvre la page du dépôt
                    // (le site publié si présent, sinon l'URL de la source).
                    let page = item.source?.website ?? item.url
                    UIApplication.shared.open(page)
                }
            }
        }
        .padding(.horizontal, 18)
    }

    private var addRepositorySheet: some View {
        NavigationView {
            Form {
                Section {
                    TextField("https://exemple.com/source.json", text: $newSourceURLText)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)

                    if let clip = UIPasteboard.general.string, clip.contains("http") {
                        Button {
                            newSourceURLText = clip.trimmingCharacters(in: .whitespacesAndNewlines)
                        } label: {
                            Label("Coller depuis le presse-papiers", systemImage: "doc.on.clipboard")
                        }
                    }
                } header: {
                    Text("URL du dépôt JSON")
                } footer: {
                    Text("Compatible avec tous les dépôts JSON au format AltStore, SideStore et Feather.")
                }
            }
            .navigationTitle("Nouvelle Source")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Annuler") {
                        showAddSourceSheet = false
                        newSourceURLText = ""
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if isAddingSource {
                        ProgressView()
                    } else {
                        Button("Ajouter") {
                            Task {
                                isAddingSource = true
                                let err = await viewModel.addSource(from: newSourceURLText)
                                isAddingSource = false
                                if let err {
                                    errorMessage = err
                                } else {
                                    newSourceURLText = ""
                                    showAddSourceSheet = false
                                }
                            }
                        }
                        .font(.system(size: 16, weight: .semibold))
                        .disabled(newSourceURLText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func findInstalledApp(bundleID: String) -> LCAppModel? {
        sharedModel.apps.first { $0.bundleIdentifier == bundleID }
    }

    private func triggerInstall(downloadURL: URL) {
        if sharedModel.multiLCStatus == 2 {
            errorMessage = "lc.appList.manageInPrimaryTip".loc
            return
        }
        let impact = UIImpactFeedbackGenerator(style: .medium)
        impact.impactOccurred()
        NotificationCenter.default.post(
            name: NSNotification.InstallAppNotification,
            object: ["url": downloadURL]
        )
    }

    private func handleDeepLink(_ url: URL) {
        guard url.host?.lowercased() == "source",
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let sourceParam = comps.queryItems?.first(where: { $0.name.lowercased() == "url" })?.value else {
            return
        }
        Task {
            if let err = await viewModel.addSource(from: sourceParam) {
                errorMessage = err
            }
        }
    }
}

// MARK: - App Store Product Detail Sheet

private struct AppStoreProductDetailSheet: View {
    let entry: ModernSourcesView.CatalogEntry
    let installedApp: LCAppModel?
    let onInstallURL: (URL) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // Header
                    HStack(alignment: .top, spacing: 16) {
                        SourceAsyncSquircleIcon(url: entry.app.iconURL, size: 84)

                        VStack(alignment: .leading, spacing: 6) {
                            Text(entry.app.name)
                                .font(.system(size: 22, weight: .bold, design: .rounded))
                            Text(entry.app.developerName ?? entry.sourceName)
                                .font(.system(size: 14.5, weight: .medium))
                                .foregroundColor(.secondary)

                            Spacer(minLength: 4)

                            if let dl = entry.app.latestVersion?.downloadURL {
                                // Toujours installable (copies multiples) : gris quand
                                // l'app est déjà installée, orange sinon.
                                let dejaInstalle = installedApp != nil
                                Button {
                                    onInstallURL(dl)
                                } label: {
                                    Text(dejaInstalle ? "INSTALLER" : "OBTENIR")
                                        .font(.system(size: 14, weight: .bold, design: .rounded))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 22)
                                        .padding(.vertical, 8)
                                        .background(dejaInstalle ? Color.secondary : Color(red: 0.96, green: 0.50, blue: 0.02), in: Capsule())
                                }
                            }
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 12)

                    Divider().padding(.horizontal, 20)

                    // Release Notes
                    if let latest = entry.app.latestVersion {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Nouveautés")
                                    .font(.system(size: 18, weight: .bold, design: .rounded))
                                Spacer()
                                Text("Version \(latest.version)")
                                    .font(.system(size: 13.5))
                                    .foregroundColor(.secondary)
                            }
                            if let notes = latest.localizedDescription, !notes.isEmpty {
                                Text(notes)
                                    .font(.system(size: 14.5))
                                    .foregroundColor(.primary.opacity(0.88))
                            }
                        }
                        .padding(.horizontal, 20)
                    }

                    // Screenshots
                    if !entry.app.screenshots.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Aperçu")
                                .font(.system(size: 18, weight: .bold, design: .rounded))
                                .padding(.horizontal, 20)

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 12) {
                                    ForEach(entry.app.screenshots, id: \.self) { shotURL in
                                        AsyncImage(url: shotURL) { phase in
                                            switch phase {
                                            case .success(let img):
                                                img.resizable()
                                                    .aspectRatio(contentMode: .fill)
                                                    .frame(width: 190, height: 390)
                                                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                                            default:
                                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                                    .fill(Color.secondary.opacity(0.12))
                                                    .frame(width: 190, height: 390)
                                            }
                                        }
                                    }
                                }
                                .padding(.horizontal, 20)
                            }
                        }
                    }

                    // Description
                    if let desc = entry.app.description, !desc.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Divider()
                            Text("Description")
                                .font(.system(size: 18, weight: .bold, design: .rounded))
                            Text(desc)
                                .font(.system(size: 14.5))
                                .foregroundColor(.secondary)
                        }
                        .padding(.horizontal, 20)
                    }

                    // Version History
                    if entry.app.versions.count > 1 {
                        VStack(alignment: .leading, spacing: 10) {
                            Divider()
                            Text("Historique des versions")
                                .font(.system(size: 18, weight: .bold, design: .rounded))

                            ForEach(entry.app.versions) { ver in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Version \(ver.version)")
                                            .font(.system(size: 15, weight: .semibold))
                                        if let sz = ver.size, sz > 0 {
                                            Text(ByteCountFormatter.string(fromByteCount: sz, countStyle: .file))
                                                .font(.system(size: 12))
                                                .foregroundColor(.secondary)
                                        }
                                    }
                                    Spacer()
                                    Button("Installer") {
                                        onInstallURL(ver.downloadURL)
                                    }
                                    .font(.system(size: 13, weight: .bold, design: .rounded))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(Color.orange.opacity(0.14), in: Capsule())
                                    .foregroundColor(Color(red: 0.96, green: 0.50, blue: 0.02))
                                }
                                .padding(.vertical, 4)
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                }
                .padding(.bottom, 32)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Fermer") { dismiss() }
                        .font(.system(size: 16, weight: .semibold))
                }
            }
        }
    }
}

struct SourceAsyncSquircleIcon: View {
    let url: URL?
    let size: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
        AsyncImage(url: url) { phase in
            switch phase {
            case .success(let img):
                img.resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .scaleEffect(1.12)
            default:
                ZStack {
                    LinearGradient(
                        colors: [Color.orange.opacity(0.28), Color.orange.opacity(0.12)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: "app.fill")
                        .font(.system(size: size * 0.42))
                        .foregroundColor(.orange)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .shadow(color: Color.black.opacity(0.12), radius: 5, x: 0, y: 3)
    }
}
