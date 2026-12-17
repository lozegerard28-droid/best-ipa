//
//  StikVPNManager.swift
//  Note's (StikKit)
//
//  VPN de loopback intégré : installe et pilote l'extension TunnelProv via
//  NEVPNManager (schéma éprouvé de StosVPN / SideStore). Une fois activé,
//  l'appairage, le JIT, la simulation GPS et le montage DDI fonctionnent
//  sans aucune autre application — y compris en mode avion.
//

import Foundation
import NetworkExtension
import SwiftUI

final class StikVPNManager: ObservableObject {
    static let shared = StikVPNManager()

    enum TunnelStatus {
        case disconnected, connecting, connected, disconnecting, error

        var label: String {
            switch self {
            case .disconnected: return "Désactivé"
            case .connecting: return "Connexion…"
            case .connected: return "Actif"
            case .disconnecting: return "Déconnexion…"
            case .error: return "Erreur"
            }
        }

        var color: Color {
            switch self {
            case .disconnected: return .gray
            case .connecting, .disconnecting: return .orange
            case .connected: return .green
            case .error: return .red
            }
        }

        var systemImage: String {
            switch self {
            case .disconnected: return "network.slash"
            case .connecting, .disconnecting: return "network.badge.shield.half.filled"
            case .connected: return "checkmark.shield.fill"
            case .error: return "exclamationmark.shield.fill"
            }
        }
    }

    @Published var status: TunnelStatus = .disconnected
    @Published var vpnManager: NETunnelProviderManager?
    @Published var lastErrorMessage: String?
    @Published var entitlementBlocked = false

    private var statusObserver: NSObjectProtocol?

    private var tunnelBundleID: String {
        (Bundle.main.bundleIdentifier ?? "com.anonymousdev-1.note-s") + ".TunnelProv"
    }

    private init() {
        observeStatus()
        loadTunnelPreferences()
    }

    deinit {
        if let statusObserver {
            NotificationCenter.default.removeObserver(statusObserver)
        }
    }

    // MARK: Statut

    private func observeStatus() {
        statusObserver = NotificationCenter.default.addObserver(
            forName: .NEVPNStatusDidChange, object: nil, queue: .main
        ) { [weak self] notification in
            guard let self else { return }
            guard let connection = notification.object as? NEVPNConnection,
                  (connection as AnyObject).manager === self.vpnManager else { return }
            self.syncStatus(from: connection.status)
        }
    }

    private func syncStatus(from raw: NEVPNStatus) {
        switch raw {
        case .connected: status = .connected
        case .connecting: status = .connecting
        case .disconnecting: status = .disconnecting
        case .disconnected:
            status = (status == .connecting) ? .error : .disconnected
        case .invalid: status = .error
        @unknown default: status = .disconnected
        }
    }

    // MARK: Chargement / création de la configuration

    func loadTunnelPreferences() {
        NETunnelProviderManager.loadAllFromPreferences { [weak self] managers, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let error {
                    self.lastErrorMessage = "Lecture de la configuration VPN impossible : \(error.localizedDescription)"
                }
                let ours = (managers ?? []).filter { manager in
                    (manager.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == self.tunnelBundleID
                }
                if let existing = ours.first {
                    self.vpnManager = existing
                    self.syncStatus(from: existing.connection.status)
                } else {
                    self.vpnManager = nil
                    self.status = .disconnected
                }
            }
        }
    }

    /// Crée la configuration VPN Note's (à appeler avant le premier démarrage).
    func prepareConfiguration(completion: ((NETunnelProviderManager?) -> Void)? = nil) {
        NETunnelProviderManager.loadAllFromPreferences { [weak self] managers, error in
            guard let self else { return }
            DispatchQueue.main.async {
                if let error {
                    self.lastErrorMessage = "VPN indisponible : \(error.localizedDescription)"
                    self.entitlementBlocked = Self.looksLikeEntitlementError(error)
                    completion?(nil)
                    return
                }
                let ours = (managers ?? []).filter { manager in
                    (manager.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == self.tunnelBundleID
                }
                let manager = ours.first ?? NETunnelProviderManager()
                manager.localizedDescription = "Note's"

                let proto = NETunnelProviderProtocol()
                proto.providerBundleIdentifier = self.tunnelBundleID
                proto.serverAddress = "Boucle locale Note's"
                manager.protocolConfiguration = proto

                let onDemandRule = NEOnDemandRuleEvaluateConnection()
                onDemandRule.interfaceTypeMatch = .any
                onDemandRule.connectionRules = [NEEvaluateConnectionRule(
                    matchDomains: ["10.7.0.0", "10.7.0.1"],
                    andAction: .connectIfNeeded
                )]
                manager.onDemandRules = [onDemandRule]
                manager.isOnDemandEnabled = true
                manager.isEnabled = true

                manager.saveToPreferences { saveError in
                    DispatchQueue.main.async {
                        if let saveError {
                            self.lastErrorMessage = "Enregistrement du VPN impossible : \(saveError.localizedDescription)"
                            self.entitlementBlocked = Self.looksLikeEntitlementError(saveError)
                            completion?(nil)
                        } else {
                            manager.loadFromPreferences { loadError in
                                DispatchQueue.main.async {
                                    if let loadError {
                                        self.lastErrorMessage = loadError.localizedDescription
                                        completion?(nil)
                                    } else {
                                        self.vpnManager = manager
                                        completion?(manager)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private static func looksLikeEntitlementError(_ error: Error) -> Bool {
        let text = (error as NSError).localizedDescription.lowercased()
        return text.contains("entitlement") || text.contains("configuration not allowed")
            || text.contains("profil") && text.contains("autoris")
    }

    // MARK: Démarrage / arrêt

    func startVPN() {
        lastErrorMessage = nil
        let ensureStart: (NETunnelProviderManager?) -> Void = { [weak self] manager in
            guard let self, let manager else { return }
            self.vpnManager = manager
            if manager.connection.status == .connected {
                self.status = .connected
                return
            }
            self.status = .connecting
            let options: [String: NSObject] = [
                "TunnelDeviceIP": (UserDefaults.standard.string(forKey: "notesTunnelDeviceIP") ?? "10.7.0.0") as NSObject
            ]
            do {
                try manager.connection.startVPNTunnel(options: options)
            } catch {
                self.status = .error
                self.lastErrorMessage = "Démarrage du VPN impossible : \(error.localizedDescription)"
                LogManager.shared.addErrorLog("VPN Note's : démarrage impossible — \(error.localizedDescription)")
            }
        }

        if let manager = vpnManager {
            ensureStart(manager)
        } else {
            prepareConfiguration { manager in
                if manager == nil {
                    self.status = .error
                }
                ensureStart(manager)
            }
        }
    }

    func stopVPN() {
        guard let manager = vpnManager else { return }
        status = .disconnecting
        manager.connection.stopVPNTunnel()
    }

    func toggle() {
        switch status {
        case .connected, .connecting:
            stopVPN()
        default:
            startVPN()
        }
    }

    /// S'assure que le VPN est actif avant appairage/JIT/GPS (sans duplicated UI).
    func ensureActive(completion: @escaping (Bool) -> Void) {
        if status == .connected {
            completion(true)
            return
        }
        loadTunnelPreferences()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self else { return }
            if self.status == .connected {
                completion(true)
                return
            }
            self.startVPN()
            // Petite fenêtre pour l'établissement ; l'appelant réessaie si besoin.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                completion(self.status == .connected)
            }
        }
    }
}
