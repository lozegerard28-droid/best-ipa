//
//  NotesAppIconPicker.swift
//  LiveContainerSwiftUI
//
//  Lets the user choose the app icon among the built-in alternates
//  (hat colors). Uses the iOS alternate-icon API — iOS shows its own
//  confirmation dialog when the icon changes.
//

import SwiftUI
import UIKit

struct NotesAppIconPickerSection: View {
    private struct IconOption: Identifiable {
        let id: String?          // nil = default (orange) icon
        let name: String
        let color: Color
    }

    private let options: [IconOption] = [
        IconOption(id: nil, name: "Orange (défaut)", color: Color(red: 0.97, green: 0.58, blue: 0.02)),
        IconOption(id: "AppIconRed", name: "Rouge", color: Color(red: 0.90, green: 0.12, blue: 0.05)),
        IconOption(id: "AppIconBlue", name: "Bleu", color: Color(red: 0.05, green: 0.38, blue: 0.92)),
        IconOption(id: "AppIconGreen", name: "Vert", color: Color(red: 0.10, green: 0.72, blue: 0.24)),
        IconOption(id: "AppIconPurple", name: "Violet", color: Color(red: 0.58, green: 0.21, blue: 0.85)),
        IconOption(id: "AppIconPink", name: "Rose", color: Color(red: 0.94, green: 0.25, blue: 0.55)),
        IconOption(id: "AppIconBlack", name: "Noir", color: Color(red: 0.13, green: 0.13, blue: 0.13)),
    ]

    @State private var currentIcon: String? = UIApplication.shared.alternateIconName
    @State private var errorShow = false
    @State private var errorMessage = ""

    var body: some View {
        Section {
            Picker("Icône de l'app", selection: Binding(
                get: { currentIcon ?? "__default__" },
                set: { newValue in
                    let target: String? = (newValue == "__default__") ? nil : newValue
                    changeIcon(to: target)
                }
            )) {
                ForEach(options) { option in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(option.color)
                            .frame(width: 14, height: 14)
                        Text(option.name)
                    }
                    // The tag MUST be on the row's root view, otherwise the
                    // Picker treats the row as decoration and taps do nothing.
                    .tag(option.id ?? "__default__")
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } header: {
            Text("Icône de l'app")
        } footer: {
            Text("Choisis la couleur du chapeau. iOS affiche une confirmation au changement, et l'icône du springboard se met à jour tout de suite.")
        }
        .alert("Erreur", isPresented: $errorShow) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Le changement d'icône a échoué : \(errorMessage)")
        }
    }

    private func changeIcon(to target: String?) {
        guard UIApplication.shared.alternateIconName != target else { return }
        UIApplication.shared.setAlternateIconName(target) { error in
            DispatchQueue.main.async {
                if error == nil {
                    currentIcon = target
                } else {
                    errorMessage = (error?.localizedDescription ?? "erreur inconnue") + " (icône: \(target ?? "défaut"))"
                    errorShow = true
                }
            }
        }
    }
}
