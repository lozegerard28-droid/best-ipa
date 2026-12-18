import Combine
import Network
import SwiftUI
import UIKit

struct OnDevicePairingView: View {
    @ObservedObject var service: OnDevicePairingService
    @StateObject private var vpn = LocalDevVPNManager.shared
    @State private var appleTVPIN = ""
    @State private var pairingAppleTV = false
    @State private var showingAppPlacement = false
    @State private var showManualImporter = false
    @State private var loopbackStatus = -1 // -1 inconnu, 0 test, 1 OK, 2 échec
    @State private var manualImportMessage: String?
    @State private var manualImportSuccess = false

    var body: some View {
        Form {
            vpnPrerequisite
            diagnosticsSection
            content
        }
        .navigationTitle("Fichier d'appairage")
        .navigationBarTitleDisplayMode(.inline)
        .animation(.default, value: service.phase)
        .sheet(isPresented: $showingAppPlacement) {
            if let url = service.exportURL {
                PairingFilePlacementView(pairingFileURL: url, target: service.placementTarget)
            }
        }
        .fileImporter(
            isPresented: $showManualImporter,
            allowedContentTypes: PairingFileStore.supportedContentTypes,
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                applyPickerResult(PairingImportAction.importFromPicker(url))
            case .failure(let error):
                manualImportSuccess = false
                manualImportMessage = "Import impossible : \(error.localizedDescription)"
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pairingFileImported)) { note in
            let summary = note.object as? PairingFileSummary
            manualImportSuccess = true
            manualImportMessage = importSuccessMessage(source: "", summary: summary)
        }
        .onReceive(NotificationCenter.default.publisher(for: .pairingFileImportFailed)) { note in
            manualImportSuccess = false
            manualImportMessage = (note.object as? String) ?? "Import du pairing impossible."
        }
        .onDisappear {
            service.cancel()
        }
    }

    /// Prérequis : boucle locale (LocalDevVPN) active, sinon l'appairage échoue.
    @ViewBuilder
    private var vpnPrerequisite: some View {
        Section(header: Text("Prérequis — boucle locale"), footer: Text("L'appairage passe par la boucle locale de l'appareil : LocalDevVPN doit être active (Wi-Fi connecté). Le bouton démarre LocalDevVPN puis revient ici automatiquement.")) {
            HStack {
                Label("LocalDevVPN", systemImage: "checkmark.shield.fill")
                    .foregroundColor(vpn.appInstalled ? .green : .orange)
                Spacer()
                Text(vpn.appInstalled ? "Installée — active-la si besoin" : "Absente")
                    .font(.caption)
                    .foregroundColor(vpn.appInstalled ? .green : .orange)
            }
            if vpn.appInstalled {
                Button {
                    vpn.openAndEnable()
                } label: {
                    Label("Activer la boucle locale maintenant", systemImage: "play.circle.fill")
                }
            } else {
                Link(destination: vpn.appStoreURL) {
                    Label("Installer LocalDevVPN (App Store)", systemImage: "arrow.down.app")
                }
            }
        }
    }

    @ViewBuilder
    private var diagnosticsSection: some View {
        Section(header: Text("Diagnostic"), footer: Text("Le test vérifie que la boucle locale répond réellement (lockdownd via LocalDevVPN). Sans boucle active, « Pair with Note's » ne peut pas apparaître sur l'autre appareil.")) {
            Button {
                testLoopback()
            } label: {
                Label("Tester la boucle locale", systemImage: "network.badge.shield.half.filled")
            }
            switch loopbackStatus {
            case 0:
                HStack { ProgressView(); Text("Test en cours…").foregroundColor(.secondary) }
            case 1:
                Label("Boucle locale ACTIVE — lance l'appairage maintenant", systemImage: "checkmark.circle.fill").foregroundColor(.green)
            case 2:
                Label("Boucle locale INACTIVE — active LocalDevVPN (ci-dessus) puis re-teste", systemImage: "xmark.circle.fill").foregroundColor(.red)
            default:
                EmptyView()
            }
            HStack {
                Text("iOS de cet appareil")
                Spacer()
                Text("\(ProcessInfo.processInfo.operatingSystemVersion.majorVersion).\(ProcessInfo.processInfo.operatingSystemVersion.minorVersion)")
                    .foregroundColor(.secondary)
            }
            HStack {
                Text("Fichier d'appairage")
                Spacer()
                Text(FileManager.default.fileExists(atPath: PairingFileStore.url.path) ? "Présent ✓" : "Absent")
                    .foregroundColor(FileManager.default.fileExists(atPath: PairingFileStore.url.path) ? .green : .secondary)
            }
        }
    }

    /// Vraie vérification de la boucle : TCP vers lockdownd (10.7.0.1:62078).
    private func testLoopback() {
        loopbackStatus = 0
        let connection = NWConnection(host: "10.7.0.1", port: 62078, using: .tcp)
        let queue = DispatchQueue(label: "notes.loopback.test")
        var settled = false
        connection.stateUpdateHandler = { state in
            DispatchQueue.main.async {
                switch state {
                case .ready:
                    if !settled { settled = true; loopbackStatus = 1 }
                    connection.cancel()
                case .failed, .cancelled:
                    if !settled { settled = true; loopbackStatus = 2 }
                default:
                    break
                }
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 3) {
            DispatchQueue.main.async {
                if !settled {
                    settled = true
                    loopbackStatus = 2
                    connection.cancel()
                }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch service.phase {
        case .idle:
            Section {
                Button {
                    pairingAppleTV = false
                    service.start(discoverAppleTVs: false)
                } label: {
                    Label("Appairer un iPhone ou iPad", systemImage: "iphone")
                }
                Button {
                    pairingAppleTV = true
                    service.start(advertisePhone: false)
                } label: {
                    Label("Appairer une Apple TV", systemImage: "appletv")
                }
            } footer: {
                Text("Appairage sur l'appareil : l'AUTRE iPhone/iPad doit être sous iOS/iPadOS 26 ou 27, sur le même Wi-Fi, avec le Mode développeur activé — il affiche alors « Pair with Note's » dans Réglages › Confidentialité et sécurité › Mode développeur. Sous iOS 17.4 à 25, Apple n'affiche pas ce réglage : utilise l'import ci-dessous avec un fichier créé sur ordinateur (iloader, Sideloadly, idevicepair).")
            }

            Section(header: Text("Fichier d'appairage existant"), footer: Text("Importe un fichier créé sur ordinateur, par SideStore (intégré ou installé) ou par une autre app (.plist / .mobiledevicepairing). Il sera utilisé par le JIT, le GPS et les outils dès la boucle locale active.")) {
                Button {
                    showManualImporter = true
                } label: {
                    Label("Importer un fichier d'appairage", systemImage: "square.and.arrow.down")
                }
                Button {
                    importFromSideStore()
                } label: {
                    Label("Importer depuis SideStore", systemImage: "arrow.down.doc.fill")
                }
                if let manualImportMessage {
                    Text(manualImportMessage)
                        .font(.caption)
                        .foregroundColor(manualImportSuccess ? .green : .red)
                }
            }

        case .discovering:
            if pairingAppleTV {
                Section {
                    if service.appleTVDevices.isEmpty {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("Recherche d'Apple TV…")
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        ForEach(service.appleTVDevices) { device in
                            Button {
                                appleTVPIN = ""
                                service.pairAppleTV(device)
                            } label: {
                                Label(device.name, systemImage: "appletv")
                            }
                        }
                    }
                } header: {
                    Text("Choisis une Apple TV")
                } footer: {
                    Text("Sur l'Apple TV : Réglages › Télécommandes et appareils › App et appareils distants.")
                }
            } else {
                Section(header: Text("En attente"), footer: Text("Garde cette page ouverte : Note's annonce sa présence tant que cet écran est actif. La boucle locale (LocalDevVPN) doit être active — c'est elle qui porte la connexion d'appairage.")) {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Note's est détectable…")
                            .foregroundStyle(.secondary)
                    }
                }
                Section {
                    if #available(iOS 27.0, *) {
                        Button(action: openPairingSettings) {
                            Label("Ouvrir Réglages", systemImage: "gear")
                        }
                    }
                    guideStep(1, "Ouvre Réglages sur l'appareil à appairer (iOS 26/27 requis).")
                    guideStep(2, "Va dans Confidentialité et sécurité → Mode développeur.")
                    guideStep(3, "Touche « Pair with \(service.hostname) ».")
                } header: {
                    Text("Sur l'iPhone ou l'iPad à appairer")
                }
            }
            cancelSection

        case .waiting:
            Section {
                if let code = service.pairingCode {
                    VStack(spacing: 8) {
                        Text("Code d'appairage")
                            .font(.headline)
                        Text(code)
                            .font(.system(size: 34, weight: .bold, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity)
                        Text("Saisis ce code sur l'iPhone ou l'iPad à appairer.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.vertical, 4)
                } else {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(service.mode == .appleTV
                             ? "Pairing with \(service.selectedAppleTVName ?? "Apple TV")…"
                             : "Confirming the iPhone or iPad pairing…")
                    }
                }
            }
            cancelSection

        case .appleTVPIN:
            Section {
                TextField("Six-digit code", text: $appleTVPIN)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .multilineTextAlignment(.center)
                    .font(.system(size: 32, weight: .semibold))
                    .onChange(of: appleTVPIN) { newValue in
                        appleTVPIN = String(newValue.filter { $0 >= "0" && $0 <= "9" }.prefix(6))
                    }
                Button("Appairer") {
                    service.submitAppleTVPIN(appleTVPIN)
                    appleTVPIN = ""
                }
                .disabled(appleTVPIN.count != 6)
            } header: {
                Text("Appairer avec \(service.selectedAppleTVName ?? "Apple TV")")
            } footer: {
                Text("Saisis le code à six chiffres affiché sur l'Apple TV.")
            }
            cancelSection

        case .success(let name, let model, let isLocal):
            Section {
                Label("Appairage réussi", systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.green)
                if !name.isEmpty || !model.isEmpty {
                    Text([name, model].filter { !$0.isEmpty }.joined(separator: " · "))
                        .foregroundStyle(.secondary)
                }
                if isLocal {
                    Label("Utilisé par Note's", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
            }
            Section {
                if service.exportURL != nil {
                    Button {
                        showingAppPlacement = true
                    } label: {
                        Label("Placer dans une autre app", systemImage: "square.and.arrow.down.on.square")
                    }
                }
                if let exportURL = service.exportURL {
                    Button { stikPresentShareSheet(items: [exportURL]) } label: {
                        Label("Exporter le fichier d'appairage", systemImage: "square.and.arrow.up")
                    }
                }
            } footer: {
                Text(isLocal
                     ? "Le fichier d'appairage est enregistré dans Note's. Tu peux aussi le placer dans une app compatible ou l'exporter."
                     : "You can place this pairing file in a supported app on the paired device or export it.")
            }

        case .failed(let message):
            Section {
                Label("Appairage impossible", systemImage: "xmark.octagon.fill")
                    .foregroundStyle(.red)
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Section {
                Button("Réessayer") {
                    service.reset()
                }
            }
        }
    }

    private func openPairingSettings() {
        Task { @MainActor in
            let destinations = [
                "App-prefs:",
                UIApplication.openSettingsURLString
            ]
            for destination in destinations {
                if let url = URL(string: destination), await UIApplication.shared.open(url) {
                    service.didOpenPairingSettings()
                    return
                }
            }
        }
    }

    private func applyPickerResult(_ result: Result<PairingFileSummary, Error>) {
        switch result {
        case .success(let summary):
            manualImportSuccess = true
            manualImportMessage = importSuccessMessage(source: "", summary: summary)
        case .failure(let error):
            manualImportSuccess = false
            manualImportMessage = "Import impossible : \(error.localizedDescription)"
        }
    }

    private func importFromSideStore() {
        PairingImportAction.importFromSideStore { result in
            switch result {
            case .success(.imported(let summary)):
                manualImportSuccess = true
                manualImportMessage = importSuccessMessage(source: "SideStore", summary: summary)
            case .success(.waitingForSideStore):
                manualImportSuccess = true
                manualImportMessage = "SideStore va renvoyer son fichier d'appairage à Note's…"
            case .failure(let error):
                manualImportSuccess = false
                manualImportMessage = "Import SideStore impossible : \(error.localizedDescription)"
            }
        }
    }

    private func importSuccessMessage(source: String, summary: PairingFileSummary?) -> String {
        let origin = source.isEmpty ? "" : " (\(source))"
        let kind = summary.map { " — \($0.kindLabel)" } ?? ""
        return "Fichier d'appairage installé\(origin) ✓\(kind) — le JIT, le GPS et les outils sont prêts (boucle locale active requise)."
    }

    private var cancelSection: some View {
        Section {
            Button("Annuler", role: .cancel) {
                service.cancel()
            }
        }
    }

    private func guideStep(_ number: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(.caption.bold())
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(.tint, in: Circle())
            Text(text)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct PairingFilePlacementView: View {
    @Environment(\.dismiss) private var dismiss
    let pairingFileURL: URL
    let target: PairingPlacementTarget?
    @State private var apps: [PairingDestinationApp] = []
    @State private var isLoading = true
    @State private var placingApp: PairingDestinationApp?
    @State private var pendingApp: PairingDestinationApp?
    @State private var message: String?
    @State private var isError = false

    var body: some View {
        NavigationView {
            Form {
                Section {
                    if isLoading {
                        ProgressView("Loading installed apps…")
                            .frame(maxWidth: .infinity)
                    } else if apps.isEmpty {
                        Text(target == nil
                             ? "No supported apps were found on this device."
                             : "No supported apps were found on the paired device.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(apps) { app in
                            Button {
                                pendingApp = app
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(app.name)
                                    Text(app.bundleID)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .disabled(placingApp != nil)
                        }
                    }
                } header: {
                    Text("Choisis une app")
                } footer: {
                    Text(target == nil
                         ? "Start the loopback.yaml profile in Clash Mi. Only apps with known Remote Pairing file destinations are listed. The selected app must allow access to its Documents folder."
                         : "Keep both devices on the same Wi-Fi network. Apps are read from the paired device. The selected app must allow access to its Documents folder.")
                }
                if let placingApp {
                    Section {
                        ProgressView("Placing pairing file in \(placingApp.name)…")
                            .frame(maxWidth: .infinity)
                    }
                }
                if let message {
                    Section {
                        Label(message, systemImage: isError ? "exclamationmark.triangle" : "checkmark.circle")
                            .foregroundStyle(isError ? .red : .green)
                    }
                }
            }
            .navigationTitle("Place Pairing File")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("OK") { dismiss() }
                        .disabled(placingApp != nil)
                }
            }
            .confirmationDialog(
                "Replace the pairing file in \(pendingApp?.name ?? "this app")?",
                isPresented: Binding(
                    get: { pendingApp != nil },
                    set: { if !$0 { pendingApp = nil } }
                ),
                titleVisibility: .visible,
                presenting: pendingApp
            ) { app in
                Button("Placer le fichier d'appairage", role: .destructive) {
                    pendingApp = nil
                    place(in: app)
                }
                Button("Annuler", role: .cancel) { pendingApp = nil }
            } message: { app in
                Text("Écrit dans Documents/\(app.path) en remplaçant tout fichier d'appairage existant.")
            }
        }
        .interactiveDismissDisabled(placingApp != nil)
        .task {
            do {
                let loaded = try await Task.detached {
                    try JITEnableContext.shared.pairingDestinationApps(target: target)
                }.value
                guard !Task.isCancelled else { return }
                apps = loaded
            } catch {
                guard !Task.isCancelled else { return }
                isError = true
                message = error.localizedDescription
            }
            isLoading = false
        }
    }

    private func place(in app: PairingDestinationApp) {
        placingApp = app
        message = nil
        Task {
            do {
                let data = try Data(contentsOf: pairingFileURL)
                try await Task.detached {
                    try JITEnableContext.shared.placePairingFile(data, in: app, target: target)
                }.value
                isError = false
                message = "Pairing file placed in \(app.name)."
            } catch {
                isError = true
                message = error.localizedDescription
            }
            placingApp = nil
        }
    }
}
