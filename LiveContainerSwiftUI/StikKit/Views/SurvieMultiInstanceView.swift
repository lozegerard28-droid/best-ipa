//
//  SurvieMultiInstanceView.swift
//  Note's (StikKit)
//
//  Écran « Survie multi-instance » — entrée directe du menu de base de
//  l'onglet Outils (2.11.0 ; avant : caché dans Contrôle à distance).
//  Variante courante, registre partagé (App Group ou local), session en cours
//  (tâche, pilote, rôle, secours actifs), Note's installés.
//

import SwiftUI
import UIKit

struct SurvieMultiInstanceView: View {
    @StateObject private var survie = SurvieCoordinator.shared
    @State private var detectedVariants: [String] = []
    @State private var pairingReady = true

    var body: some View {
        List {
            Section(
                header: Text("Survie multi-instance"),
                footer: Text("Dès que tu démarres le GPS simulé (position tenue ou itinéraire), Note's partage la tâche avec les autres Note's installés par le relais local (127.0.0.1, port fixe par variante : aucun App Group nécessaire, les variantes n'ont pas besoin d'avoir été signées ensemble). Chaque variante surveille la session : si celle qui pilote est tuée, une autre reprend au même endroit (même position, ou l'itinéraire depuis le dernier point atteint). Appuie sur « Arrêter » dans l'écran GPS pour tout arrêter.")
            ) {
                HStack {
                    Text("Variante courante")
                    Spacer()
                    Text(SurvieCoordinator.ownLabel)
                        .foregroundColor(.secondary)
                }
                HStack(alignment: .top) {
                    Text("Registre partagé")
                    Spacer()
                    Text(survie.registryLabel)
                        .font(.caption)
                        .foregroundColor((survie.registryLabel.hasPrefix("App Group") || survie.registryLabel.hasPrefix("Relais")) ? .green : .orange)
                        .multilineTextAlignment(.trailing)
                }
                if survie.isSessionActive {
                    HStack {
                        Text("Tâche en cours")
                        Spacer()
                        Text(SurvieCoordinator.kindLabel(survie.activeKind ?? ""))
                            .foregroundColor(.secondary)
                    }
                    HStack {
                        Text("Pilote")
                        Spacer()
                        Text(SurvieCoordinator.variantLabel(survie.ownerVariant ?? "—"))
                            .foregroundColor(.secondary)
                    }
                    HStack {
                        Text("Rôle de cette app")
                        Spacer()
                        Text(survie.isExecutingTask ? "Reprise en cours" : (survie.isOwner ? "Propriétaire" : "Secours"))
                            .foregroundColor(.secondary)
                    }
                    if !survie.connectedPeers.isEmpty {
                        HStack(alignment: .top) {
                            Text("Secours actifs")
                            Spacer()
                            Text(survie.connectedPeers.joined(separator: ", "))
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                    if survie.isStandby && !survie.isOwner {
                        HStack {
                            Text("Dernier contact propriétaire")
                            Spacer()
                            Text(survie.lastContactAge >= 0 ? "il y a \(survie.lastContactAge) s" : "—")
                                .foregroundColor(.secondary)
                        }
                    }
                } else {
                    Text("Aucune session en cours.")
                        .foregroundColor(.secondary)
                }
                if !survie.lastEvent.isEmpty {
                    Text(survie.lastEvent)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                DiagnosticActionsRow(text: diagnosticText, name: "survie-multi-instance")
            }

            Section(
                header: Text("Note's installés"),
                footer: Text("Pour que la tâche continue quand tu tues une app, installe au moins deux variantes (Note's + Note's 2 par exemple) : la variante qui démarre la session réveille les autres automatiquement (Note's 2 puis Note's 3, si installés) et chacune revient ensuite toute seule sur Note's au bout de ~2,5 s. Le fichier d'appairage nécessaire à la reprise est importé depuis SideStore s'il est présent, sinon reçu de la variante qui pilote par le relais local (127.0.0.1, uniquement pendant une session active).")
            ) {
                if detectedVariants.isEmpty {
                    Text("Aucune variante détectée.")
                        .foregroundColor(.secondary)
                } else {
                    ForEach(detectedVariants, id: \.self) { name in
                        HStack {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(.green)
                            Text(name)
                        }
                    }
                }
                HStack {
                    Text("Fichier d'appairage")
                    Spacer()
                    Text(pairingReady ? "Présent" : "Absent")
                        .foregroundColor(pairingReady ? .green : .orange)
                }
            }
        }
        .navigationTitle("Survie multi-instance")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            detectInstalledVariants()
            pairingReady = survie.ensurePairingAvailable()
        }
    }

    private var diagnosticText: String {
        var lines: [String] = []
        lines.append("Note's — survie multi-instance")
        lines.append("Variante courante : \(SurvieCoordinator.ownLabel)")
        lines.append("Registre partagé : \(survie.registryLabel)")
        if survie.isSessionActive {
            lines.append("Tâche en cours : \(SurvieCoordinator.kindLabel(survie.activeKind ?? ""))")
            lines.append("Pilote : \(SurvieCoordinator.variantLabel(survie.ownerVariant ?? "—"))")
            lines.append("Rôle de cette app : \(survie.isExecutingTask ? "Reprise en cours" : (survie.isOwner ? "Propriétaire" : "Secours"))")
            if !survie.connectedPeers.isEmpty {
                lines.append("Secours actifs : \(survie.connectedPeers.joined(separator: ", "))")
            }
            if survie.isStandby && !survie.isOwner {
                lines.append("Dernier contact propriétaire : \(survie.lastContactAge >= 0 ? "il y a \(survie.lastContactAge) s" : "aucun")")
            }
        } else {
            lines.append("Session : aucune")
        }
        if !survie.lastEvent.isEmpty { lines.append("Dernier événement : \(survie.lastEvent)") }
        lines.append("Note's installés : \(detectedVariants.isEmpty ? "aucun détecté" : detectedVariants.joined(separator: ", "))")
        lines.append("Fichier d'appairage : \(pairingReady ? "présent" : "absent")")
        return lines.joined(separator: "\n")
    }

    private func detectInstalledVariants() {
        let candidates: [(name: String, scheme: String)] = [
            ("Note's", "livecontainer"),
            ("Note's 2", "notes2"),
            ("Note's 3", "notes3")
        ]
        var found: [String] = []
        for candidate in candidates {
            if let url = URL(string: candidate.scheme + "://"), UIApplication.shared.canOpenURL(url) {
                found.append(candidate.name)
            }
        }
        detectedVariants = found
    }
}
