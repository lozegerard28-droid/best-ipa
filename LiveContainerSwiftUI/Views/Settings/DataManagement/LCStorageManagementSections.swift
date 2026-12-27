import SwiftUI

private enum LCStorageSummaryCategory {
    case appBundle
    case containers
    case appGroup
    case tweaks
    case temporaryFiles
    case other
}

private struct LCStorageSummaryDisplayItem: Identifiable {
    let category: LCStorageSummaryCategory
    let size: Int64

    var id: LCStorageSummaryCategory { category }

    var title: String {
        switch category {
        case .appBundle:
            return "lc.storage.appBundle".loc
        case .containers:
            return "lc.storage.containers".loc
        case .appGroup:
            return "lc.storage.appGroupData".loc
        case .tweaks:
            return "lc.storage.tweaks".loc
        case .temporaryFiles:
            return "lc.storage.temporaryFiles".loc
        case .other:
            return "lc.storage.other".loc
        }
    }

    var color: Color {
        switch category {
        case .appBundle:
            return .blue
        case .containers:
            return .green
        case .appGroup:
            return .purple
        case .tweaks:
            return .pink
        case .temporaryFiles:
            return .orange
        case .other:
            return .gray
        }
    }
}

private struct LCStorageSummaryBarView: View {
    let items: [LCStorageSummaryDisplayItem]

    private var totalSize: Int64 {
        items.reduce(0) { $0 + $1.size }
    }

    var body: some View {
        if totalSize > 0 {
            GeometryReader { geometry in
                HStack(spacing: 2) {
                    ForEach(items) { item in
                        Rectangle()
                            .fill(item.color)
                            .frame(width: segmentWidth(for: item, totalWidth: geometry.size.width))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
            .frame(height: 8)
            .accessibilityHidden(true)
        }
    }

    private func segmentWidth(for item: LCStorageSummaryDisplayItem, totalWidth: CGFloat) -> CGFloat {
        guard totalSize > 0 else { return 0 }

        let spacing: CGFloat = 2
        let totalSpacing = max(0, CGFloat(items.count - 1) * spacing)
        let availableWidth = max(0, totalWidth - totalSpacing)

        return max(0, availableWidth * CGFloat(item.size) / CGFloat(totalSize))
    }
}

struct LCStorageSummarySection: View {
    let breakdown: LCStorageBreakdown?
    let isCalculating: Bool
    let errorInfo: String?

    var body: some View {
        Section("lc.storage.totalStorage".loc) {
            VStack(alignment: .leading, spacing: 12) {
                if isCalculating {
                    HStack {
                        Spacer()
                        ProgressView("lc.storage.calculating".loc)
                            .controlSize(.regular)
                        Spacer()
                    }
                }

                if let breakdown {
                    Text(formatStorageSize(breakdown.totalSize))
                        .font(.title2)
                        .fontWeight(.semibold)
                }

                if let errorInfo {
                    Text(errorInfo)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }

                if let breakdown {
                    let displayItems = self.displayItems

                    if !displayItems.isEmpty {
                        LCStorageSummaryBarView(items: displayItems)
                            .padding(.top, 2)
                    }

                    // Keep the larger category set flattened into one settings-style summary so total-first scanning still works.
                    VStack(spacing: 0) {
                        // Hide zero-sized categories to keep the expanded summary readable even with the larger category set.
                        ForEach(displayItems) { item in
                            storageRow(title: item.title, size: item.size, color: item.color)
                        }
                    }
                    .padding(.top, 4)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var displayItems: [LCStorageSummaryDisplayItem] {
        guard let breakdown else {
            return []
        }

        var items: [LCStorageSummaryDisplayItem] = []

        if breakdown.appBundleSize > 0 {
            items.append(
                LCStorageSummaryDisplayItem(
                    category: .appBundle,
                    size: breakdown.appBundleSize
                )
            )
        }

        if breakdown.containersSize > 0 {
            items.append(
                LCStorageSummaryDisplayItem(
                    category: .containers,
                    size: breakdown.containersSize
                )
            )
        }

        if breakdown.temporaryFilesSize > 0 {
            items.append(
                LCStorageSummaryDisplayItem(
                    category: .temporaryFiles,
                    size: breakdown.temporaryFilesSize
                )
            )
        }

        if breakdown.appGroupSize > 0 {
            items.append(
                LCStorageSummaryDisplayItem(
                    category: .appGroup,
                    size: breakdown.appGroupSize
                )
            )
        }

        if breakdown.tweaksSize > 0 {
            items.append(
                LCStorageSummaryDisplayItem(
                    category: .tweaks,
                    size: breakdown.tweaksSize
                )
            )
        }

        // Treat Other as the residual bucket now that more explicit categories are broken out above.
        if breakdown.otherSize > 0 {
            items.append(
                LCStorageSummaryDisplayItem(
                    category: .other,
                    size: breakdown.otherSize
                )
            )
        }

        return items
    }

    @ViewBuilder
    private func storageRow(title: String, size: Int64, color: Color?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            HStack(spacing: 8) {
                Circle()
                    .fill(color ?? .clear)
                    .frame(width: 8, height: 8)
                    .opacity(color == nil ? 0 : 1)
                    .accessibilityHidden(true)

                Text(title)
            }

            Spacer(minLength: 12)

            Text(formatStorageSize(size))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 4)
    }
}

struct LCStorageOtherSection: View {
    let breakdown: LCStorageBreakdown?
    let isPurging: Bool
    @Binding var selectedIDs: Set<String>
    let onPurge: (Bool) -> Void

    @State private var showPurgeOptions = false

    private var items: [LCStorageOtherItem] {
        breakdown?.otherItems ?? []
    }

    private var purgeableItems: [LCStorageOtherItem] {
        items.filter { $0.isPurgeable }
    }

    private var selectedItems: [LCStorageOtherItem] {
        purgeableItems.filter { selectedIDs.contains($0.id) }
    }

    private var selectedSize: Int64 {
        selectedItems.reduce(0) { $0 + $1.size }
    }

    private var backupsSelected: Bool {
        selectedIDs.contains(LCStorageOtherItemID.backups)
    }

    private var purgeButtonTitle: String {
        selectedItems.isEmpty
            ? "Purger la sélection"
            : "Purger la sélection (\(formatStorageSize(selectedSize)))"
    }

    var body: some View {
        if breakdown != nil, !items.isEmpty {
            Section {
                ForEach(items) { item in
                    otherRow(item)
                }
                Button(role: .destructive) {
                    showPurgeOptions = true
                } label: {
                    HStack {
                        Label(purgeButtonTitle, systemImage: "trash")
                        Spacer()
                        if isPurging {
                            ProgressView()
                        }
                    }
                }
                .disabled(isPurging || selectedItems.isEmpty)
            } header: {
                Text("Détail des données « Autres »")
            } footer: {
                Text("Coche dans la liste les éléments à purger. « Autres » = tout ce qui n'est ni une app, ni un conteneur, ni un groupe d'apps, ni un tweak. La purge supprime uniquement les éléments cochés. Les données de Note's et les fichiers divers ne sont jamais purgés. Tes apps, leurs données, tes notes locales et tes réglages ne sont pas touchés.")
            }
            .confirmationDialog("Purger les données « Autres » ?", isPresented: $showPurgeOptions, titleVisibility: .visible) {
                if backupsSelected {
                    Button("Purger en gardant la dernière sauvegarde", role: .destructive) {
                        onPurge(false)
                    }
                    Button("Tout purger, sauvegardes comprises", role: .destructive) {
                        onPurge(true)
                    }
                } else {
                    Button("Purger la sélection", role: .destructive) {
                        onPurge(false)
                    }
                }
                Button("Annuler", role: .cancel) {}
            } message: {
                if backupsSelected {
                    Text("Environ \(formatStorageSize(selectedSize)) à libérer dans les éléments cochés. La première option garde la sauvegarde la plus récente ; la seconde supprime aussi toutes les sauvegardes.")
                } else {
                    Text("Environ \(formatStorageSize(selectedSize)) à libérer dans les éléments cochés. Les données de Note's et les fichiers divers ne sont pas touchés.")
                }
            }
        }
    }

    @ViewBuilder
    private func otherRow(_ item: LCStorageOtherItem) -> some View {
        if item.isPurgeable {
            let isSelected = selectedIDs.contains(item.id)
            Button {
                toggle(item.id)
            } label: {
                rowContent(item, isSelected: isSelected)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        } else {
            rowContent(item, isSelected: nil)
        }
    }

    private func rowContent(_ item: LCStorageOtherItem, isSelected: Bool?) -> some View {
        HStack(alignment: .center, spacing: 12) {
            if let isSelected {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.body)
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .foregroundStyle(.primary)
                Text(item.detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)

            Text(formatStorageSize(item.size))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .layoutPriority(1)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    private func toggle(_ id: String) {
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else {
            selectedIDs.insert(id)
        }
    }
}

struct LCInstalledAppsSection: View {
    @AppStorage("darkModeIcon", store: LCUtils.appGroupUserDefault) var darkModeIcon = false
    let breakdown: LCStorageBreakdown?

    var body: some View {
        Section("lc.storage.installedApps".loc) {
            content
        }
    }

    @ViewBuilder
    private var content: some View {
        if let breakdown {
            if breakdown.appItems.isEmpty {
                Text("lc.storage.noAppStorageData".loc)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(breakdown.appItems, id: \.id) { appItem in
                    appRow(appItem)
                }
            }
        }
    }

    private func appRow(_ appItem: LCAppStorageItem) -> some View {
        NavigationLink {
            LCAppStorageDetailView(appItem: appItem)
        } label: {
            HStack(spacing: 12) {
                IconImageView(icon: appItem.appModel.appInfo.iconIsDarkIcon(darkModeIcon))
                    .frame(width: 28, height: 28)

                VStack(alignment: .leading, spacing: 2) {
                    Text(appItem.appModel.displayName)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if let lastUsedAt = appItem.appModel.appInfo.lastLaunched {
                        Text("lc.appList.sort.lastLaunched".loc + ": \(formatStorageDate(lastUsedAt))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }

                Spacer()

                Text(formatStorageSize(appItem.totalSize))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct LCAppStorageSummaryHeaderView: View {
    let appItem: LCAppStorageItem

    @ScaledMetric(relativeTo: .title) private var iconSize: CGFloat = 58
    @AppStorage("darkModeIcon", store: LCUtils.appGroupUserDefault) var darkModeIcon = false
    
    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            IconImageView(icon: appItem.appModel.appInfo.iconIsDarkIcon(darkModeIcon))
                .frame(width: iconSize, height: iconSize)

            VStack(alignment: .leading) {
                Text(appItem.appModel.displayName)
                    .font(.headline)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                Text(appItem.appModel.version)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                if let bundleIdentifier = appItem.appModel.appInfo.bundleIdentifier() {
                    Text(bundleIdentifier)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .padding([.leading], 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
    }
}

private struct LCAppStorageDetailView: View {
    let appItem: LCAppStorageItem

    var body: some View {
        Form {
            Section {
                LCAppStorageSummaryHeaderView(appItem: appItem)

                if let bundleSize = appItem.bundleSize {
                    HStack(spacing: 12) {
                        Text("lc.storage.appBundle".loc)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        Spacer(minLength: 12)

                        Text(formatStorageSize(bundleSize))
                            .strikethrough(appItem.appModel.appInfo is BuiltInSideStoreAppInfo)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                HStack(spacing: 12) {
                    Text("lc.storage.containers".loc)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 12)

                    Text(formatStorageSize(appItem.containersSize))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

            }

            if !appItem.containerDetails.isEmpty {
                Section("lc.storage.containers".loc) {
                    ForEach(appItem.containerDetails, id: \.id) { container in
                        appContainerRow(container)
                    }
                }
            }
        }
        .navigationTitle(appItem.appModel.displayName)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private func appContainerRow(_ container: LCAppStorageContainerItem) -> some View {
    HStack(spacing: 12) {
        Text(container.name)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.tail)

        Spacer(minLength: 12)

        Text(formatStorageSize(container.size))
            .strikethrough(container.isExternalContainer)
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }
    .padding(.vertical, 2)
}

private func formatStorageDate(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.dateStyle = .short
    formatter.timeStyle = .none
    return formatter.string(from: date)
}

private func formatStorageSize(_ size: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
}
