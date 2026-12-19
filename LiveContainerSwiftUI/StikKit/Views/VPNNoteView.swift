//
//  VPNNoteView.swift
//  Note's (StikKit)
//
//  Boucle locale (10.7.0.1) : requise pour le JIT, le GPS et le disque
//  développeur — PAS pour l'appairage sur l'appareil. Note's ne peut pas
//  embarquer de VPN (entitlement packet-tunnel-provider réservé aux comptes
//  développeurs payants). Méthode principale : LocalDevVPN (spec, ruling R3) ;
//  solutions de repli : Clash Mi + loopback.yaml, puis sing-box.
//

import SwiftUI

struct VPNNoteView: View {
    @StateObject private var vpn = LocalDevVPNManager.shared
    @State private var showSetup = false

    var body: some View {
        Form {
            Section(header: Text("Méthode principale — LocalDevVPN"),
                    footer: Text("LocalDevVPN crée la boucle locale vers ton propre iPhone (10.7.0.1). Aucune donnée ne quitte l'appareil. Le Wi-Fi doit être connecté pour l'activer ; une fois active, elle fonctionne aussi en mode avion.")) {
                if vpn.appInstalled {
                    Button {
                        vpn.openAndEnable()
                    } label: {
                        Label("Activer LocalDevVPN et revenir", systemImage: "play.circle.fill")
                    }
                } else {
                    Button {
                        vpn.openAppStore()
                    } label: {
                        Label("Installer LocalDevVPN (App Store)", systemImage: "arrow.down.app.fill")
                    }
                }
                HStack {
                    Label("LocalDevVPN", systemImage: "checkmark.shield.fill")
                        .foregroundColor(vpn.appInstalled ? .green : .orange)
                    Spacer()
                    Text(vpn.appInstalled ? "Installée" : "Absente")
                        .font(.caption)
                        .foregroundColor(vpn.appInstalled ? .green : .orange)
                }
            }

            Section(header: Text("Comment l'utiliser")) {
                Label("1. Installe LocalDevVPN depuis l'App Store", systemImage: "1.circle")
                Label("2. Touche « Activer LocalDevVPN et revenir » ci-dessus", systemImage: "2.circle")
                Label("3. Active le VPN dans LocalDevVPN : Note's revient tout seul", systemImage: "3.circle")
                Label("4. C'est prêt pour le JIT, le GPS et les outils", systemImage: "4.circle")
            }

            Section(header: Text("Solution de repli — Clash Mi"),
                    footer: Text("Si tu utilises déjà Clash Mi : il crée la même boucle locale avec le profil loopback.yaml (même méthode que les outils de débogage récents). Aucune donnée ne quitte l'appareil.")) {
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

            Section(header: Text("À quoi ça sert")) {
                Label("Activation du JIT pour les apps", systemImage: "bolt.fill")
                Label("Simulation GPS et disque développeur", systemImage: "location.circle.fill")
                Label("Fonctionne en mode avion une fois active", systemImage: "airplane")
                Label("Pas nécessaire pour l'appairage sur l'appareil (réseau local)", systemImage: "personalhotspot")
            }

            Section(header: Text("Autres apps VPN compatibles")) {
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
