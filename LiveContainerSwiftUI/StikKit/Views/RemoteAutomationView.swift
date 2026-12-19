//
//  RemoteAutomationView.swift
//  Note's (StikKit)
//
//  Écran « Contrôle à distance (iCTRL) » de l'onglet Outils — 2.9.0 : sonde.
//

import SwiftUI

struct RemoteAutomationView: View {
    @StateObject private var probe = RemoteAutomationProbe.shared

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
            if probe.checks.isEmpty && !probe.isRunning {
                probe.run()
            }
        }
    }
}
