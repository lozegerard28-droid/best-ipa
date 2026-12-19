//
//  JITScriptMode.swift
//  Note's (StikKit)
//
//  Réglage avancé « Mode de script JIT » (ruling médiateur R2) et dernière
//  ligne de diagnostic (chemin utilisé + détachement confirmé ou non).
//
//  Deux théories coexistent sur l'erreur « could not confirm that it detached » :
//  - Auto : StikDebug upstream — script seulement sur TXM et pour les apps qui
//    implémentent brk #0xf00d ; Note's = simple attacher/détacher.
//  - Forcer universal.js / legacy.js : envoie quand même le script sur TXM,
//    pour trancher sur appareil en un seul essai.
//

import Foundation

enum JITScriptMode: String, CaseIterable, Identifiable {
    case auto
    case forceUniversal
    case forceLegacy

    static let defaultsKey = "notes.jitScriptMode"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return "Auto (recommandé)"
        case .forceUniversal: return "Forcer universal.js"
        case .forceLegacy: return "Forcer legacy.js"
        }
    }

    var detail: String {
        switch self {
        case .auto:
            return "Suit StikDebug : un script n'est utilisé que pour les apps qui implémentent brk #0xf00d. Note's et les apps ordinaires utilisent un simple attacher/détacher."
        case .forceUniversal:
            return "Force universal.js sur iOS 26 TXM, même pour Note's. Sert à tester le détachement sur appareil."
        case .forceLegacy:
            return "Force legacy.js sur iOS 26 TXM, même pour Note's. Sert à tester le détachement sur appareil."
        }
    }

    static var current: JITScriptMode {
        let raw = UserDefaults.standard.string(forKey: defaultsKey) ?? ""
        return JITScriptMode(rawValue: raw) ?? .auto
    }
}

/// Mémorise et formate le dernier essai d'activation JIT : quel chemin a été
/// utilisé (script ou attacher/détacher) et si le détachement est confirmé.
enum JITDiagnostics {
    struct Entry {
        let path: String
        let detachConfirmed: Bool?
        let errorText: String?
        let date: Date
    }

    private static let pathKey = "notes.jitLastPath"
    private static let detachKey = "notes.jitLastDetach"
    private static let errorKey = "notes.jitLastError"
    private static let dateKey = "notes.jitLastDate"

    static func record(path: String, detachConfirmed: Bool?, error: Error? = nil) {
        let defaults = UserDefaults.standard
        defaults.set(path, forKey: pathKey)
        if let detachConfirmed {
            defaults.set(detachConfirmed, forKey: detachKey)
        } else {
            defaults.removeObject(forKey: detachKey)
        }
        // Le détail de l'échec (dont la réponse brute de debugserver) reste
        // visible après relance dans « Dernier essai JIT ».
        if let error {
            let text = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty {
                defaults.removeObject(forKey: errorKey)
            } else {
                defaults.set(String(text.prefix(320)), forKey: errorKey)
            }
        } else {
            defaults.removeObject(forKey: errorKey)
        }
        defaults.set(Date(), forKey: dateKey)
    }

    static var last: Entry? {
        let defaults = UserDefaults.standard
        guard let path = defaults.string(forKey: pathKey) else { return nil }
        let detach: Bool? = defaults.object(forKey: detachKey) == nil ? nil : defaults.bool(forKey: detachKey)
        let errorText = defaults.string(forKey: errorKey)
        let date = defaults.object(forKey: dateKey) as? Date ?? Date.distantPast
        return Entry(path: path, detachConfirmed: detach, errorText: errorText, date: date)
    }

    static func detachText(_ confirmed: Bool?, error: Error?) -> String {
        if let error {
            return "échec (\(error.localizedDescription))"
        }
        switch confirmed {
        case .some(true): return "détachement confirmé"
        case .some(false): return "détachement NON confirmé"
        case .none: return "détachement non testé"
        }
    }

    static func summary(_ outcome: JITExecution.Outcome) -> String {
        "\(outcome.scriptPath) · \(detachText(outcome.detachConfirmed, error: outcome.error))"
    }

    /// Ligne prête à afficher dans Outils › JIT (persiste après relance).
    /// En cas d'échec, inclut la réponse brute du débogueur pour le diagnostic.
    static var lastLine: String? {
        guard let entry = last else { return nil }
        let when = entry.date.formatted(date: .abbreviated, time: .shortened)
        let detail: String
        if let errorText = entry.errorText, !errorText.isEmpty {
            detail = "échec (\(errorText))"
        } else {
            detail = detachText(entry.detachConfirmed, error: nil)
        }
        return "Dernier essai JIT : \(entry.path) · \(detail) · \(when)"
    }
}
