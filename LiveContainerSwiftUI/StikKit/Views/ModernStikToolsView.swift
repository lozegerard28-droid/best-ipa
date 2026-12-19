//
//  ModernStikToolsView.swift
//  Note's (StikKit)
//
//  ONGLET OUTILS — débogage complet intégré à Note's : VPN de boucle locale,
//  appairage sur l'appareil, JIT, console, processus, infos appareil,
//  simulation GPS (carte + hors ligne), scripts, profils & expirations.
//

import Combine
import SwiftUI
import UIKit

struct ModernStikToolsView: View {
    @StateObject private var logManager = LogManager.shared
    @StateObject private var vpn = LocalDevVPNManager.shared
    @State private var txmStatus: String = "…"
    @State private var getTaskAllow: Bool?
    @State private var jitPID: String = ""
    @State private var jitRunning = false
    @State private var jitMessage: String = ""
    @State private var showPairingImporter = false
    @State private var pairingImportMessage: String?
    @State private var pairingImportSuccess = false

    var body: some View {
        NavigationView {
            List {
                vpnSection
                appairageSection
                jitSection
                gpsSection
                outilsSection
            }
            .navigationTitle("Outils")
        }
        .navigationViewStyle(.stack)
        .onAppear(perform: refreshStatus)
        .fileImporter(
            isPresented: $showPairingImporter,
            allowedContentTypes: PairingFileStore.supportedContentTypes,
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                applyPickerResult(PairingImportAction.importFromPicker(url))
            case .failure(let error):
                pairingImportSuccess = false
                pairingImportMessage = "Import impossible : \(error.localizedDescription)"
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pairingFileImported)) { note in
            let summary = note.object as? PairingFileSummary
            pairingImportSuccess = true
            pairingImportMessage = summary.map { "Fichier d'appairage installé ✓ — \($0.kindLabel)" }
                ?? "Fichier d'appairage installé ✓"
        }
        .onReceive(NotificationCenter.default.publisher(for: .pairingFileImportFailed)) { note in
            pairingImportSuccess = false
            pairingImportMessage = (note.object as? String) ?? "Import du pairing impossible."
        }
    }

    // MARK: - Sections

    private var vpnSection: some View {
        Section(header: Text("Boucle locale"), footer: Text("LocalDevVPN (app gratuite) relie l'app à ton propre appareil pour l'appairage, le JIT et le GPS. Aucune donnée ne quitte l'iPhone.")) {
            NavigationLink(destination: VPNNoteView()) {
                HStack {
                    Label("Boucle locale (LocalDevVPN)", systemImage: "checkmark.shield.fill")
                        .foregroundColor(vpn.appInstalled ? .green : .orange)
                    Spacer()
                    Text(vpn.appInstalled ? "Installée" : "Absente")
                        .font(.caption)
                        .foregroundColor(vpn.appInstalled ? .green : .orange)
                }
            }
        }
    }

    private var appairageSection: some View {
        Section(header: Text("Appareil"), footer: Text("L'appairage sur l'appareil génère le fichier d'appairage sans ordinateur — le VPN Note's doit être actif.")) {
            NavigationLink(destination: OnDevicePairingView(service: OnDevicePairingService.shared)) {
                Label("Appairage sur l'appareil", systemImage: "personalhotspot")
            }
            Button {
                showPairingImporter = true
            } label: {
                Label("Importer un fichier d'appairage (PC)", systemImage: "square.and.arrow.down")
            }
            Button {
                importFromSideStore()
            } label: {
                Label("Importer depuis SideStore", systemImage: "arrow.down.doc.fill")
            }
            if let pairingImportMessage {
                Text(pairingImportMessage)
                    .font(.caption)
                    .foregroundColor(pairingImportSuccess ? .green : .red)
            }
            NavigationLink(destination: DeviceInfoView()) {
                Label("Infos appareil", systemImage: "iphone.gen3")
            }
            HStack {
                Text("TXM / SPTM")
                Spacer()
                Text(txmStatus)
                    .foregroundColor(.secondary)
            }
            HStack {
                Text("get-task-allow")
                Spacer()
                if let ok = getTaskAllow {
                    Label(ok ? "Oui" : "Non",
                          systemImage: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundColor(ok ? .green : .orange)
                } else {
                    Text("…").foregroundColor(.secondary)
                }
            }
        }
    }

    private var jitSection: some View {
        Section(header: Text("JIT"), footer: Text("Active le JIT pour un processus en cours (les apps lancées par Note's apparaissent dans Processus). Le script JIT (universel ou legacy) est appliqué automatiquement selon le matériel — c'est lui qui confirme le détachement du débogueur.")) {
            Button {
                enableJIT(pid: getpid())
            } label: {
                HStack {
                    Label("Activer le JIT pour Note's", systemImage: "bolt.fill")
                    if jitRunning {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(jitRunning)

            HStack {
                TextField("PID d'un processus (ex. 1042)", text: $jitPID)
                    .keyboardType(.numberPad)
                Button("Activer") {
                    if let pid = Int(jitPID.trimmingCharacters(in: .whitespaces)), pid > 0 {
                        enableJIT(pid: pid_t(pid))
                    } else {
                        jitMessage = "PID invalide."
                    }
                }
                .disabled(jitRunning || jitPID.isEmpty)
            }

            if !jitMessage.isEmpty {
                Text(jitMessage)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            NavigationLink(destination: ConsoleLogsView()) {
                Label("Console", systemImage: "terminal")
                    .badge(logManager.errorCount > 0 ? String(logManager.errorCount) : "")
            }
        }
    }

    private var gpsSection: some View {
        Section(header: Text("Position"), footer: Text("Carte : touche un point puis « Simuler la position ». Itinéraires conduite / marche / course / vélo. Zones téléchargeables pour le mode avion. Nécessite un fichier d'appairage + la boucle locale (LocalDevVPN) actives.")) {
            NavigationLink(destination: LocationSimulationView()) {
                Label("Simulation GPS (carte)", systemImage: "location.circle.fill")
            }
            NavigationLink(destination: OfflineMapsManagerView()) {
                Label("Cartes hors ligne", systemImage: "map.fill")
            }
        }
    }

    private var outilsSection: some View {
        Section(header: Text("Fonctions développeur")) {
            NavigationLink(destination: ProcessInspectorView()) {
                Label("Processus", systemImage: "list.bullet.rectangle")
            }
            NavigationLink(destination: ScriptListView()) {
                Label("Scripts", systemImage: "scroll")
            }
            NavigationLink(destination: ProfileView()) {
                Label("Profils & expirations", systemImage: "clock.badge.exclamationmark")
            }
        }
    }

    // MARK: - Actions

    private func applyPickerResult(_ result: Result<PairingFileSummary, Error>) {
        switch result {
        case .success(let summary):
            pairingImportSuccess = true
            pairingImportMessage = "Fichier d'appairage installé ✓ — \(summary.kindLabel)"
        case .failure(let error):
            pairingImportSuccess = false
            pairingImportMessage = "Import impossible : \(error.localizedDescription)"
        }
    }

    private func importFromSideStore() {
        PairingImportAction.importFromSideStore { result in
            switch result {
            case .success(.imported(let summary)):
                pairingImportSuccess = true
                pairingImportMessage = "Fichier d'appairage installé ✓ (SideStore) — \(summary.kindLabel)"
            case .success(.waitingForSideStore):
                pairingImportSuccess = true
                pairingImportMessage = "SideStore va renvoyer son fichier d'appairage à Note's…"
            case .failure(let error):
                pairingImportSuccess = false
                pairingImportMessage = "Import SideStore impossible : \(error.localizedDescription)"
            }
        }
    }

    private func refreshStatus() {
        txmStatus = ProcessInfo.processInfo.hasTXM ? "Présent" : "Absent"
        getTaskAllow = StikEntitlementChecker.hasGetTaskAllow()
        vpn.refresh()
    }

    private func enableJIT(pid: pid_t) {
        jitRunning = true
        jitMessage = "Activation…"
        let targetPID = pid
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = JITExecution.run(
                bundleID: Bundle.main.bundleIdentifier,
                pid: Int(targetPID),
                scriptData: nil,
                scriptName: nil,
                usesBackgroundRuntime: true,
                onScriptReady: { model in
                    // Lancement du script JS (matériel TXM) : console intégrée.
                    LogManager.shared.addInfoLog("Script JIT prêt (pid \(model.pid)).")
                }
            )
            DispatchQueue.main.async {
                jitRunning = false
                if let error = outcome.error {
                    // Les 5 dernières lignes de la console JIT (réponses attach/detach
                    // réelles) sont jointes pour diagnostiquer un échec sur l'appareil.
                    let recent = LogManager.shared.logs.suffix(5).map { $0.message }
                    let tail = recent.isEmpty ? "" : "\n\n" + recent.joined(separator: "\n")
                    jitMessage = "Échec : \(error.localizedDescription)" + tail
                    LogManager.shared.addErrorLog("JIT : \(error.localizedDescription)")
                } else {
                    jitMessage = "JIT activé pour le pid \(targetPID)."
                    LogManager.shared.addInfoLog("JIT activé (pid \(targetPID)).")
                }
            }
        }
    }
}

// MARK: - Vérification d'entitlement (SecTask — guide StikJIT)

enum StikEntitlementChecker {
    static func hasGetTaskAllow() -> Bool {
        // Profil embarqué (embedded.mobileprovision) : lecture rapide du plist.
        guard let path = Bundle.main.path(forResource: "embedded", ofType: "mobileprovision"),
              let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
            return false
        }
        guard let plist = extractProvisioningPlist(from: data),
              let dict = try? PropertyListSerialization.propertyList(from: plist, options: [], format: nil) as? [String: Any],
              let entitlements = dict["Entitlements"] as? [String: Any] else {
            return false
        }
        return (entitlements["get-task-allow"] as? Bool) ?? false
    }

    /// Extrait le plist CMS d'un profil de provisioning (bornes « <?xml » / « </plist> »).
    private static func extractProvisioningPlist(from data: Data) -> Data? {
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8)),
              end.upperBound > start.lowerBound else { return nil }
        return data.subdata(in: start.lowerBound..<end.upperBound)
    }
}
