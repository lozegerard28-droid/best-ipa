import Foundation
import Combine

struct LCAppStorageItem: Identifiable {
    let id: UUID

    let appModel: LCAppModel
    let bundleSize: Int64?
    let containersSize: Int64

    let totalSize: Int64

    let containerDetails: [LCAppStorageContainerItem]
}

struct LCAppStorageContainerItem: Identifiable {
    let id: UUID
    let name: String
    let size: Int64
    let isExternalContainer: Bool
}

/// Détail d'une catégorie rangée dans « Autres » (sauvegardes, caches, dossiers
/// orphelins, données locales de Note's, fichiers divers).
struct LCStorageOtherItem: Identifiable {
    let id: String
    let title: String
    let detail: String
    let size: Int64
    let isPurgeable: Bool
}

/// Identifiants des postes purgeables de « Autres » : la liste à cases à cocher
/// et le plan de purge s'appuient dessus.
enum LCStorageOtherItemID {
    static let backups = "backups"
    static let caches = "caches"
    static let web = "web"
    static let orphans = "orphans"
}

struct LCStoragePurgeResult: Sendable {
    let freed: Int64
    let errors: [String]
    /// Taille réellement libérée par poste coché (clé = LCStorageOtherItemID),
    /// pour afficher le détail de ce que la sélection a purgé.
    let freedByItem: [String: Int64]
}

struct LCStorageBreakdown {
    let totalSize: Int64
    let appBundleSize: Int64
    let containersSize: Int64
    let temporaryFilesSize: Int64
    let appGroupSize: Int64
    let tweaksSize: Int64
    let otherSize: Int64

    let otherItems: [LCStorageOtherItem]
    let appItems: [LCAppStorageItem]
}

@MainActor
final class LCStorageManagementModel: ObservableObject {
    @Published var breakdown: LCStorageBreakdown?
    @Published var isCalculating = false
    @Published var isPurging = false
    @Published var errorInfo: String?

    func refresh(apps: [LCAppModel], hiddenApps: [LCAppModel]) async {
        guard !isCalculating else {
            return
        }

        isCalculating = true
        defer { isCalculating = false }
        errorInfo = nil
        breakdown = nil

        do {
            breakdown = try await Self.calculateBreakdown(apps: apps, hiddenApps: hiddenApps)
        } catch {
            errorInfo = error.localizedDescription
        }
    }

    /// Purge uniquement les postes cochés dans « Autres » (`selectedIDs`) :
    /// cache de l'app, cache web, dossiers de données d'apps désinstallées,
    /// restes d'opérations interrompues et sauvegardes .zip (pour les
    /// sauvegardes, la plus récente est conservée, sauf si `deleteAllBackups`
    /// est vrai). Les apps, leurs conteneurs, les données locales de Note's et
    /// les réglages ne sont jamais touchés.
    func purgeOther(apps: [LCAppModel], hiddenApps: [LCAppModel], selectedIDs: Set<String>, deleteAllBackups: Bool) async -> LCStoragePurgeResult {
        guard !selectedIDs.isEmpty else {
            return LCStoragePurgeResult(freed: 0, errors: ["Aucun élément sélectionné."], freedByItem: [:])
        }
        guard !isPurging, !isCalculating else {
            return LCStoragePurgeResult(freed: 0, errors: ["Un calcul ou un nettoyage est déjà en cours."], freedByItem: [:])
        }
        guard !LCDataTransferEngine.shared.busy else {
            return LCStoragePurgeResult(freed: 0, errors: ["Une sauvegarde ou un import est en cours. Réessaie quand il sera terminé."], freedByItem: [:])
        }

        isPurging = true
        defer { isPurging = false }

        let plan = Self.makePurgePlan(apps: apps + hiddenApps, selectedIDs: selectedIDs, deleteAllBackups: deleteAllBackups)
        for name in plan.orphanFolderNames {
            LCUtils.removeAppKeychain(dataUUID: name)
        }
        let result = await Task.detached(priority: .userInitiated) {
            Self.executePurgePlan(plan)
        }.value
        await refresh(apps: apps, hiddenApps: hiddenApps)
        return result
    }

    private enum StorageCategory {
        case appBundle
        case containers
        case temporaryFiles
        case appGroup
        case tweaks
        case backups
        case caches
        case webCaches
        case appSupport
        case orphanContainers
    }

    /// Cible de purge rattachée au poste coché de la liste « Autres » qui l'a
    /// demandée : la purge ne s'applique qu'aux postes effectivement cochés.
    private struct PurgeTarget: Sendable {
        let itemID: String
        let url: URL
    }

    private struct PurgePlan: Sendable {
        var emptyFolderContents: [PurgeTarget]
        var removeItems: [PurgeTarget]
        var orphanFolders: [PurgeTarget]
        var orphanFolderNames: [String]
    }

    nonisolated private static func calculateBreakdown(apps: [LCAppModel], hiddenApps: [LCAppModel]) async throws -> LCStorageBreakdown {
        var allApps: [LCAppModel]
        if DataManager.shared.model.isHiddenAppUnlocked {
            allApps = apps + hiddenApps
        } else {
            allApps = apps
        }
        
        if UserDefaults.sideStoreExist() {
            allApps.append(LCAppModel(appInfo: BuiltInSideStoreAppInfo.shared))
        }

        // Show per-app bundle usage only when every installed app has a reliable bundle path.
        let appItems = try await calculateAppItems(
            from: allApps
        )

        var sizesByCategory: [StorageCategory: Int64] = [:]
        
        let knownRoots = uniquePaths([LCPath.docPath, LCPath.lcGroupDocPath])
        let bundleRoots = uniquePaths([LCPath.bundlePath, LCPath.lcGroupBundlePath])
        let containerRoots = uniquePaths([LCPath.dataPath, LCPath.lcGroupDataPath])
        let appGroupRoots = uniquePaths([LCPath.appGroupPath, LCPath.lcGroupAppGroupPath])
        let tweakRoots = uniquePaths([LCPath.tweakPath, LCPath.lcGroupTweakPath])

        let fm = FileManager.default
        let libraryURL = fm.urls(for: .libraryDirectory, in: .userDomainMask).first
        let cachesURL = fm.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? libraryURL?.appendingPathComponent("Caches", isDirectory: true)
        let webRoots = uniquePaths(["WebKit", "HTTPStorages"].compactMap { name in
            libraryURL?.appendingPathComponent(name, isDirectory: true)
        })
        let appSupportURL = LCDataRoot.appSupportURL
        let backupRoots = uniquePaths([
            LCPath.docPath.appendingPathComponent(LCDataTransferEngine.backupFolderName, isDirectory: true),
            LCPath.lcGroupDocPath.appendingPathComponent(LCDataTransferEngine.backupFolderName, isDirectory: true)
        ])
        // Les apps masquées comptent aussi quand leur liste est verrouillée :
        // leurs dossiers ne doivent jamais passer pour des orphelins.
        let orphanFolders = orphanContainerFolders(apps: apps + hiddenApps)
        
        
        sizesByCategory[.appBundle] = 0
        sizesByCategory[.containers] = 0
        
        var sideStoreContainerSize: Int64 = 0
        for appItem in appItems {
            if !(appItem.appModel.appInfo is BuiltInSideStoreAppInfo) {
                sizesByCategory[.appBundle]! += appItem.bundleSize ?? 0
            } else {
                sideStoreContainerSize = appItem.containersSize
            }
            
            for containerDetail in appItem.containerDetails {
                if containerDetail.isExternalContainer {
                    continue
                }
                sizesByCategory[.containers]! += containerDetail.size
            }
        }

        try await withThrowingTaskGroup(of: (StorageCategory, Int64).self) { group in

            group.addTask(priority: .utility) {
                (.temporaryFiles, try await calculateSize(at: FileManager.default.temporaryDirectory))
            }

            group.addTask(priority: .utility) {
                (.appGroup, try await calculateCombinedSize(of: appGroupRoots))
            }

            group.addTask(priority: .utility) {
                // Surface tweaks as a top-level bucket so managed tweak storage does not disappear into Other.
                (.tweaks, try await calculateCombinedSize(of: tweakRoots))
            }

            group.addTask(priority: .utility) {
                (.backups, try await calculateCombinedSize(of: backupRoots))
            }

            group.addTask(priority: .utility) {
                guard let cachesURL else { return (.caches, 0) }
                return (.caches, try await calculateSize(at: cachesURL))
            }

            group.addTask(priority: .utility) {
                (.webCaches, try await calculateCombinedSize(of: webRoots))
            }

            group.addTask(priority: .utility) {
                (.appSupport, try await calculateSize(at: appSupportURL))
            }

            group.addTask(priority: .utility) {
                (.orphanContainers, try await calculateCombinedSize(of: orphanFolders))
            }

            for try await (category, size) in group {
                sizesByCategory[category] = size
            }
        }

        let appBundleSize = sizesByCategory[.appBundle] ?? 0
        let containersSize = sizesByCategory[.containers] ?? 0
        let temporaryFilesSize = sizesByCategory[.temporaryFiles] ?? 0
        let appGroupSize = sizesByCategory[.appGroup] ?? 0
        let tweaksSize = sizesByCategory[.tweaks] ?? 0
        let knownRootsSize = try await calculateCombinedSize(of: knownRoots)
        var librarySize: Int64 = 0
        if let libraryPath = libraryURL {
            librarySize = try await calculateSize(at: libraryPath)
        }
        // Other is the residual after explicit categories are removed from the known storage roots, plus loose root-level files.
        let residualOtherSize = knownRootsSize - appBundleSize - containersSize - appGroupSize - tweaksSize
        let otherSize = residualOtherSize + librarySize

        // Ce que contient « Autres », pour que l'utilisateur sache quoi purger.
        let backupsSize = sizesByCategory[.backups] ?? 0
        let cachesSize = sizesByCategory[.caches] ?? 0
        let webCachesSize = sizesByCategory[.webCaches] ?? 0
        let appSupportSize = sizesByCategory[.appSupport] ?? 0
        let orphansSize = sizesByCategory[.orphanContainers] ?? 0

        var otherItems: [LCStorageOtherItem] = []
        if backupsSize > 0 {
            otherItems.append(LCStorageOtherItem(
                id: LCStorageOtherItemID.backups,
                title: "Sauvegardes Note's",
                detail: "Archives .zip de « Sauvegarder » et leur copie partagée (dossiers « Sauvegardes »). La purge garde la plus récente, sauf si tu choisis de tout supprimer.",
                size: backupsSize,
                isPurgeable: true
            ))
        }
        if cachesSize > 0 {
            otherItems.append(LCStorageOtherItem(
                id: LCStorageOtherItemID.caches,
                title: "Cache de l'app",
                detail: "Fichiers temporaires de Note's (images, réponses réseau, pages déjà vues).",
                size: cachesSize,
                isPurgeable: true
            ))
        }
        if webCachesSize > 0 {
            otherItems.append(LCStorageOtherItem(
                id: LCStorageOtherItemID.web,
                title: "Cache web",
                detail: "Données des sites ouverts dans Note's (WebKit, HTTP). La purge peut te déconnecter de ces sites.",
                size: webCachesSize,
                isPurgeable: true
            ))
        }
        if orphansSize > 0 {
            otherItems.append(LCStorageOtherItem(
                id: LCStorageOtherItemID.orphans,
                title: "Données d'apps désinstallées",
                detail: "\(orphanFolders.count) dossier(s) de données rattaché(s) à aucune app installée.",
                size: orphansSize,
                isPurgeable: true
            ))
        }
        if appSupportSize > 0 {
            otherItems.append(LCStorageOtherItem(
                id: "appSupport",
                title: "Données de Note's",
                detail: "Notes locales, réglages, fonds d'écran, coffre-fort. Toujours conservées.",
                size: appSupportSize,
                isPurgeable: false
            ))
        }
        let classifiedSize = backupsSize + cachesSize + webCachesSize + appSupportSize + orphansSize
        let miscSize = max(0, otherSize - classifiedSize)
        if miscSize > 0 {
            otherItems.append(LCStorageOtherItem(
                id: "misc",
                title: "Fichiers divers",
                detail: "Préférences et fichiers restants (racine de Documents, dossier partagé, Bibliothèque). Non purgés automatiquement.",
                size: miscSize,
                isPurgeable: false
            ))
        }

        return LCStorageBreakdown(
            totalSize: appBundleSize + containersSize + temporaryFilesSize + appGroupSize + tweaksSize + otherSize,
            appBundleSize: appBundleSize,
            containersSize: containersSize,
            temporaryFilesSize: temporaryFilesSize,
            appGroupSize: appGroupSize,
            tweaksSize: tweaksSize,
            otherSize: otherSize,
            otherItems: otherItems,
            appItems: appItems
        )
    }

    /// Dossiers de `Data/Application` (privés et partagés) qui ne sont le
    /// conteneur d'aucune app installée : restes d'apps désinstallées.
    nonisolated private static func orphanContainerFolders(apps: [LCAppModel]) -> [URL] {
        let fm = FileManager.default
        var usedPaths = Set<String>()
        for app in apps {
            for container in app.uiContainers {
                guard container.storageBookMark == nil, !container.folderName.isEmpty else { continue }
                usedPaths.insert(container.containerURL.standardizedFileURL.path)
            }
        }

        var orphans: [URL] = []
        for root in uniquePaths([LCPath.dataPath, LCPath.lcGroupDataPath]) {
            guard let children = try? fm.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }
            for child in children {
                let isDirectory = (try? child.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                guard isDirectory else { continue }
                if !usedPaths.contains(child.standardizedFileURL.path) {
                    orphans.append(child)
                }
            }
        }
        return orphans
    }

    nonisolated private static func makePurgePlan(apps: [LCAppModel], selectedIDs: Set<String>, deleteAllBackups: Bool) -> PurgePlan {
        let fm = FileManager.default
        let libraryURL = fm.urls(for: .libraryDirectory, in: .userDomainMask).first
        let cachesURL = fm.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? libraryURL?.appendingPathComponent("Caches", isDirectory: true)

        var emptyFolders: [PurgeTarget] = []
        if selectedIDs.contains(LCStorageOtherItemID.caches), let cachesURL {
            emptyFolders.append(PurgeTarget(itemID: LCStorageOtherItemID.caches, url: cachesURL))
        }
        if selectedIDs.contains(LCStorageOtherItemID.web), let libraryURL {
            emptyFolders.append(PurgeTarget(itemID: LCStorageOtherItemID.web, url: libraryURL.appendingPathComponent("WebKit", isDirectory: true)))
            emptyFolders.append(PurgeTarget(itemID: LCStorageOtherItemID.web, url: libraryURL.appendingPathComponent("HTTPStorages", isDirectory: true)))
        }

        var removeItems: [PurgeTarget] = []
        if selectedIDs.contains(LCStorageOtherItemID.backups) {
            let backupRoots = uniquePaths([
                LCPath.docPath.appendingPathComponent(LCDataTransferEngine.backupFolderName, isDirectory: true),
                LCPath.lcGroupDocPath.appendingPathComponent(LCDataTransferEngine.backupFolderName, isDirectory: true)
            ])
            // Restes d'une sauvegarde ou d'un import interrompu (jamais quand une
            // opération tourne : purgeOther vérifie déjà busy == false).
            let privateBackupDir = LCPath.docPath.appendingPathComponent(LCDataTransferEngine.backupFolderName, isDirectory: true)
            for name in [".import-staging.zip", ".import-extract", ".export-progress.plist", ".import-progress.plist", ".operation-state.plist"] {
                removeItems.append(PurgeTarget(itemID: LCStorageOtherItemID.backups, url: privateBackupDir.appendingPathComponent(name)))
            }

            var zips: [(url: URL, name: String, date: Date)] = []
            for root in backupRoots {
                guard let children = try? fm.contentsOfDirectory(
                    at: root,
                    includingPropertiesForKeys: [.contentModificationDateKey],
                    options: []
                ) else { continue }
                for child in children where child.pathExtension.lowercased() == "zip" {
                    let date = (try? child.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                    zips.append((child, child.lastPathComponent, date))
                }
            }
            if deleteAllBackups {
                removeItems.append(contentsOf: zips.map { PurgeTarget(itemID: LCStorageOtherItemID.backups, url: $0.url) })
            } else if let newest = zips.max(by: { $0.date < $1.date }) {
                // Même nom dans le dossier privé et dans la copie partagée : on
                // garde les deux exemplaires de la sauvegarde la plus récente.
                removeItems.append(contentsOf: zips.filter { $0.name != newest.name }.map { PurgeTarget(itemID: LCStorageOtherItemID.backups, url: $0.url) })
            }
        }

        let orphans = selectedIDs.contains(LCStorageOtherItemID.orphans) ? orphanContainerFolders(apps: apps) : []
        return PurgePlan(
            emptyFolderContents: emptyFolders,
            removeItems: removeItems,
            orphanFolders: orphans.map { PurgeTarget(itemID: LCStorageOtherItemID.orphans, url: $0) },
            orphanFolderNames: orphans.map { $0.lastPathComponent }
        )
    }

    nonisolated private static func executePurgePlan(_ plan: PurgePlan) -> LCStoragePurgeResult {
        let fm = FileManager.default
        var freed: Int64 = 0
        var freedByItem: [String: Int64] = [:]
        var errors: [String] = []

        for target in plan.emptyFolderContents {
            let folder = target.url
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue,
                  let children = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: []) else {
                continue
            }
            for child in children {
                let size = allocatedSize(at: child, isDirectory: true)
                do {
                    try fm.removeItem(at: child)
                    freed += size
                    freedByItem[target.itemID, default: 0] += size
                } catch {
                    errors.append("\(child.lastPathComponent) : \(error.localizedDescription)")
                }
            }
        }

        for target in plan.removeItems + plan.orphanFolders {
            let item = target.url
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: item.path, isDirectory: &isDirectory) else { continue }
            let size = allocatedSize(at: item, isDirectory: isDirectory.boolValue)
            do {
                try fm.removeItem(at: item)
                freed += size
                freedByItem[target.itemID, default: 0] += size
            } catch {
                errors.append("\(item.lastPathComponent) : \(error.localizedDescription)")
            }
        }

        return LCStoragePurgeResult(freed: freed, errors: errors, freedByItem: freedByItem)
    }

    nonisolated private static func allocatedSize(at url: URL, isDirectory: Bool) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey]
        if !isDir.boolValue {
            let values = try? url.resourceValues(forKeys: keys)
            return Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? values?.fileSize ?? 0)
        }
        guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: [], errorHandler: nil) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: keys), values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize ?? 0)
        }
        return total
    }

    nonisolated private static func calculateAppItem(
        from input: LCAppModel,
    ) async throws -> LCAppStorageItem {
        var containerDetails: [LCAppStorageContainerItem] = []
        containerDetails.reserveCapacity(input.uiContainers.count)

        var containersSize: Int64 = 0
        for container in input.uiContainers {
            if container.bookmarkResolved {
                let _ = container.containerURL.startAccessingSecurityScopedResource()
            }
            
            let size = try await calculateSize(at: container.containerURL)
            
            if container.bookmarkResolved {
                container.containerURL.stopAccessingSecurityScopedResource()
            }
            
            if container.storageBookMark == nil {
                containersSize += size
            }
            containerDetails.append(
                LCAppStorageContainerItem(
                    id: UUID(),
                    name: container.name,
                    size: size,
                    isExternalContainer: container.storageBookMark != nil
                )
            )
        }


        let bundleSize: Int64?
        if let bundlePath = input.appInfo.bundlePath() {
            bundleSize = try await calculateSize(at: URL(fileURLWithPath: bundlePath))
        } else {
            bundleSize = nil
        }
        
        let totalSize: Int64
        if input.appInfo is BuiltInSideStoreAppInfo {
            totalSize = containersSize
        } else {
            totalSize = (bundleSize ?? 0) + containersSize
        }

        return LCAppStorageItem(
            id: UUID(),
            appModel: input,
            bundleSize: bundleSize,
            containersSize: containersSize,
            totalSize: totalSize,
            containerDetails: containerDetails
        )
    }

    nonisolated private static func calculateAppItems(
        from inputs: [LCAppModel]
    ) async throws -> [LCAppStorageItem] {
        var appItems: [LCAppStorageItem] = []
        appItems.reserveCapacity(inputs.count)

        try await withThrowingTaskGroup(of: LCAppStorageItem.self) { group in
            for input in inputs {
                group.addTask(priority: .utility) {
                    try await calculateAppItem(
                        from: input
                    )
                }
            }

            for try await item in group {
                appItems.append(item)
            }
        }

        return appItems.sorted {
            if $0.totalSize == $1.totalSize {
                return ($0.appModel.displayName).localizedCaseInsensitiveCompare($1.appModel.displayName) == .orderedAscending
            }
            return $0.totalSize > $1.totalSize
        }
    }

    nonisolated private static func calculateCombinedSize(of urls: [URL]) async throws -> Int64 {
        try await withThrowingTaskGroup(of: Int64.self) { group in
            for url in uniquePaths(urls) {
                group.addTask(priority: .utility) {
                    try await calculateSize(at: url)
                }
            }

            var totalSize: Int64 = 0
            for try await size in group {
                totalSize += size
            }
            return totalSize
        }
    }

    nonisolated private static func uniquePaths(_ urls: [URL]) -> [URL] {
        var seenPaths = Set<String>()
        var uniqueURLs: [URL] = []

        for url in urls {
            let standardizedPath = url.standardizedFileURL.path
            guard seenPaths.insert(standardizedPath).inserted else {
                continue
            }
            uniqueURLs.append(url)
        }

        return uniqueURLs
    }

    nonisolated private static func calculateSize(at url: URL) async throws -> Int64 {
        let fileManager = FileManager.default
        let resourceKeys: Set<URLResourceKey> = [
            .isRegularFileKey,
            .totalFileAllocatedSizeKey,
            .fileAllocatedSizeKey,
            .fileSizeKey
        ]
        guard let enumerator = fileManager.enumerator(
            at: url,
            includingPropertiesForKeys: Array(resourceKeys),
            options: [],
            errorHandler: nil
        ) else {
            return 0
        }

        var totalSize: Int64 = 0
        for case let fileURL as URL in enumerator {
            try Task.checkCancellation()

            let resourceValues = try fileURL.resourceValues(forKeys: resourceKeys)
            guard resourceValues.isRegularFile == true else {
                continue
            }

            let fileSize = resourceValues.totalFileAllocatedSize
                ?? resourceValues.fileAllocatedSize
                ?? resourceValues.fileSize
                ?? 0
            totalSize += Int64(fileSize)
        }

        return totalSize
    }
}
