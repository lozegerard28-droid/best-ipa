//
//  StepSimulationView.swift
//  Note's (StikKit)
//
//  Outils › Ajouter des pas : saisie d'un nombre exact de pas à ajouter à
//  Apple Santé. Note's calcule une durée proportionnelle, répartit les pas
//  en petits blocs aléatoires à intervalles légèrement variables et les
//  enregistre directement via HealthKit (Note's comme source). Fonctionne
//  sans simulateur GPS.
//
//  Marqueur CI : notes.health.manual
//

import SwiftUI
import UIKit

struct StepSimulationView: View {
    @ObservedObject private var health = HealthStepService.shared
    @StateObject private var simulation = ManualStepSimulation()
    @State private var stepsText = ""
    @State private var authMessage: String?
    @FocusState private var fieldFocused: Bool

    private var parsedSteps: Int? {
        let digits = stepsText.filter { $0.isNumber }
        guard !digits.isEmpty, let value = Int(digits), value > 0 else { return nil }
        return value
    }

    private var hasTooManySteps: Bool {
        guard let value = parsedSteps else { return false }
        return value > 1_000_000
    }

    var body: some View {
        Form {
            inputSection
            healthSection
            actionSection
        }
        .navigationTitle("Ajouter des pas")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            health.refreshStatus()
        }
    }

    // MARK: - Sections

    private var inputSection: some View {
        Section(header: Text("Nombre de pas"),
                footer: Text("Note's calcule une durée proportionnelle au total demandé (≈ 110 pas/min) et ajoute les pas par petits blocs de taille aléatoire, à intervalles légèrement variables, répartis sur toute la durée. Chaque bloc est enregistré dans Apple Santé avec Note's comme source. Laisse Note's ouverte pendant l'opération : elle se déroule sans le simulateur GPS.")) {
            HStack {
                TextField("Nombre de pas", text: $stepsText)
                    .keyboardType(.numberPad)
                    .focused($fieldFocused)
                    .disabled(simulation.isActive)
                Text("pas")
                    .foregroundColor(.secondary)
            }
            if let steps = parsedSteps, !hasTooManySteps {
                HStack {
                    Text("Durée estimée")
                    Spacer()
                    Text(Self.formatDuration(ManualStepSimulation.plannedDuration(forSteps: steps)))
                        .foregroundColor(.secondary)
                        .monospacedDigit()
                }
                Text("≈ \(Int((Double(steps) / 60.0 * 4.0).rounded(.up))) blocs de pas aléatoires")
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else if hasTooManySteps {
                Text("Maximum : 1 000 000 pas.")
                    .font(.caption)
                    .foregroundColor(.red)
            }
        }
    }

    private var healthSection: some View {
        Section(header: Text("Apple Santé"),
                footer: Text("Les pas sont écrits directement dans Santé par Note's (aucun Raccourci, aucune saisie manuelle). Au premier usage, autorise Note's dans Réglages › Santé › Données de santé › Pas › Note's.")) {
            HStack {
                Text("Accès Santé")
                Spacer()
                Text(health.statusDescription)
                    .foregroundColor(health.canWriteNow ? .green : (health.isDenied ? .red : .secondary))
            }
            if !health.canWriteNow {
                Button {
                    Task {
                        let result = await health.requestAuthorization()
                        switch result {
                        case .success:
                            authMessage = nil
                        case .failure(let error):
                            authMessage = error.localizedDescription
                        }
                    }
                } label: {
                    Label("Autoriser l'accès à Santé", systemImage: "heart.text.square")
                }
            }
            if !health.isAvailable {
                Text("Apple Santé n'est pas disponible sur cet appareil.")
                    .font(.caption)
                    .foregroundColor(.orange)
            }
            if let authMessage {
                Text(authMessage)
                    .font(.caption)
                    .foregroundColor(.red)
            }
        }
    }

    @ViewBuilder
    private var actionSection: some View {
        if simulation.isActive {
            Section {
                if simulation.phase == .requesting {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Autorisation Apple Santé…")
                            .foregroundColor(.secondary)
                    }
                } else {
                    ProgressView(value: progressFraction)
                    HStack {
                        Text("\(simulation.deliveredSteps) / \(simulation.totalSteps) pas ajoutés")
                            .monospacedDigit()
                        Spacer()
                        Text("\(Int((progressFraction * 100).rounded())) %")
                            .foregroundColor(.secondary)
                            .monospacedDigit()
                    }
                    HStack {
                        Text("Temps restant")
                        Spacer()
                        Text(Self.formatDuration(simulation.remainingDuration))
                            .foregroundColor(.secondary)
                            .monospacedDigit()
                    }
                }
                Button(role: .destructive) {
                    simulation.stop()
                } label: {
                    Label("Arrêter", systemImage: "stop.fill")
                }
            } footer: {
                Text("Laisse Note's ouverte : l'écran reste allumé pendant l'ajout.")
            }
        } else {
            Section {
                Button {
                    guard let steps = parsedSteps, steps <= 1_000_000 else { return }
                    fieldFocused = false
                    simulation.start(steps: steps)
                } label: {
                    Label("Ajouter les pas", systemImage: "figure.walk")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .disabled(parsedSteps == nil || hasTooManySteps)

                if !simulation.message.isEmpty {
                    Text(simulation.message)
                        .font(.footnote)
                        .foregroundColor(messageIsError ? .red : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } footer: {
                Text("Sans simulation GPS. Arrêter l'opération conserve les pas déjà ajoutés.")
            }
        }
    }

    private var progressFraction: Double {
        guard simulation.totalSteps > 0 else { return 0 }
        return min(1, max(0, Double(simulation.deliveredSteps) / Double(simulation.totalSteps)))
    }

    private var messageIsError: Bool {
        switch simulation.phase {
        case .failed: return true
        default: return false
        }
    }

    static func formatDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        if total >= 3600 {
            let hours = total / 3600
            let minutes = (total % 3600) / 60
            return minutes > 0 ? "\(hours) h \(minutes) min" : "\(hours) h"
        }
        if total >= 60 {
            let minutes = total / 60
            let rest = total % 60
            return rest > 0 ? "\(minutes) min \(rest) s" : "\(minutes) min"
        }
        return "\(total) s"
    }
}
