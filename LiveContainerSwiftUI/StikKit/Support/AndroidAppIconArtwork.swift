//
//  AndroidAppIconArtwork.swift
//  Note's (StikKit)
//
//  Icône Android réutilisable (grille, liste Réglages, fiche) : vraie icône
//  extraite de l'APK (ic_launcher / adaptive icon / meilleure image du res/)
//  si disponible, sinon repli neutre avec l'initiale de l'app — jamais de
//  manette générique. Badge « APK » en haut à gauche dans l'icône.
//

import SwiftUI
import UIKit

struct AndroidAppIconArtwork: View {
    let entry: AndroidLibraryEntry
    let size: CGFloat

    @State private var image: UIImage?

    private var iconTaskID: String {
        "\(entry.id.uuidString)|\(entry.iconFileName ?? "")"
    }

    private var initial: String {
        let trimmed = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "A" }
        return String(first).uppercased()
    }

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
            } else {
                // Repli neutre pendant l'extraction (ou si l'APK n'a pas d'icône
                // lisible) : dégradé gris-bleu et initiale de l'app.
                LinearGradient(
                    colors: [
                        Color(red: 0.40, green: 0.46, blue: 0.56),
                        Color(red: 0.25, green: 0.30, blue: 0.39)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .frame(width: size, height: size)
                .overlay {
                    Text(initial)
                        .font(.system(size: size * 0.40, weight: .semibold, design: .rounded))
                        .foregroundColor(.white.opacity(0.95))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.234, style: .continuous))
        // Badge APK — coin haut-gauche, DANS l'icône : toujours visible
        .overlay(alignment: .topLeading) {
            apkBadge
        }
        .task(id: iconTaskID) {
            loadIcon()
        }
    }

    private var apkBadge: some View {
        let fontSize: CGFloat = max(6.5, min(8.5, size * 0.115))
        return Text("APK")
            .font(.system(size: fontSize, weight: .heavy, design: .rounded))
            .foregroundColor(.white)
            .padding(.horizontal, max(3.5, size * 0.06))
            .padding(.vertical, 2)
            .background(Capsule().fill(Color(red: 0.18, green: 0.80, blue: 0.44)))
            .overlay(Capsule().stroke(Color.white.opacity(0.8), lineWidth: 0.7))
            .padding(max(2, size * 0.035))
            .shadow(color: .black.opacity(0.35), radius: 1.5, x: 0, y: 1)
    }

    private func loadIcon() {
        if let url = AndroidLibrary.shared.iconURL(for: entry),
           FileManager.default.fileExists(atPath: url.path),
           let loaded = UIImage(contentsOfFile: url.path) {
            image = loaded
        } else {
            image = nil
            AndroidLibrary.shared.ensureIcon(for: entry.id)
        }
    }
}
