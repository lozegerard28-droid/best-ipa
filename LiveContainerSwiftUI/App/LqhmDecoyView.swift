//
//  LqhmDecoyView.swift
//  Note's — sidequest LQHM-X « leurre QHM »
//
//  Écran affiché par le leurre de Note's (gateState == .decoyNotes) : il lance tout de suite
//  la vraie app Quart d'Heure Maths (invitée, embarquée dans LqhmGuest.ipa). L'app QHM
//  prend ensuite le relais dans le même processus (LCBootstrap).
//

import SwiftUI
import UIKit

struct LqhmDecoyView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var erreur: String?

    var body: some View {
        ZStack {
            Color(UIColor.systemBackground)
                .ignoresSafeArea()

            if let erreur {
                VStack(spacing: 14) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 34, weight: .medium))
                        .foregroundColor(.secondary)
                    Text(erreur)
                        .font(.system(size: 14))
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                    Button("Réessayer") {
                        self.erreur = nil
                        LqhmHost.lancerLeurre { message in
                            self.erreur = message
                        }
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else {
                ProgressView()
                    .controlSize(.large)
            }
        }
        // iOS interdit de relancer une app depuis l'arrière-plan : le lancement a lieu
        // dès que le leurre est affiché et que l'app est au premier plan.
        .task(id: scenePhase) {
            guard scenePhase == .active, erreur == nil else { return }
            LqhmHost.lancerLeurre { message in
                erreur = message
            }
        }
    }
}
