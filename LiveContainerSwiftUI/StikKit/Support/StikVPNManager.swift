//
//  StikVPNManager.swift
//  Note's (StikKit)
//
//  Boucle locale 10.7.0.1 requise par le JIT, le GPS et le disque développeur.
//  Note's ne peut pas embarquer sa propre VPN : l'entitlement
//  packet-tunnel-provider exige un compte développeur PAYANT.
//
//  Méthode principale (spec, ruling R3) : LocalDevVPN, déjà utilisée par
//  l'app. Solutions de repli si LocalDevVPN n'est pas installée : Clash Mi
//  avec le profil loopback.yaml (méthode de StikDebug 3.3+ / Husk), puis
//  sing-box. L'appairage sur l'appareil, lui, n'a PAS besoin de cette boucle.
//

import Foundation
import SwiftUI
import UIKit

final class LocalDevVPNManager: ObservableObject {
    static let shared = LocalDevVPNManager()

    /// LocalDevVPN est-elle installée ? (méthode principale, rafraîchi à l'affichage)
    @Published private(set) var appInstalled: Bool = false
    /// Clash Mi est-elle installée ? (solution de repli)
    @Published private(set) var clashMiInstalled: Bool = false

    /// Schéma d'URL utilisé pour le retour dans Note's : « notes » (ou notes2/notes3)
    /// en priorité, jamais « livecontainer » quand un schéma Note's est déclaré.
    private(set) var ourScheme: String = "notes"

    let appStoreURL = URL(string: "https://apps.apple.com/app/id6755608044")!
    let clashMiAppStoreURL = URL(string: "https://apps.apple.com/app/clash-mi/id6744321968")!
    let clashMiProfileURL = URL(
        string: "https://raw.githubusercontent.com/StikDebug/StikDebug/refs/heads/main/loopback.yaml"
    )!
    let clashMiInstallProfileURL = URL(
        string: "clashmi://install-config?url=https%3A%2F%2Fraw.githubusercontent.com%2FStikDebug%2FStikDebug%2Frefs%2Fheads%2Fmain%2Floopback.yaml&name=loopback.yaml"
    )!
    let clashMiConnectURL = URL(string: "clashmi://connect")!
    private let baseSchemeURL = URL(string: "localdevvpn://")!
    private let clashMiSchemeURL = URL(string: "clashmi://")!

    private init() {
        ourScheme = Self.preferredCallbackScheme()
    }

    private static func preferredCallbackScheme() -> String {
        guard let types = Bundle.main.infoDictionary?["CFBundleURLTypes"] as? [[String: Any]] else {
            return "notes"
        }
        let schemes = types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
            .filter { !$0.isEmpty }
        if let notes = schemes.first(where: { $0.lowercased().hasPrefix("notes") }) {
            return notes
        }
        if let other = schemes.first(where: { !$0.lowercased().hasPrefix("livecontainer") }) {
            return other
        }
        return schemes.first ?? "notes"
    }

    func refresh() {
        appInstalled = UIApplication.shared.canOpenURL(baseSchemeURL)
        clashMiInstalled = UIApplication.shared.canOpenURL(clashMiSchemeURL)
    }

    /// Active le VPN dans LocalDevVPN puis revient automatiquement dans Note's.
    func openAndEnable() {
        var components = URLComponents()
        components.scheme = "localdevvpn"
        components.host = "enable"
        components.queryItems = [URLQueryItem(name: "scheme", value: ourScheme)]
        guard let url = components.url else { return }
        UIApplication.shared.open(url)
    }

    /// Ouvre simplement LocalDevVPN (réglages, statut, journal).
    func openApp() {
        UIApplication.shared.open(baseSchemeURL)
    }

    /// Ouvre l'App Store (page LocalDevVPN).
    func openAppStore() {
        UIApplication.shared.open(appStoreURL)
    }

    /// Ouvre Clash Mi (l'utilisateur active le VPN loopback.yaml s'il ne l'est pas).
    func openClashMi() {
        UIApplication.shared.open(clashMiSchemeURL)
    }

    /// Demande à Clash Mi de se connecter au profil loopback.yaml.
    func connectClashMi() {
        UIApplication.shared.open(clashMiConnectURL)
    }

    /// Ouvre l'import du profil loopback.yaml dans Clash Mi (ou l'App Store).
    func importClashMiProfile() {
        refresh()
        if clashMiInstalled {
            UIApplication.shared.open(clashMiInstallProfileURL)
        } else {
            UIApplication.shared.open(clashMiAppStoreURL)
        }
    }

    /// Ouvre l'app de boucle locale la plus adaptée : LocalDevVPN d'abord
    /// (méthode principale), puis Clash Mi (loopback.yaml, repli), puis sing-box.
    /// `fallback` est appelé si aucune app n'est disponible (→ assistant).
    func openLoopbackChain(fallback: @escaping () -> Void) {
        refresh()
        if appInstalled {
            openAndEnable()
            return
        }
        if clashMiInstalled {
            connectClashMi()
            return
        }
        if let sing = URL(string: "sing-box://"), UIApplication.shared.canOpenURL(sing) {
            UIApplication.shared.open(sing)
            return
        }
        fallback()
    }
}
