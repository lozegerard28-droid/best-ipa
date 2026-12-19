//
//  NotesAndroidHome.swift
//  Note's
//
//  Cellule Android de la grille d'accueil : icône réelle extraite de l'APK
//  (ou repli neutre), badge « APK » en haut à gauche. Un appui lance
//  directement l'app avec la méthode choisie ; un appui long ouvre la fiche
//  (méthode de lancement, infos, suppression).
//

import SwiftUI
import UIKit

// AndroidAppIconArtwork, AndroidAppDetailSheet et AndroidLaunchView vivent
// dans StikKit (partagés avec Réglages › Android).

// MARK: - Cellule de la grille (look SpringBoard + badge APK)

struct AndroidAppIconCell: View {
    let entry: AndroidLibraryEntry
    let metrics: NotesHomeGridMetrics
    let onTap: () -> Void
    let onInfo: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 6) {
            Button(action: onTap) {
                AndroidAppIconArtwork(entry: entry, size: metrics.iconSize)
                    .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.38 : 0.15), radius: 7, x: 0, y: 4)
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button(action: onTap) {
                    Label(AndroidEngineFeature.isRuntimeChoiceEnabled ? "Lancer (\(entry.runtime.shortName))" : "Lancer",
                          systemImage: "play.fill")
                }
                Button(action: onInfo) {
                    Label(AndroidEngineFeature.isRuntimeChoiceEnabled ? "Infos et méthode de lancement" : "Infos",
                          systemImage: "info.circle")
                }
            }

            if metrics.showLabels {
                Text(entry.name)
                    .font(.system(size: metrics.labelFontSize, weight: .medium, design: .rounded))
                    .foregroundColor(colorScheme == .dark ? .white : .primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(width: metrics.labelWidth)
            }
        }
    }
}
