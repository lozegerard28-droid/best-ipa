//
//  StikVPNManager.swift
//  Note's (StikKit)
//
//  Intégration LocalDevVPN : l'app gratuite (App Store, id6755608044) fournit
//  la boucle 10.7.0.1 requise par l'appairage, le JIT et le GPS. Note's ne
//  peut pas embarquer sa propre VPN : l'entitlement packet-tunnel-provider
//  exige un compte développeur PAYANT — le sideload (SideStore/AltStore)
//  ne peut pas l'obtenir. LocalDevVPN ouvre un schéma d'URL avec retour :
//  localdevvpn://enable?scheme=<notre> démarre le VPN et revient ici.
//

import Foundation
import SwiftUI
import UIKit

final class LocalDevVPNManager: ObservableObject {
    static let shared = LocalDevVPNManager()

    /// LocalDevVPN est-elle installée ? (rafraîchi à l'affichage)
    @Published private(set) var appInstalled: Bool = true

    /// Notre premier schéma d'URL (livecontainer / notes2 / notes3…) pour le retour.
    private(set) var ourScheme: String = "livecontainer"

    let appStoreURL = URL(string: "https://apps.apple.com/app/id6755608044")!
    private let baseSchemeURL = URL(string: "localdevvpn://")!

    private init() {
        if let types = Bundle.main.infoDictionary?["CFBundleURLTypes"] as? [[String: Any]],
           let first = types.first,
           let schemes = first["CFBundleURLSchemes"] as? [String],
           let scheme = schemes.first, !scheme.isEmpty {
            ourScheme = scheme
        }
    }

    func refresh() {
        appInstalled = UIApplication.shared.canOpenURL(baseSchemeURL)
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
}
