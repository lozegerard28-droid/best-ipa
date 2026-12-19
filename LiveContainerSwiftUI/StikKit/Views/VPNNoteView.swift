//
//  VPNNoteView.swift
//  Note's (StikKit)
//
//  Boucle locale (10.7.0.1) : requise pour le JIT, le GPS et le disque
//  développeur — PAS pour l'appairage sur l'appareil. Note's ne peut pas
//  embarquer de VPN (entitlement packet-tunnel-provider réservé aux comptes
//  développeurs payants). Méthode actuelle : Clash Mi + loopback.yaml, comme
//  StikDebug 3.3+ et Husk.
//

import SwiftUI

struct VPNNoteView: View {
    @StateObject private var vpn = LocalDevVPNManager.shared
    @State private var showSetup = false

    var body: some View {
        Form {
            Section(header: Text("Méthode recommandée — Clash Mi"), footer: Text("Clash Mi (gratuite sur l'App Store) crée une boucle locale vers ton propre iPhone (10.7.0.1) avec le profil loopback.yaml. Aucune donnée ne quitte l'appareil. Le Wi-Fi doit être connecté pour l'activer ; une fois active, elle fonctionne aussi en mode avion.")) {
                Button {
                    showSetup = true
                } label: {
                    Label("Configurer avec Clash Mi (loopback.yaml)", systemImage: "arrow.down.app.fill")
                }
                HStack {
                    Label("Clash Mi", systemImage: "checkmark.shield.fill")
                        .foregroundColor(vpn.clashMiInstalled ? .green : .orange)
                    Spacer()
                    Text(vpn.clashMiInstalled ? "Installée" : "Absente")
                        .font(.caption)
                        .foregroundColor(vpn.clashMiInstalled ? .green : .orange)
                }
            }

            Section(header: Text("Comment l'utiliser")) {
                Label("1. Installe Clash Mi depuis l'App Store", systemImage: "1.circle")
                Label("2. Importe le profil loopback.yaml (bouton ci-dessus)", systemImage: "2.circle")
                Label("3. Dans Clash Mi, sélectionne loopback.yaml et active le VPN", systemImage: "3.circle")
                Label("4. Reviens dans Note's : c'est prêt pour le JIT", systemImage: "4.circle")
            }

            Section(header: Text("À quoi ça sert")) {
                Label("Activation du JIT pour les apps", systemImage: "bolt.fill")
                Label("Simulation GPS et disque développeur", systemImage: "location.circle.fill")
                Label("Fonctionne en mode avion une fois active", systemImage: "airplane")
                Label("Pas nécessaire pour l'appairage sur l'appareil (réseau local)", systemImage: "personalhotspot")
            }

            Section(header: Text("Autres apps (si déjà installées)")) {
                if vpn.appInstalled {
                    Button {
                        vpn.openAndEnable()
                    } label: {
                        Label("Activer LocalDevVPN et revenir", systemImage: "play.circle.fill")
                    }
                } else {
                    Text("LocalDevVPN a été retirée de l'App Store en décembre 2026 : si tu l'avais téléchargée, tu peux la réinstaller depuis tes achats. Clash Mi reste la méthode fiable.")
                        .font(.caption)
                        .foregroundColor(.secondary)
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
        .navigationTitle("Boucle locale")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showSetup) {
            LoopbackVPNSetupView()
        }
        .onAppear {
            vpn.refresh()
        }
    }
}
