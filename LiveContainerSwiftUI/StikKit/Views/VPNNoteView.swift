//
//  VPNNoteView.swift
//  Note's (StikKit)
//
//  Gestion du VPN de boucle locale Note's : statut, interrupteur, guide.
//  Le VPN rend l'appairage, le JIT et la simulation GPS autonomes (aucune
//  autre app requise). Solution de repli : profil Clash Mi (loopback).
//

import SwiftUI

struct VPNNoteView: View {
    @StateObject private var vpn = StikVPNManager.shared
    @State private var showFallback = false

    var body: some View {
        Form {
            Section(header: Text("VPN Note's"), footer: Text("Ce VPN local ne consomme aucune donnée : il relie uniquement Note's à ton propre appareil. Tu peux le laisser actif en permanence — le réglage « À la demande » le relance automatiquement.")) {
                HStack {
                    Label("Boucle locale", systemImage: vpn.status.systemImage)
                        .foregroundColor(vpn.status.color)
                    Spacer()
                    Text(vpn.status.label)
                        .foregroundColor(vpn.status.color)
                }

                Button {
                    vpn.toggle()
                } label: {
                    Label(
                        vpn.status == .connected || vpn.status == .connecting ? "Désactiver" : "Activer le VPN",
                        systemImage: vpn.status == .connected ? "stop.circle" : "play.circle"
                    )
                }
                .disabled(vpn.status == .connecting || vpn.status == .disconnecting)

                if let error = vpn.lastErrorMessage {
                    Text(error)
                        .font(.caption)
                        .foregroundColor(.red)
                }

                if vpn.entitlementBlocked {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Ton certificat de signature n'inclut pas le VPN intégré.")
                            .font(.footnote)
                        Button("Utiliser Clash Mi (repli)") { showFallback = true }
                            .font(.footnote)
                    }
                    .foregroundColor(.secondary)
                }
            }

            Section(header: Text("À quoi ça sert")) {
                Label("Appairage de l'appareil, sans ordinateur", systemImage: "personalhotspot")
                Label("Activation du JIT pour les apps", systemImage: "bolt.fill")
                Label("Simulation GPS et montage du disque développeur", systemImage: "location.circle.fill")
                Label("Fonctionne en mode avion", systemImage: "airplane")
            }

            Section(header: Text("Repli (aucun VPN intégré)")) {
                Button {
                    showFallback = true
                } label: {
                    Label("Profil de boucle pour Clash Mi", systemImage: "arrow.down.doc")
                }
            }
        }
        .navigationTitle("VPN Note's")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showFallback) {
            LoopbackVPNSetupView()
        }
        .onAppear {
            vpn.loadTunnelPreferences()
        }
    }
}
