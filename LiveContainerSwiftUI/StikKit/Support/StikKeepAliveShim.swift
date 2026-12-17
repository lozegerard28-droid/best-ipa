//
//  StikKeepAliveShim.swift
//  Note's (StikKit)
//
//  Shim de compatibilité : les modules portés de StikDebug utilisent la pile
//  Keep-alive de StikDebug (Live Activities, audio silencieux, VPN guidé) pour
//  survivre en arrière-plan. Note's l'implémentera à sa façon (phase B) : ce
//  shim fournit des types no-op avec la MÊME API, de sorte que les fichiers
//  portés restent PRISTINES (re-synchronisables depuis StikDebug upstream).
//  + helpers iOS 15 (partage, API documentsDirectory, LoopbackVPNSetupView).
//

import Foundation
import CoreLocation
import MapKit
import SwiftUI
import UIKit

// MARK: - KeepAliveActivityAttributes (attributs de Live Activity — no-op ici)

enum KeepAliveActivityAttributes {
    struct RouteMetrics {
        let distance: CLLocationDistance
        let duration: TimeInterval

        init(distance: CLLocationDistance, duration: TimeInterval) {
            self.distance = distance
            self.duration = duration
        }
    }
}

// MARK: - KeepAliveMethod (méthode de survie en arrière-plan)

enum KeepAliveMethod: String {
    case silentAudio, backgroundLocation, liveActivities

    static var defaultMethod: Self { .backgroundLocation }

    static var current: Self {
        // Note's : pas encore de Live Activities (shim) — jamais .liveActivities,
        // pour que les services portés empruntent le chemin « tâche de fond ».
        .silentAudio
    }

    static func select(_ method: KeepAliveMethod) {}
    static func migrateSelection() {}
}

// MARK: - KeepAliveLiveActivity (Live Activities — no-op)

enum KeepAliveLiveActivity {
    final class Session {
        let id = String()
    }

    enum Work: String, Equatable {
        case location
        case route
        case pairingConfirmation
        case pairingSetup
        case paired
        case vpnConnect
    }

    static var isAvailable: Bool { false }
    static var isEnabled: Bool { false }
    /// Note's tourne comme app autonome MAIS le rappel post-VPN doit revenir
    /// vers Note's : « false » donne le schéma enregistré (livecontainer/notes2/notes3).
    static var isStandalone: Bool { false }

    static func start(
        _ work: Work,
        detail: String?,
        routeProgress: Double? = nil,
        routeMetrics: KeepAliveActivityAttributes.RouteMetrics? = nil
    ) -> Session? { nil }

    static func update(
        _ session: Session?,
        work: Work,
        detail: String? = nil,
        isPaused: Bool = false,
        routeProgress: Double? = nil,
        routeMetrics: KeepAliveActivityAttributes.RouteMetrics? = nil
    ) {}

    @discardableResult
    static func end(_ session: Session?, completion: Work? = nil) -> Task<Void, Never>? { nil }

    static func requestFirstBackgroundAlert(_ session: Session?) {}
    static func requestHandoffAlert(_ session: Session?) {}

    /// Ouverture guidée des apps VPN (clashmi / localdevvpn / sing-box).
    /// Shim : on tente l'ouverture réelle de l'URL, puis on enchaîne la suite.
    static func openVPN(
        _ url: URL,
        work: Work,
        detail: String? = nil,
        completion: (() -> Void)? = nil
    ) {
        UIApplication.shared.open(url) { _ in
            completion?()
        }
    }
}

// MARK: - BackgroundAudioManager (audio silencieux — no-op)

final class BackgroundAudioManager {
    static let shared = BackgroundAudioManager()
    private init() {}
    func requestStart() {}
    func requestStop() {}
}

// MARK: - RouteTravelMode (copié de StikDebug/MapSelectionView — dépendance du session)

enum RouteTravelMode: String, Codable, CaseIterable {
    case driving, walking, running, cycling

    var title: String {
        switch self {
        case .driving: return "Conduite"
        case .walking: return "Marche"
        case .running: return "Course"
        case .cycling: return "Vélo"
        }
    }

    var icon: String {
        switch self {
        case .driving: return "car.fill"
        case .walking: return "figure.walk"
        case .running: return "figure.run"
        case .cycling: return "bicycle"
        }
    }

    var transportType: MKDirectionsTransportType {
        switch self {
        case .driving: return .automobile
        case .walking, .running: return .walking
        case .cycling: return .cycling
        }
    }

    var fixedSpeed: CLLocationSpeed? {
        switch self {
        case .driving: return nil
        case .walking: return 3 * 0.44704
        case .running: return 6 * 0.44704
        case .cycling: return 13 * 0.44704
        }
    }
}

// MARK: - LoopbackVPNSetupView (remplacement minimal de StikDebug/SettingsView)

struct LoopbackVPNSetupView: View {
    @Environment(\.presentationMode) private var presentationMode

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("VPN locale de développement"), footer: Text("L'adresse de l'appareil (10.7.0.1) passe par cette VPN locale : elle est requise pour parler à l'outil d'assistance installé par l'appairage.")) {
                    Button {
                        if let url = URL(string: "localdevvpn://enable") {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        Label("Activer LocalDevVPN", systemImage: "shield.lefthalf.filled")
                    }
                }
                Section(header: Text("Alternatives")) {
                    Button {
                        if let url = URL(string: "clashmi://connect") {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        Label("Ouvrir ClashMI", systemImage: "bolt.horizontal.fill")
                    }
                    Button {
                        if let url = URL(string: "sing-box://") {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        Label("Ouvrir sing-box", systemImage: "box.stack")
                    }
                }
            }
            .navigationTitle("VPN")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Fermer") { presentationMode.wrappedValue.dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

// MARK: - Helpers iOS 15 (partage système, documentsDirectory)

/// Partage via UIActivityViewController depuis le contrôleur le plus haut.
func stikPresentShareSheet(items: [Any]) {
    guard let scene = UIApplication.shared.connectedScenes
        .compactMap({ $0 as? UIWindowScene }).first,
          var top = scene.keyWindow?.rootViewController else { return }
    while let presented = top.presentedViewController { top = presented }
    let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
    if let pop = sheet.popoverPresentationController {
        pop.sourceView = top.view
        pop.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
    }
    top.present(sheet, animated: true)
}

extension URL {
    /// API iOS 16 `URL.documentsDirectory` — équivalent iOS 15 pour les fichiers portés.
    static var documentsDirectory15: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
}
