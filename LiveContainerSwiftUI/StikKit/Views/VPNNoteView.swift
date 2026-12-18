//
//  VPNNoteView.swift
//  Note's (StikKit)
//
//  Boucle locale via LocalDevVPN (app gratuite) : requise pour l'appairage,
//  le JIT et le GPS. Note's ne peut pas embarquer de VPN (entitlement
//  packet-tunnel-provider réservé aux comptes développeurs payants).
//

import SwiftUI

struct VPNNoteView: View {
    @StateObject private var vpn = LocalDevVPNManager.shared
    @State private var showFallback = false

    var body: some View {
        Form {
            Section(header: Text("Boucle locale"), footer: Text("LocalDevVPN relie uniquement Note's à ton propre appareil (10.7.0.1) : aucune donnée ne quitte l'iPhone. Le Wi-Fi doit être connecté pour l'activer ; une fois active, elle fonctionne aussi en mode avion.")) {
                HStack {
                    Label("LocalDevVPN", systemImage: "checkmark.shield.fill")
                        .foregroundColor(vpn.appInstalled ? .green : .orange)
                    Spacer()
                    Text(vpn.appInstalled ? "Installée" : "Absente")
                        .foregroundColor(vpn.appInstalled ? .green : .orange)
                }

                if vpn.appInstalled {
                    Button {
                        vpn.openAndEnable()
                    } label: {
                        Label("Activer et revenir dans Note's", systemImage: "play.circle.fill")
                    }
                    Button {
                        vpn.openApp()
                    } label: {
                        Label("Ouvrir LocalDevVPN", systemImage: "arrow.up.forward.app")
                    }
                } else {
                    Link(destination: vpn.appStoreURL) {
                        Label("Installer LocalDevVPN (App Store)", systemImage: "arrow.down.app")
                    }
                    Text("Elle était sur l'App Store avant décembre 2026 : si tu l'avais téléchargée, tu peux la récupérer dans Achats. Sinon, un compte développeur payant est requis pour la re-signer.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Section(header: Text("Comment l'utiliser")) {
                Label("1. Connecte le Wi-Fi", systemImage: "wifi")
                Label("2. Appuie sur « Activer et revenir »", systemImage: "1.circle")
                Label("3. Autorise la configuration VPN", systemImage: "checkmark.shield")
                Label("4. Revient dans Note's : c'est prêt", systemImage: "2.circle")
                Label("Laisse LocalDevVPN installée : elle tient en arrière-plan", systemImage: "app.badge")
            }

            Section(header: Text("À quoi ça sert")) {
                Label("Appairage de l'appareil, sans ordinateur", systemImage: "personalhotspot")
                Label("Activation du JIT pour les apps", systemImage: "bolt.fill")
                Label("Simulation GPS et disque développeur", systemImage: "location.circle.fill")
                Label("Fonctionne en mode avion une fois active", systemImage: "airplane")
            }

            Section(header: Text("Alternatives (repli)")) {
                Button {
                    showFallback = true
                } label: {
                    Label("Profil de boucle pour Clash Mi", systemImage: "arrow.down.doc")
                }
            }
        }
        .navigationTitle("Boucle locale")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showFallback) {
            LoopbackVPNSetupView()
        }
        .onAppear {
            vpn.refresh()
        }
    }
}
