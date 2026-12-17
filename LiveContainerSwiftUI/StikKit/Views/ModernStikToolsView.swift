//
//  ModernStikToolsView.swift
//  Note's (StikKit)
//
//  ONGLET OUTILS — toutes les fonctionnalités StikDebug dans une seule interface :
//  appairage sur l'appareil, JIT (état + méthode), console, processus, infos
//  appareil, simulation GPS, scripts, profils & expirations.
//

import SwiftUI
import UIKit

struct ModernStikToolsView: View {
    @StateObject private var logManager = LogManager.shared
    @State private var txmStatus: String = "…"
    @State private var getTaskAllow: Bool?

    var body: some View {
        NavigationView {
            List {
                statutSection
                appairageSection
                jitSection
                outilsSection
            }
            .navigationTitle("Outils")
        }
        .navigationViewStyle(.stack)
        .onAppear(perform: refreshStatus)
    }

    // MARK: - Sections

    private var statutSection: some View {
        Section(header: Text("Appareil")) {
            DeviceConnectionStatusView()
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

    private var appairageSection: some View {
        Section(header: Text("Appairage (sans autre app)"), footer: Text("Importe un fichier d'appairage (.plist) obtenu via Finder/idevice_pair — il est stocké dans Documents/StikJIT/pairingFile.plist.")) {
            NavigationLink(destination: OnDevicePairingView(service: OnDevicePairingService.shared)) {
                Label("Appairage sur l'appareil", systemImage: "personalhotspot")
            }
            NavigationLink(destination: DeviceInfoView()) {
                Label("Infos appareil", systemImage: "iphone.gen3")
            }
        }
    }

    private var jitSection: some View {
        Section(header: Text("JIT"), footer: Text("Méthode StikDebug : Note's ouvre StikDebug avec l'identifiant et le PID du processus cible. La méthode intégrée (helper) arrive avec la phase B.")) {
            Button {
                openStikDebugForSelf()
            } label: {
                Label("Activer le JIT via StikDebug", systemImage: "bolt.fill")
            }
            NavigationLink(destination: ConsoleLogsView()) {
                Label("Console", systemImage: "terminal")
                    .badge(logManager.errorCount > 0 ? String(logManager.errorCount) : "")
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
            NavigationLink(destination: StikLocationSimulationView()) {
                Label("Simulation GPS", systemImage: "location.circle.fill")
            }
        }
    }

    // MARK: - Actions

    private func refreshStatus() {
        txmStatus = ProcessInfo.processInfo.hasTXM ? "Présent" : "Absent"
        getTaskAllow = StikEntitlementChecker.hasGetTaskAllow()
    }

    /// Ouvre StikDebug pour activer le JIT de Note's elle-même (méthode du guide,
    /// avec bundle-id + pid ; script universal si TXM présent).
    private func openStikDebugForSelf() {
        guard let bundleID = Bundle.main.bundleIdentifier else { return }
        var components = URLComponents()
        components.scheme = "stikdebug"
        components.host = "enable-jit"
        components.queryItems = [
            URLQueryItem(name: "bundle-id", value: bundleID),
            URLQueryItem(name: "pid", value: String(getpid()))
        ]
        if ProcessInfo.processInfo.hasTXM {
            components.queryItems?.append(
                URLQueryItem(name: "script-name", value: "universal.js")
            )
        }
        guard let url = components.url else { return }
        if UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url)
        } else {
            logManager.addErrorLog("StikDebug n'est pas installé (schéma stikdebug indisponible).")
        }
    }
}

// MARK: - Vérification d'entitlement (guide StikJIT — SecTask)

enum StikEntitlementChecker {
    static func hasGetTaskAllow() -> Bool {
        guard let bundle = Bundle.main.bundleIdentifier else { return false }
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
        // bundle est utilisé par les logs d'intégration (guide : ne jamais logger le contenu du pairing file)
    }

    /// Extrait le plist CMS d'un profil de provisioning (bornes « <?xml » / « </plist> »).
    private static func extractProvisioningPlist(from data: Data) -> Data? {
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8)),
              end.upperBound > start.lowerBound else { return nil }
        return data.subdata(in: start.lowerBound..<end.upperBound)
    }
}

// MARK: - Simulation GPS (simple, phase A)

struct StikLocationSimulationView: View {
    @State private var latitude: String = ""
    @State private var longitude: String = ""
    @State private var status: String = ""
    @State private var isActive = false

    var body: some View {
        Form {
            Section(header: Text("Position fixe"), footer: Text("Simule une position GPS sur l'appareil (l'appairage doit être actif).")) {
                TextField("Latitude (ex. 48.8566)", text: $latitude)
                    .keyboardType(.numbersAndPunctuation)
                TextField("Longitude (ex. 2.3522)", text: $longitude)
                    .keyboardType(.numbersAndPunctuation)
                HStack {
                    Button {
                        start()
                    } label: {
                        Label("Démarrer", systemImage: "location.fill")
                    }
                    .disabled(!coordinatesValid)
                    Spacer()
                    if isActive {
                        Button(role: .destructive) {
                            stop()
                        } label: {
                            Label("Arrêter", systemImage: "location.slash")
                        }
                    }
                }
                if !status.isEmpty {
                    Text(status).font(.caption).foregroundColor(.secondary)
                }
            }
        }
        .navigationTitle("Simulation GPS")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var coordinatesValid: Bool {
        Double(latitude) != nil && Double(longitude) != nil
    }

    private func start() {
        guard let lat = Double(latitude), let lon = Double(longitude) else { return }
        let ok = StikLocationSender.send(latitude: lat, longitude: lon)
        isActive = ok
        status = ok
            ? "Position active (\(String(format: "%.5f", lat)), \(String(format: "%.5f", lon)))"
            : "Échec — vérifie l'appairage et la connexion (LocalDevVPN)."
    }

    private func stop() {
        _ = StikLocationSender.clear()
        isActive = false
        status = ""
    }
}

enum StikLocationSender {
    static func send(latitude: Double, longitude: Double) -> Bool {
        let path = PairingFileStore.url.path
        guard FileManager.default.fileExists(atPath: path) else { return false }
        let result = simulate_location(DeviceConnectionContext.targetIPAddress, latitude, longitude, path)
        return result == 0
    }

    static func clear() -> Bool {
        clear_simulated_location() == 0
    }
}
