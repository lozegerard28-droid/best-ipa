import Foundation
import SwiftUI

// MARK: - Méthode de lancement d'un titre Android (choix faite à l'installation)

/// Les deux façons de lancer un titre, inspirées de la bibliothèque Husk :
/// - `.apkEngine` : moteur complet (émulation Android) ;
/// - `.translationLayer` : le code 64-bit du titre tourne nativement, la couche
///   de traduction se substitue à Android autour de lui.
enum AndroidLaunchMethod: String, Codable, CaseIterable, Identifiable {
    case apkEngine
    case translationLayer

    var id: String { rawValue }

    var label: String {
        switch self {
        case .apkEngine: return "Moteur APK"
        case .translationLayer: return "Couche de traduction"
        }
    }

    var subtitle: String {
        switch self {
        case .apkEngine:
            return "Android complet démarré dans le moteur (plus lent au premier lancement, plus compatible)."
        case .translationLayer:
            return "Le titre démarre en quelques secondes, son code tourne nativement sur l'iPhone."
        }
    }

    var systemImage: String {
        switch self {
        case .apkEngine: return "cpu"
        case .translationLayer: return "bolt.horizontal.circle"
        }
    }
}

/// Stockage du choix, par titre (clé = nom de fichier importé, stable).
enum AndroidLaunchPreferences {
    static let changedNotification = Notification.Name("androidLaunchMethodChanged")

    private static func key(for fileName: String) -> String {
        "android.launchMethod.\(fileName)"
    }

    static func method(forFileName fileName: String) -> AndroidLaunchMethod? {
        guard let raw = UserDefaults.standard.string(forKey: key(for: fileName)) else { return nil }
        return AndroidLaunchMethod(rawValue: raw)
    }

    static func setMethod(_ method: AndroidLaunchMethod?, forFileName fileName: String) {
        let k = key(for: fileName)
        if let method {
            UserDefaults.standard.set(method.rawValue, forKey: k)
        } else {
            UserDefaults.standard.removeObject(forKey: k)
        }
        NotificationCenter.default.post(name: changedNotification, object: nil)
    }
}

// MARK: - Feuille de choix (présentée au premier lancement d'un titre)

struct AndroidLaunchMethodPicker: View {
    let entry: AndroidLibraryEntry
    let onChoose: (AndroidLaunchMethod) -> Void
    @Environment(\.presentationMode) private var presentationMode
    @State private var selected: AndroidLaunchMethod?

    var body: some View {
        NavigationView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    AndroidAppIconArtwork(entry: entry, size: 56)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.name).font(.headline)
                        Text("Comment lancer ce titre ?").font(.subheadline).foregroundColor(.secondary)
                    }
                }
                .padding(.top, 6)

                ForEach(AndroidLaunchMethod.allCases) { method in
                    Button {
                        selected = method
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: method.systemImage)
                                .font(.title3)
                                .frame(width: 30)
                                .foregroundColor(selected == method ? .blue : .secondary)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(method.label).font(.headline).foregroundColor(.primary)
                                Text(method.subtitle).font(.footnote).foregroundColor(.secondary)
                            }
                            Spacer()
                            Image(systemName: selected == method ? "checkmark.circle.fill" : "circle")
                                .foregroundColor(.blue)
                        }
                        .padding(14)
                        .background(
                            RoundedRectangle(cornerRadius: 14)
                                .fill(Color(.secondarySystemBackground))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14)
                                .stroke(selected == method ? Color.blue : Color.clear, lineWidth: 1.5)
                        )
                    }
                    .buttonStyle(.plain)
                }

                Text("Le choix est conservé : le prochain appui sur l'icône lance directement le titre avec la méthode choisie, et active le JIT si nécessaire.")
                    .font(.footnote)
                    .foregroundColor(.secondary)

                Spacer(minLength: 0)

                Button {
                    guard let method = selected else { return }
                    AndroidLaunchPreferences.setMethod(method, forFileName: entry.fileName)
                    presentationMode.wrappedValue.dismiss()
                    onChoose(method)
                } label: {
                    Text(selected == nil ? "Choisissez une méthode" : "Lancer avec « \(selected!.label) »")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(12)
                        .background(selected == nil ? Color(.tertiarySystemFill) : Color.blue)
                        .foregroundColor(selected == nil ? .secondary : .white)
                        .cornerRadius(12)
                }
                .disabled(selected == nil)
                .padding(.bottom, 8)
            }
            .padding(.horizontal, 18)
            .navigationTitle("Méthode de lancement")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Plus tard") { presentationMode.wrappedValue.dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}
