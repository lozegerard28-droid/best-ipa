//
//  ManualStepSimulation.swift
//  Note's (StikKit)
//
//  Outils › Ajouter des pas : ajout manuel d'une quantité exacte de pas dans
//  Apple Santé (HealthKit, option 1, Note's comme source).
//  - durée totale proportionnelle au nombre de pas (~110 pas/min) ;
//  - blocs de pas de taille aléatoire (petits blocs, ~4 à 8 s chacun) ;
//  - intervalles légèrement variables, normalisés pour que la durée totale
//    reste exactement proportionnelle au total demandé ;
//  - somme des blocs exactement égale au total demandé ;
//  - indépendant du simulateur GPS.
//
//  Marqueur CI : notes.health.manual
//

import Foundation
import Combine
import UIKit

@MainActor
final class ManualStepSimulation: ObservableObject {
    static let logMarker = "notes.health.manual"
    /// Cadence moyenne de référence : 110 pas par minute.
    static let cadenceStepsPerMinute: Double = 110.0
    /// Durée moyenne d'un bloc (secondes).
    static let averageBlockInterval: TimeInterval = 6.0

    struct Block {
        let steps: Int
        let interval: TimeInterval
    }

    enum Phase: Equatable {
        case idle
        case requesting
        case running
        case finished
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var totalSteps: Int = 0
    @Published private(set) var deliveredSteps: Int = 0
    @Published private(set) var plannedDuration: TimeInterval = 0
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var message: String = ""

    private var task: Task<Void, Never>?
    private var blocks: [Block] = []

    var isActive: Bool {
        phase == .requesting || phase == .running
    }

    var remainingDuration: TimeInterval {
        max(0, plannedDuration - elapsed)
    }

    /// Durée totale proportionnelle au nombre de pas demandé.
    static func plannedDuration(forSteps steps: Int) -> TimeInterval {
        guard steps > 0 else { return 0 }
        return Double(steps) / cadenceStepsPerMinute * 60.0
    }

    /// Construit le plan de blocs : intervalles aléatoires légèrement variables
    /// (normalisés sur la durée totale), tailles de blocs aléatoires, somme
    /// exactement égale à `totalSteps`.
    static func makeBlocks(totalSteps: Int, duration: TimeInterval) -> [Block] {
        guard totalSteps > 0 else { return [] }
        let safeDuration = max(0.2, duration)
        let rawCount = Int((safeDuration / averageBlockInterval).rounded())
        let count = max(1, min(totalSteps, max(1, rawCount)))

        if count == 1 {
            return [Block(steps: totalSteps, interval: safeDuration)]
        }

        // Poids aléatoires (intervalles légèrement variables), normalisés pour
        // que la somme des intervalles = durée totale exacte.
        let weights = (0..<count).map { _ in Double.random(in: 0.78...1.22) }
        let weightSum = weights.reduce(0, +)
        let intervals = weights.map { safeDuration * $0 / weightSum }

        // Tailles de blocs : part idéale (proportionnelle à l'intervalle) ×
        // variation aléatoire, bornée pour rester régulière, et réservation
        // d'au moins 1 pas pour chaque bloc restant.
        var blocks: [Block] = []
        blocks.reserveCapacity(count)
        var remainingSteps = totalSteps
        for (index, interval) in intervals.enumerated() {
            let blocksLeft = count - index
            if blocksLeft == 1 {
                blocks.append(Block(steps: remainingSteps, interval: interval))
                remainingSteps = 0
                break
            }
            let ideal = Double(totalSteps) * (interval / safeDuration)
            let jittered = ideal * Double.random(in: 0.82...1.18)
            let maxAllowed = remainingSteps - (blocksLeft - 1)
            let cap = max(1, min(maxAllowed, Int((ideal * 1.35).rounded(.up)) + 1))
            var steps = Int(jittered.rounded())
            steps = min(max(1, steps), cap)
            blocks.append(Block(steps: steps, interval: interval))
            remainingSteps -= steps
        }
        // Sécurité : si un arrondi laissait des pas, ils vont au dernier bloc.
        if remainingSteps != 0, !blocks.isEmpty {
            let last = blocks.removeLast()
            blocks.append(Block(steps: last.steps + remainingSteps, interval: last.interval))
        }
        return blocks
    }

    func start(steps: Int, service: HealthStepService = .shared) {
        guard !isActive else { return }
        guard steps > 0 else {
            phase = .failed(HealthStepError.invalidCount.localizedDescription)
            message = HealthStepError.invalidCount.localizedDescription
            return
        }
        task?.cancel()
        totalSteps = steps
        deliveredSteps = 0
        elapsed = 0
        plannedDuration = Self.plannedDuration(forSteps: steps)
        blocks = []
        message = ""
        phase = .requesting

        task = Task { [weak self] in
            let authorization = await service.requestAuthorization()
            guard let self else { return }
            guard !Task.isCancelled else {
                self.finishRun(cancelled: true)
                return
            }
            switch authorization {
            case .failure(let error):
                self.phase = .failed(error.localizedDescription)
                self.message = error.localizedDescription
                self.task = nil
                LogManager.shared.addErrorLog("Santé (\(Self.logMarker)) : \(error.localizedDescription)")
                return
            case .success:
                break
            }
            await self.runBlocks(service: service)
        }
    }

    func stop() {
        guard isActive else { return }
        task?.cancel()
        if phase == .requesting {
            phase = .idle
            message = "Opération annulée."
            task = nil
        }
    }

    private func runBlocks(service: HealthStepService) async {
        let plan = Self.makeBlocks(totalSteps: totalSteps, duration: plannedDuration)
        blocks = plan
        phase = .running
        UIApplication.shared.isIdleTimerDisabled = true
        LogManager.shared.addInfoLog("Santé (\(Self.logMarker)) : \(totalSteps) pas sur \(Int(plannedDuration.rounded())) s en \(plan.count) blocs aléatoires (sans GPS).")

        var blockStart = Date()
        for block in plan {
            if Task.isCancelled { break }
            do {
                try await Task.sleep(nanoseconds: UInt64(max(0.05, block.interval) * 1_000_000_000))
            } catch {
                break
            }
            if Task.isCancelled { break }
            let blockEnd = blockStart.addingTimeInterval(block.interval)
            do {
                try await service.saveSteps(block.steps, from: blockStart, to: blockEnd)
                deliveredSteps += block.steps
                elapsed += block.interval
                blockStart = blockEnd
            } catch {
                let description = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                phase = .failed("Échec après \(deliveredSteps) pas : \(description)")
                message = "Échec après \(deliveredSteps) pas : \(description)"
                LogManager.shared.addErrorLog("Santé (\(Self.logMarker)) : \(description)")
                finishRun(cancelled: true, keepFailure: true)
                return
            }
        }
        finishRun(cancelled: Task.isCancelled)
    }

    private func finishRun(cancelled: Bool, keepFailure: Bool = false) {
        UIApplication.shared.isIdleTimerDisabled = false
        task = nil
        if keepFailure { return }
        if cancelled {
            let text = deliveredSteps > 0
                ? "Arrêté : \(deliveredSteps) pas ajoutés à Apple Santé."
                : "Arrêté : aucun pas ajouté."
            phase = .finished
            message = text
            LogManager.shared.addInfoLog("Santé (\(Self.logMarker)) : arrêt manuel après \(deliveredSteps) pas.")
        } else {
            phase = .finished
            message = "\(deliveredSteps) pas ajoutés à Apple Santé."
            LogManager.shared.addInfoLog("Santé (\(Self.logMarker)) : terminé — \(deliveredSteps) pas ajoutés.")
        }
    }
}
