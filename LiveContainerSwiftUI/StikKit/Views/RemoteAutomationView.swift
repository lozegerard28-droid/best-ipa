//
//  RemoteAutomationView.swift
//  Note's (StikKit)
//
//  Écran « Contrôle à distance (iCTRL) » de l'onglet Outils — sonde 2.9.0,
//  détection des variantes 2.9.1, état de la survie multi-instance 2.9.2.
//

import SwiftUI
import UIKit

struct RemoteAutomationView: View {
    @StateObject private var probe = RemoteAutomationProbe.shared
    @StateObject private var survie = SurvieCoordinator.shared
    @State private var detectedVariants: [String] = []

    var body: some View {
        List {
            Section(
                header: Text("Diagnostic du socle natif"),
                footer: Text("Le contrôle à distance de Note's (iCTRL) utilise les services natifs de l'appareil : arbre d'accessibilité, touchers HID, capture d'écran, presse-papiers, affichage et lancement d'apps. Ce diagnostic vérifie qu'ils sont présents et joignables depuis le tunnel de Note's. Aucune commande n'est envoyée à tes apps.")
            ) {
                Button {
                    probe.run()
                } label: {
                    HStack {
                        Label("Lancer le diagnostic", systemImage: "waveform.path.ecg")
                        if probe.isRunning {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(probe.isRunning)

                if !probe.summary.isEmpty {
                    Text(probe.summary)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section(
                header: Text("Note's installés"),
                footer: Text("Pour que le GPS simulé continue quand tu tues une app, Note's lance la même tâche sur tous les Note's installés (Note's, Note's 2, Note's 3) : si l'un s'arrête, les autres tiennent la session. Cette liste détecte les variantes présentes sur l'iPhone.")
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
            }

            Section(
                header: Text("Survie multi-instance"),
                footer: Text("Dès que tu démarres le GPS simulé (position tenue ou itinéraire), Note's partage la tâche avec les autres Note's installés. Chaque variante surveille la session : si celle qui pilote est tuée, une autre reprend au même endroit (même position, ou l'itinéraire depuis le dernier point atteint). Appuie sur « Arrêter » dans l'écran GPS pour tout arrêter.")
            ) {
                HStack {
                    Text("Variante courante")
                    Spacer()
                    Text(SurvieCoordinator.ownLabel)
                        .foregroundColor(.secondary)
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
            }

            if !probe.checks.isEmpty {
                Section(header: Text("Résultats")) {
                    ForEach(probe.checks) { check in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: check.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundColor(check.ok ? .green : .red)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(check.title)
                                    .font(.subheadline.weight(.semibold))
                                Text(check.detail)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Contrôle à distance")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            detectInstalledVariants()
            if probe.checks.isEmpty && !probe.isRunning {
                probe.run()
            }
        }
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
