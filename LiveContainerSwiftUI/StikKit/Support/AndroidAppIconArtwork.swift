//
//  AndroidAppIconArtwork.swift
//  Note's (StikKit)
//
//  Icône Android réutilisable (grille, liste Réglages, fiche) : vraie icône
//  extraite de l'APK si disponible, repli générique, badge « APK » en haut à
//  gauche dans l'icône.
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

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
            } else {
                LinearGradient(
                    colors: [Color(red: 0.16, green: 0.55, blue: 0.28), Color(red: 0.10, green: 0.38, blue: 0.20)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .frame(width: size, height: size)
                .overlay {
                    Image(systemName: "gamecontroller.fill")
                        .font(.system(size: size * 0.38))
                        .foregroundColor(.white.opacity(0.92))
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
