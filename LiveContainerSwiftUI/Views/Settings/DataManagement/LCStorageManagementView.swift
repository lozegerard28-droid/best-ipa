import Foundation
import SwiftUI

struct LCStorageManagementView: View {
    @EnvironmentObject private var sharedModel: SharedModel
    @StateObject private var model = LCStorageManagementModel()
    @State private var refreshed: Bool = false
    @State private var purgeMessage: String = ""
    @State private var showPurgeResult = false
    @State private var showPurgeOptions = false
    @State private var selectedOtherIDs: Set<String> = []
    @State private var otherSelectionInitialized = false

    var body: some View {
        Form {
            LCStorageSummarySection(
                breakdown: model.breakdown,
                isCalculating: model.isCalculating,
                errorInfo: model.errorInfo
            )
            LCStorageOtherSection(
                breakdown: model.breakdown,
                isPurging: model.isPurging,
                selectedIDs: $selectedOtherIDs
            ) {
                showPurgeOptions = true
            }
            LCInstalledAppsSection(breakdown: model.breakdown)
        }
        .notesGlassSettingsPage()
        .navigationTitle("lc.settings.storageManagement".loc)
        .navigationBarTitleDisplayMode(.inline)
        // Confirmation attachée à l'écran (et non à une section conditionnelle) :
        // elle lit la sélection cochée au moment où l'utilisateur confirme.
        .confirmationDialog("Purger les données « Autres » ?", isPresented: $showPurgeOptions, titleVisibility: .visible) {
            purgeDialogActions
        } message: {
            Text(purgeDialogMessage)
        }
        .alert("Nettoyage terminé", isPresented: $showPurgeResult) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(purgeMessage)
        }
        .task {
            if !refreshed {
                await refresh()
                refreshed = true
            }
        }
    }

    private var purgeableOtherItems: [LCStorageOtherItem] {
        (model.breakdown?.otherItems ?? []).filter { $0.isPurgeable }
    }

    private var selectedOtherItems: [LCStorageOtherItem] {
        purgeableOtherItems.filter { selectedOtherIDs.contains($0.id) }
    }

    private var backupsSelected: Bool {
        selectedOtherIDs.contains(LCStorageOtherItemID.backups)
    }

    private var purgeDialogMessage: String {
        let items = selectedOtherItems
        if items.isEmpty {
            return "Aucun élément sélectionné."
        }
        let size = ByteCountFormatter.string(fromByteCount: items.reduce(0) { $0 + $1.size }, countStyle: .file)
        let titles = items.map { $0.title }.joined(separator: ", ")
        if backupsSelected {
            return "Éléments cochés : \(titles). Environ \(size) à libérer. La première option garde la sauvegarde la plus récente ; la seconde supprime aussi toutes les sauvegardes."
        }
        return "Éléments cochés : \(titles). Environ \(size) à libérer. Les données de Note's et les fichiers divers ne sont pas touchés."
    }

    @ViewBuilder
    private var purgeDialogActions: some View {
        // La sélection est figée ici, au moment où la confirmation s'affiche :
        // la purge reçoit exactement les postes cochés visibles.
        let selection = selectedOtherIDs
        let items = selectedOtherItems
        if backupsSelected {
            Button("Purger en gardant la dernière sauvegarde", role: .destructive) {
                startPurge(selection: selection, items: items, deleteAllBackups: false)
            }
            Button("Tout purger, sauvegardes comprises", role: .destructive) {
                startPurge(selection: selection, items: items, deleteAllBackups: true)
            }
        } else {
            Button("Purger la sélection", role: .destructive) {
                startPurge(selection: selection, items: items, deleteAllBackups: false)
            }
        }
        Button("Annuler", role: .cancel) {}
    }

    private func startPurge(selection: Set<String>, items: [LCStorageOtherItem], deleteAllBackups: Bool) {
        Task { await purgeOther(selectedIDs: selection, items: items, deleteAllBackups: deleteAllBackups) }
    }

    private func refresh() async {
        await model.refresh(apps: sharedModel.apps, hiddenApps: sharedModel.hiddenApps)
        synchronizeOtherSelection()
    }

    /// Coche par défaut tous les postes purgeables au premier calcul, puis
    /// retire de la sélection les postes qui n'existent plus (purgés ou de
    /// taille nulle). Les postes non purgeables ne sont jamais sélectionnés.
    private func synchronizeOtherSelection() {
        guard let items = model.breakdown?.otherItems else { return }
        let purgeableIDs = Set(items.filter { $0.isPurgeable }.map { $0.id })
        if otherSelectionInitialized {
            selectedOtherIDs.formIntersection(purgeableIDs)
        } else {
            selectedOtherIDs = purgeableIDs
            otherSelectionInitialized = true
        }
    }

    private func purgeOther(selectedIDs: Set<String>, items: [LCStorageOtherItem], deleteAllBackups: Bool) async {
        let result = await model.purgeOther(
            apps: sharedModel.apps,
            hiddenApps: sharedModel.hiddenApps,
            selectedIDs: selectedIDs,
            deleteAllBackups: deleteAllBackups
        )
        let totalFreed = ByteCountFormatter.string(fromByteCount: result.freed, countStyle: .file)
        var lines: [String] = []
        for item in items {
            let itemFreed = result.freedByItem[item.id] ?? 0
            if itemFreed > 0 {
                let size = ByteCountFormatter.string(fromByteCount: itemFreed, countStyle: .file)
                lines.append("• \(item.title) : \(size) libérés")
            } else if item.id == LCStorageOtherItemID.backups && !deleteAllBackups {
                lines.append("• \(item.title) : rien de supprimé (la plus récente est conservée)")
            } else {
                lines.append("• \(item.title) : rien de supprimé")
            }
        }
        var message = lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n\n"
        message += "Total libéré : \(totalFreed)."
        if result.errors.isEmpty {
            message += "\nLes apps, leurs données, tes notes locales et tes réglages n'ont pas été touchés."
        } else {
            message += "\n\(result.errors.count) erreur(s) : \(result.errors.prefix(2).joined(separator: " ; "))"
        }
        purgeMessage = message
        // Les dossiers privés supprimés ne doivent plus figurer dans la liste
        // des dossiers de données (sinon « Nettoyer les dossiers inutilisés »
        // échoue sur un dossier déjà absent).
        let remaining = Set((try? FileManager.default.contentsOfDirectory(atPath: LCPath.dataPath.path)) ?? [])
        sharedModel.appDataFolderNames.removeAll { !remaining.contains($0) }
        synchronizeOtherSelection()
        showPurgeResult = true
    }
}
