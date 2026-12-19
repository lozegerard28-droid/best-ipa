//
//  JITScriptMode.swift
//  Note's (StikKit)
//
//  Réglage avancé « Mode de script JIT » (ruling médiateur R2), trace brute des
//  réponses de debugserver et ligne de diagnostic persistante (mediateur.md
//  §8(d) : chemin + Attach + Detach + CS_DEBUGGED avant/après + sonde + verdict).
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
            return "Suit StikDebug : un script n'est utilisé que pour les apps qui implémentent brk #0xf00d. Pour Note's sur TXM, universal.js sert le substrat self-JIT (région 256 Mio + auto-test d'exécution) ; les apps ordinaires utilisent un simple attacher/détacher."
        case .forceUniversal:
            return "Force universal.js sur iOS 26 TXM, même pour Note's (substrat self-JIT : région 256 Mio + auto-test). Sert à tester le détachement sur appareil."
        case .forceLegacy:
            return "Force legacy.js sur iOS 26 TXM, même pour Note's. Sert à tester le détachement sur appareil."
        }
    }

    static var current: JITScriptMode {
        let raw = UserDefaults.standard.string(forKey: defaultsKey) ?? ""
        return JITScriptMode(rawValue: raw) ?? .auto
    }
}

/// Trace thread-safe des réponses brutes de debugserver pour la session JIT en
/// cours : alimentée par JITEnableContext (attacher/détacher) et RunJSView (scripts).
final class JITResponseTrace: @unchecked Sendable {
    static let shared = JITResponseTrace()

    private let lock = NSLock()
    private var attachResponse: String?
    private var detachResponse: String?

    func reset() {
        lock.lock()
        attachResponse = nil
        detachResponse = nil
        lock.unlock()
    }

    func recordAttach(_ response: String?) {
        lock.lock()
        attachResponse = response
        lock.unlock()
    }

    func recordDetach(_ response: String?) {
        lock.lock()
        detachResponse = response
        lock.unlock()
    }

    func snapshot() -> (attach: String?, detach: String?) {
        lock.lock()
        defer { lock.unlock() }
        return (attachResponse, detachResponse)
    }
}

/// Mémorise et formate le dernier essai d'activation JIT (une seule ligne
/// persistante, lisible dans Outils › JIT même après relance).
enum JITDiagnostics {
    private static let pathKey = "notes.jitLastPath"
    private static let attachKey = "notes.jitLastAttachResponse"
    private static let detachKey = "notes.jitLastDetachResponse"
    private static let flagBeforeKey = "notes.jitLastFlagBefore"
    private static let flagAfterKey = "notes.jitLastFlagAfter"
    private static let probeKey = "notes.jitLastProbe"
    private static let verdictKey = "notes.jitLastVerdict"
    private static let substrateKey = "notes.jitLastSubstrate"
    private static let scriptTraceKey = "notes.jitLastScriptTrace"
    private static let errorKey = "notes.jitLastError"
    private static let dateKey = "notes.jitLastDate"
    /// Ancienne clé (versions précédentes : Bool « détachement confirmé »).
    private static let legacyDetachKey = "notes.jitLastDetach"

    /// Réponse brute lisible : « aucune » (nil), « <vide> » (chaîne vide), sinon
    /// la réponse tronquée (les stop-replies T11… peuvent être longs).
    static func responseText(_ value: String?) -> String {
        guard let value else { return "aucune" }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "<vide>" }
        return String(trimmed.prefix(160))
    }

    static func flagText(_ value: Bool?) -> String {
        switch value {
        case .some(true): return "oui"
        case .some(false): return "non"
        case .none: return "?"
        }
    }

    private static func probeText(_ value: Bool?) -> String {
        switch value {
        case .some(true): return "oui"
        case .some(false): return "non"
        case .none: return "non testée"
        }
    }

    private static func formatLine(path: String, attach: String?, detach: String?,
                                   flagBefore: Bool?, flagAfter: Bool?, probe: Bool?,
                                   substrate: String? = nil, scriptTrace: String? = nil,
                                   verdict: String) -> String {
        var line = "\(path) · attach=\(responseText(attach)) · detach=\(responseText(detach)) · CS_DEBUGGED \(flagText(flagBefore))→\(flagText(flagAfter)) · sonde=\(probeText(probe))"
        if let substrate, !substrate.isEmpty {
            line += " · substrat=\(substrate)"
        }
        if let scriptTrace, !scriptTrace.isEmpty {
            line += " · script=\(scriptTrace)"
        }
        return line + " · \(verdict)"
    }

    static func record(path: String, attachResponse: String?, detachResponse: String?,
                       flagBefore: Bool?, flagAfter: Bool?, probe: Bool?,
                       substrate: String? = nil, scriptTrace: String? = nil,
                       verdict: String, error: Error? = nil) {
        let defaults = UserDefaults.standard
        defaults.set(path, forKey: pathKey)

        func storeString(_ value: String?, _ key: String) {
            if let value {
                defaults.set(value, forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
        }
        func storeBool(_ value: Bool?, _ key: String) {
            if let value {
                defaults.set(value, forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
        }

        storeString(attachResponse, attachKey)
        storeString(detachResponse, detachKey)
        storeBool(flagBefore, flagBeforeKey)
        storeBool(flagAfter, flagAfterKey)
        storeBool(probe, probeKey)
        storeString(substrate, substrateKey)
        storeString(scriptTrace, scriptTraceKey)
        defaults.set(verdict, forKey: verdictKey)
        if let error {
            let text = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
            storeString(text.isEmpty ? nil : String(text.prefix(320)), errorKey)
        } else {
            defaults.removeObject(forKey: errorKey)
        }
        defaults.removeObject(forKey: legacyDetachKey)
        defaults.set(Date(), forKey: dateKey)
    }

    /// Ligne prête à afficher dans Outils › JIT (persiste après relance).
    static var lastLine: String? {
        let defaults = UserDefaults.standard
        guard let path = defaults.string(forKey: pathKey) else { return nil }
        let flagBefore: Bool? = defaults.object(forKey: flagBeforeKey) == nil ? nil : defaults.bool(forKey: flagBeforeKey)
        let flagAfter: Bool? = defaults.object(forKey: flagAfterKey) == nil ? nil : defaults.bool(forKey: flagAfterKey)
        let probe: Bool? = defaults.object(forKey: probeKey) == nil ? nil : defaults.bool(forKey: probeKey)
        let date = defaults.object(forKey: dateKey) as? Date ?? Date.distantPast
        var verdict = defaults.string(forKey: verdictKey) ?? legacyVerdict(defaults)
        if let errorText = defaults.string(forKey: errorKey), !errorText.isEmpty, !verdict.contains(errorText) {
            verdict += " — \(errorText)"
        }
        let when = date.formatted(date: .abbreviated, time: .shortened)
        let line = formatLine(path: path,
                              attach: defaults.string(forKey: attachKey),
                              detach: defaults.string(forKey: detachKey),
                              flagBefore: flagBefore, flagAfter: flagAfter, probe: probe,
                              substrate: defaults.string(forKey: substrateKey),
                              scriptTrace: defaults.string(forKey: scriptTraceKey),
                              verdict: verdict)
        return "Dernier essai JIT : \(line) · \(when)"
    }

    private static func legacyVerdict(_ defaults: UserDefaults) -> String {
        guard defaults.object(forKey: legacyDetachKey) != nil else {
            return "verdict inconnu (ancienne version)"
        }
        return defaults.bool(forKey: legacyDetachKey) ? "détachement confirmé" : "détachement non confirmé"
    }

    /// Résumé d'un essai (message dans Outils › JIT + journal).
    static func summary(_ outcome: JITExecution.Outcome) -> String {
        var line = formatLine(path: outcome.scriptPath,
                              attach: outcome.attachResponse, detach: outcome.detachResponse,
                              flagBefore: outcome.flagBefore, flagAfter: outcome.flagAfter,
                              probe: outcome.probeResult, substrate: outcome.substrate,
                              scriptTrace: outcome.scriptTrace,
                              verdict: outcome.verdict)
        if let error = outcome.error {
            line += " — \(error.localizedDescription)"
        }
        return line
    }
}
