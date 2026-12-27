import Foundation
import SwiftUI

struct LCStorageManagementView: View {
    @EnvironmentObject private var sharedModel: SharedModel
    @StateObject private var model = LCStorageManagementModel()
    @State private var refreshed: Bool = false
    @State private var purgeMessage: String = ""
    @State private var showPurgeResult = false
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
            ) { deleteAllBackups in
                let selection = selectedOtherIDs
                Task { await purgeOther(selectedIDs: selection, deleteAllBackups: deleteAllBackups) }
            }
            LCInstalledAppsSection(breakdown: model.breakdown)
        }
        .navigationTitle("lc.settings.storageManagement".loc)
        .navigationBarTitleDisplayMode(.inline)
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

    private func purgeOther(selectedIDs: Set<String>, deleteAllBackups: Bool) async {
        let result = await model.purgeOther(
            apps: sharedModel.apps,
            hiddenApps: sharedModel.hiddenApps,
            selectedIDs: selectedIDs,
            deleteAllBackups: deleteAllBackups
        )
        let freed = ByteCountFormatter.string(fromByteCount: result.freed, countStyle: .file)
        if result.errors.isEmpty {
            purgeMessage = "\(freed) libérés. Les apps, leurs données, tes notes locales et tes réglages n'ont pas été touchés."
        } else {
            purgeMessage = "\(freed) libérés, avec \(result.errors.count) erreur(s) : \(result.errors.prefix(2).joined(separator: " ; "))"
        }
        // Les dossiers privés supprimés ne doivent plus figurer dans la liste
        // des dossiers de données (sinon « Nettoyer les dossiers inutilisés »
        // échoue sur un dossier déjà absent).
        let remaining = Set((try? FileManager.default.contentsOfDirectory(atPath: LCPath.dataPath.path)) ?? [])
        sharedModel.appDataFolderNames.removeAll { !remaining.contains($0) }
        synchronizeOtherSelection()
        showPurgeResult = true
    }
}
