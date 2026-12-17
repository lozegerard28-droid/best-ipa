//
//  StikKeepAliveShim.swift
//  Note's (StikKit)
//
//  Shim de compatibilité : les modules portés de StikDebug (LocationSimulationSession,
//  OnDevicePairingService) utilisent la pile Keep-alive de StikDebug (Live Activities,
//  audio silencieux) pour survivre en arrière-plan. Note's l'implémentera à sa façon
//  (phase B) : ce shim fournit des types no-op avec la même API, de sorte que les
//  fichiers portés restent PRISTINES (re-synchronisables depuis StikDebug upstream).
//

import Foundation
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

    static func migrateSelection() {}
}

// MARK: - KeepAliveLiveActivity (Live Activities — no-op)

enum KeepAliveLiveActivity {
    final class Session {}

    enum Work: String, Equatable {
        case location
        case route
        case pairingConfirmation
    }

    static var isAvailable: Bool { false }
    static var isEnabled: Bool { false }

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
}

// MARK: - BackgroundAudioManager (audio silencieux — no-op)

final class BackgroundAudioManager {
    static let shared = BackgroundAudioManager()
    private init() {}
    func requestStart() {}
    func requestStop() {}
}
