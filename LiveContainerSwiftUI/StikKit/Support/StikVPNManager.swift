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

    /// Schéma d'URL utilisé pour le retour dans Note's : « notes » (ou notes2/notes3)
    /// en priorité, jamais « livecontainer » quand un schéma Note's est déclaré.
    private(set) var ourScheme: String = "notes"

    let appStoreURL = URL(string: "https://apps.apple.com/app/id6755608044")!
    private let baseSchemeURL = URL(string: "localdevvpn://")!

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
