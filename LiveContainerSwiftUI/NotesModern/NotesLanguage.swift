//
//  NotesLanguage.swift
//  In-app interface language (100 % local translations bundled in the app).
//

import SwiftUI
import UIKit

struct NotesLanguageOption: Identifiable, Hashable {
    let code: String
    let name: String
    var id: String { code }
}

enum NotesLanguageManager {
    static let overrideKey = "NotesAppLanguageOverride"

    static let options: [NotesLanguageOption] = [
        .init(code: "fr", name: "Français"),
        .init(code: "en", name: "English"),
        .init(code: "de", name: "Deutsch"),
        .init(code: "es", name: "Español"),
        .init(code: "it", name: "Italiano"),
        .init(code: "pt-BR", name: "Português (Brasil)"),
        .init(code: "pt-PT", name: "Português (Portugal)"),
        .init(code: "nl", name: "Nederlands"),
        .init(code: "ca", name: "Català"),
        .init(code: "sv", name: "Svenska"),
        .init(code: "da", name: "Dansk"),
        .init(code: "nb", name: "Norsk"),
        .init(code: "fi", name: "Suomi"),
        .init(code: "pl", name: "Polski"),
        .init(code: "cs", name: "Čeština"),
        .init(code: "sk", name: "Slovenčina"),
        .init(code: "hr", name: "Hrvatski"),
        .init(code: "ro", name: "Română"),
        .init(code: "hu", name: "Magyar"),
        .init(code: "el", name: "Ελληνικά"),
        .init(code: "tr", name: "Türkçe"),
        .init(code: "ru", name: "Русский"),
        .init(code: "uk", name: "Українська"),
        .init(code: "ar", name: "العربية"),
        .init(code: "he", name: "עברית"),
        .init(code: "hi", name: "हिन्दी"),
        .init(code: "th", name: "ไทย"),
        .init(code: "vi", name: "Tiếng Việt"),
        .init(code: "id", name: "Bahasa Indonesia"),
        .init(code: "ms", name: "Bahasa Melayu"),
        .init(code: "ja", name: "日本語"),
        .init(code: "ko", name: "한국어"),
        .init(code: "zh-Hans", name: "简体中文"),
        .init(code: "zh-Hant", name: "繁體中文")
    ]

    /// "" = follow the device language.
    static var current: String {
        UserDefaults.standard.string(forKey: overrideKey) ?? ""
    }

    static var currentDisplayName: String {
        let code = current
        if code.isEmpty { return NSLocalizedString("Automatique", comment: "") }
        return options.first(where: { $0.code == code })?.name ?? code
    }

    static func apply(_ code: String) {
        let d = UserDefaults.standard
        if code.isEmpty {
            d.removeObject(forKey: overrideKey)
            d.removeObject(forKey: "AppleLanguages")
        } else {
            d.set(code, forKey: overrideKey)
            d.set([code], forKey: "AppleLanguages")
        }
        d.synchronize()
    }
}

struct NotesLanguageListView: View {
    @State private var selected: String = NotesLanguageManager.current
    @State private var showRestart = false

    var body: some View {
        List {
            Section {
                row(code: "", name: NSLocalizedString("Automatique (langue de l'appareil)", comment: ""))
            }
            Section {
                ForEach(NotesLanguageManager.options) { option in
                    row(code: option.code, name: option.name)
                }
            } footer: {
                Text("Toutes les traductions sont intégrées à l'app : aucune connexion n'est nécessaire.")
            }
        }
        .listStyle(.insetGrouped)
        .notesGlassSettingsPage()
        .navigationTitle("Langue")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Redémarrer pour appliquer", isPresented: $showRestart) {
            Button("Plus tard", role: .cancel) {}
            Button("Fermer l'app") {
                UIControl().sendAction(#selector(NSXPCConnection.suspend), to: UIApplication.shared, for: nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { exit(0) }
            }
        } message: {
            Text("La nouvelle langue sera utilisée à la prochaine ouverture de l'app.")
        }
    }

    private func row(code: String, name: String) -> some View {
        Button {
            guard selected != code else { return }
            selected = code
            NotesLanguageManager.apply(code)
            showRestart = true
        } label: {
            HStack {
                Text(verbatim: name)
                    .foregroundColor(.primary)
                Spacer()
                if selected == code {
                    Image(systemName: "checkmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.accentColor)
                }
            }
        }
    }
}
