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
        case vpnSetup
        case script
        case stoppingScript
        case scriptStopped
        case scriptFinished
        case scriptFailed
        case finishingJIT
        case attachFailed
        case detachFailed
        case jit
        case jitFailed
        case jitComplete
    }

    static var isAvailable: Bool { false }
    static var isEnabled: Bool { false }
    /// Note's tourne comme app autonome MAIS le rappel post-VPN doit revenir
    /// vers Note's : « false » donne le schéma enregistré (livecontainer/notes2/notes3).
    static var isStandalone: Bool { false }

    static func start(
        _ work: Work,
        detail: String? = nil,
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
    static func end(_ session: Session?, completion: Work? = nil, detail: String? = nil) -> Task<Void, Never>? { nil }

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
    func requestLiveActivityDebugAudio() {}
    func releaseLiveActivityDebugAudio() {}
}

// MARK: - LoopbackVPNSetupView (repli Clash Mi — profil de boucle)

struct LoopbackVPNSetupView: View {
    @Environment(\.presentationMode) private var presentationMode

    private let appStoreURL = URL(string: "https://apps.apple.com/app/clash-mi/id6744321968")!
    private let profileURL = URL(string: "clashmi://install-config?url=https%3A%2F%2Fraw.githubusercontent.com%2FStikDebug%2FStikDebug%2Frefs%2Fheads%2Fmain%2Floopback.yaml&name=loopback.yaml")!

    var body: some View {
        NavigationView {
            Form {
                Section(footer: Text("Importe le profil une seule fois. Dans Clash Mi, sélectionne loopback.yaml et active le VPN, puis reviens dans Note's.")) {
                    Link(destination: appStoreURL) {
                        Label("Télécharger Clash Mi", systemImage: "arrow.down.app")
                    }
                    Button {
                        KeepAliveLiveActivity.openVPN(profileURL, work: .vpnSetup) {
                            UIApplication.shared.open(appStoreURL)
                        }
                    } label: {
                        Label("Importer le profil de boucle", systemImage: "square.and.arrow.down")
                    }
                    Button {
                        if let bundled = Bundle(for: LocalDevVPNManager.self).url(forResource: "loopback", withExtension: "yaml") {
                            stikPresentShareSheet(items: [bundled])
                        }
                    } label: {
                        Label("Exporter le profil (fichier)", systemImage: "doc.on.doc")
                    }
                }
                Section(header: Text("Autres apps VPN compatibles")) {
                    Button {
                        if let url = URL(string: "localdevvpn://enable") {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        Label("Ouvrir LocalDevVPN", systemImage: "shield.lefthalf.filled")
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
            .navigationTitle("Boucle locale (repli)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("OK") { presentationMode.wrappedValue.dismiss() }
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
