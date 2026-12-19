//
//  HealthStepService.swift
//  Note's (StikKit)
//
//  Écriture directe des pas dans Apple Santé via HealthKit (option 1) :
//  les échantillons portent Note's comme source (pas de Raccourcis, pas de
//  saisie manuelle). Sert au deux usages :
//  - simulation d'itinéraire à pied : pas proportionnels à la distance
//    parcourue (~1 330 pas/km), ajoutés par petits blocs aléatoires ;
//  - Outils › Ajouter des pas : quantité exacte demandée, répartie par
//    ManualStepSimulation sur une durée proportionnelle.
//
//  Marqueur CI : notes.health.steps
//
//  researched: yes — sources : Apple Developer HealthKit
//  (HKHealthStore.requestAuthorization(toShare:read:), save(_:), 
//  HKQuantitySample.init(type:quantity:start:end:), HKQuantityTypeIdentifier
//  .stepCount, authorizationStatus(for:)), Info.plist NSHealthUpdateUsageDescription
//  et droit com.apple.developer.healthkit déjà présents dans le projet.
//

import Foundation
import HealthKit
import Combine
import UIKit

enum HealthStepError: LocalizedError, Equatable {
    case unavailable
    case denied
    case notDetermined
    case invalidCount
    case requestFailed(String)
    case saveFailed(String)

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return "Apple Santé n'est pas disponible sur cet appareil."
        case .denied:
            return "Accès à Apple Santé refusé. Autorise Note's dans Réglages › Santé › Données de santé › Pas (écriture)."
        case .notDetermined:
            return "Autorisation Apple Santé non accordée. Touche « Autoriser l'accès à Santé » puis accepte l'écriture des pas."
        case .invalidCount:
            return "Nombre de pas invalide."
        case .requestFailed(let message):
            return "Demande d'autorisation Santé impossible : \(message)"
        case .saveFailed(let message):
            return "Écriture dans Apple Santé impossible : \(message). Vérifie le droit Santé de Note's (sideloader : Impactor ajoute le droit ; SideStore peut le retirer)."
        }
    }
}

// MARK: - Service HealthKit (pas)

final class HealthStepService: ObservableObject {
    static let shared = HealthStepService()
    /// Marqueur CI (aussi présent dans les journaux).
    static let logMarker = "notes.health.steps"
    /// Pas moyens par kilomètre (pas moyen ≈ 0,75 m) : 1 000 / 0,75 ≈ 1 330.
    static let stepsPerKilometer: Double = 1330.0

    @Published private(set) var authorizationStatus: HKAuthorizationStatus = .notDetermined
    let isAvailable: Bool

    private let store = HKHealthStore()
    private let stepType: HKQuantityType?
    private let lock = NSLock()
    private var status: HKAuthorizationStatus = .notDetermined

    private init() {
        isAvailable = HKHealthStore.isHealthDataAvailable()
        stepType = HKQuantityType.quantityType(forIdentifier: .stepCount)
        status = Self.readStatus(store: store, isAvailable: isAvailable, stepType: stepType)
        authorizationStatus = status
    }

    private static func readStatus(store: HKHealthStore, isAvailable: Bool,
                                   stepType: HKQuantityType?) -> HKAuthorizationStatus {
        guard isAvailable, let stepType else { return .notDetermined }
        return store.authorizationStatus(for: stepType)
    }

    /// Vrai si l'écriture des pas est autorisée (lecture sûre depuis tout fil).
    var canWriteNow: Bool {
        lock.lock()
        defer { lock.unlock() }
        return status == .sharingAuthorized
    }

    var isDenied: Bool {
        lock.lock()
        defer { lock.unlock() }
        return status == .sharingDenied
    }

    var statusDescription: String {
        guard isAvailable else { return "Indisponible" }
        switch authorizationStatus {
        case .sharingAuthorized: return "Autorisé (écriture)"
        case .sharingDenied: return "Refusé"
        case .notDetermined: return "Non demandé"
        @unknown default: return "Inconnu"
        }
    }

    func refreshStatus() {
        let fresh = Self.readStatus(store: store, isAvailable: isAvailable, stepType: stepType)
        lock.lock()
        status = fresh
        lock.unlock()
        DispatchQueue.main.async {
            if self.authorizationStatus != fresh {
                self.authorizationStatus = fresh
            }
        }
    }

    /// Demande l'autorisation d'ÉCRIRE les pas (aucune lecture demandée).
    func requestAuthorization() async -> Result<Void, HealthStepError> {
        guard isAvailable, let stepType else {
            LogManager.shared.addErrorLog("Santé (\(Self.logMarker)) : HealthKit indisponible sur cet appareil.")
            return .failure(.unavailable)
        }
        do {
            try await store.requestAuthorization(toShare: [stepType], read: [])
            refreshStatus()
            if canWriteNow {
                LogManager.shared.addInfoLog("Santé (\(Self.logMarker)) : écriture des pas autorisée.")
                return .success(())
            }
            if isDenied {
                LogManager.shared.addInfoLog("Santé (\(Self.logMarker)) : écriture des pas refusée par l'utilisateur.")
                return .failure(.denied)
            }
            LogManager.shared.addInfoLog("Santé (\(Self.logMarker)) : autorisation non accordée.")
            return .failure(.notDetermined)
        } catch {
            LogManager.shared.addErrorLog("Santé (\(Self.logMarker)) : demande d'autorisation impossible — \(error.localizedDescription)")
            return .failure(.requestFailed(error.localizedDescription))
        }
    }

    /// Autorise si besoin (affiche la feuille Santé au premier usage).
    @discardableResult
    func ensureAuthorization() async -> Result<Void, HealthStepError> {
        refreshStatus()
        if canWriteNow { return .success(()) }
        if isDenied { return .failure(.denied) }
        return await requestAuthorization()
    }

    /// Enregistre un bloc de `count` pas sur l'intervalle [start, end] avec
    /// Note's comme source (aucun drapeau « saisi par l'utilisateur »).
    func saveSteps(_ count: Int, from start: Date, to end: Date) async throws {
        guard count > 0 else { return }
        guard isAvailable, let stepType else { throw HealthStepError.unavailable }
        refreshStatus()
        guard canWriteNow else {
            throw isDenied ? HealthStepError.denied : HealthStepError.notDetermined
        }
        let quantity = HKQuantity(unit: HKUnit.count(), doubleValue: Double(count))
        let safeEnd = max(end, start)
        let sample = HKQuantitySample(type: stepType, quantity: quantity, start: start, end: safeEnd)
        let objects: [HKObject] = [sample]
        do {
            try await store.save(objects)
        } catch {
            throw HealthStepError.saveFailed(error.localizedDescription)
        }
    }
}

// MARK: - Pas automatiques pendant une simulation de marche

/// Accumule la distance parcourue pendant une simulation d'itinéraire à pied
/// et enregistre les pas correspondants par petits blocs aléatoires
/// (seuil de 14 à 28 pas), au fil de la progression. Le reliquat est vidé à
/// l'arrivée ou à l'arrêt. Sans autorisation Santé, ne fait rien.
final class WalkingStepRecorder {
    private let lock = NSLock()
    private var pendingSteps: Double = 0
    private var blockStart: Date?
    private var threshold: Int = Int.random(in: 14...28)
    private var finished = false
    private var skippedUnauthorized = false

    /// Ajoute la distance parcourue depuis le dernier appel (mètres).
    func add(distanceMeters: Double) {
        guard distanceMeters > 0, distanceMeters.isFinite else { return }
        let now = Date()
        var toWrite: (count: Int, start: Date, end: Date)?

        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        if blockStart == nil { blockStart = now }
        pendingSteps += distanceMeters / 1000.0 * HealthStepService.stepsPerKilometer
        if pendingSteps >= Double(threshold) {
            let count = Int(pendingSteps.rounded(.down))
            if count > 0 {
                pendingSteps -= Double(count)
                let start = blockStart ?? now
                toWrite = (count, start, now)
                blockStart = now
                threshold = Int.random(in: 14...28)
            }
        }
        lock.unlock()

        if let toWrite {
            write(count: toWrite.count, start: toWrite.start, end: toWrite.end)
        }
    }

    /// Termine la simulation : enregistre le reliquat arrondi (si ≥ 1 pas).
    func finish() {
        let now = Date()
        var toWrite: (count: Int, start: Date, end: Date)?
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        finished = true
        let count = Int(pendingSteps.rounded())
        if count > 0, let start = blockStart {
            toWrite = (count, start, now)
        }
        pendingSteps = 0
        blockStart = nil
        lock.unlock()

        if let toWrite {
            write(count: toWrite.count, start: toWrite.start, end: toWrite.end)
        }
    }

    private func write(count: Int, start: Date, end: Date) {
        guard HealthStepService.shared.canWriteNow else {
            if !skippedUnauthorized {
                skippedUnauthorized = true
                LogManager.shared.addInfoLog("Santé (\(HealthStepService.logMarker)) : pas de marche ignorés (écriture non autorisée).")
            }
            return
        }
        Task {
            do {
                try await HealthStepService.shared.saveSteps(count, from: start, to: end)
            } catch {
                LogManager.shared.addErrorLog("Santé (\(HealthStepService.logMarker)) : \(count) pas de marche non enregistrés — \(error.localizedDescription)")
            }
        }
    }
}
