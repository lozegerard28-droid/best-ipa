//
//  AutomationMacros.swift
//  Note's (StikKit)
//
//  Séquences iCTRL (2.10.0) — format JSON `notes.macro/1`.
//  Une séquence enchaîne des étapes natives (lancer une app, l'attendre,
//  fermer un processus, prendre une capture) et des gestes iCTRL (toucher,
//  appui long, glissement, saisie, maison, lien…), répétées N fois ou en
//  boucle jusqu'à Stop. Stockage local : Application Support/NotesAutomation/macros.json.
//  3.9.0 : enregistrement dans /remote avec pauses automatiques, pause entre
//  répétitions (`pauseBetweenLoops`), import/export JSON.
//

import Combine
import Foundation
import UIKit

struct AutomationMacroStep: Codable, Equatable {
    var action: String
    var bundleId: String?
    var pid: UInt32?
    var seconds: Double?
    var comment: String?
    /// Étape « ictrl » (3.1.0) : méthode du moteur iCTRL (tap, drag, type, page_source, home…)…
    var method: String?
    /// …et ses paramètres, en JSON texte (ex. {"x":120,"y":400}).
    var params: String?
}

struct AutomationMacro: Codable, Identifiable, Equatable {
    static let currentFormat = "notes.macro/1"

    var format: String
    var name: String
    var repeatCount: Int?
    var loop: Bool?
    /// Pause entre deux répétitions (secondes) — enregistrée à l'arrêt de
    /// l'enregistrement dans /remote, modifiable dans l'éditeur.
    var pauseBetweenLoops: Double?
    var steps: [AutomationMacroStep]

    var id: String { name }
    var isLooping: Bool { loop == true }
    var effectiveRepeatCount: Int { max(1, repeatCount ?? 1) }
    var effectivePauseBetweenLoops: Double { max(0, min(3600, pauseBetweenLoops ?? 0)) }

    static let template = """
    {
      "format": "notes.macro/1",
      "name": "Ma macro",
      "repeatCount": 3,
      "loop": false,
      "pauseBetweenLoops": 0.5,
      "steps": [
        { "action": "ictrl", "method": "home", "params": "{}" },
        { "action": "ictrl", "method": "tap", "params": "{\\"x\\":200,\\"y\\":600}" },
        { "action": "wait", "seconds": 1 }
      ]
    }
    """

    func validated() throws -> AutomationMacro {
        guard format == Self.currentFormat else {
            throw AutomationMacroError.invalidFormat(format)
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw AutomationMacroError.emptyName }
        guard !steps.isEmpty else { throw AutomationMacroError.emptySteps }
        guard (repeatCount ?? 1) >= 1 || loop == true else {
            throw AutomationMacroError.badRepeat
        }
        if let pause = pauseBetweenLoops, (!pause.isFinite || pause < 0 || pause > 3600) {
            throw AutomationMacroError.invalidLoopPause
        }
        for (index, step) in steps.enumerated() {
            let position = index + 1
            switch step.action {
            case "launch":
                guard let bundleId = step.bundleId, !bundleId.isEmpty else {
                    throw AutomationMacroError.invalidStep(position, "bundleId manquant pour « launch »")
                }
            case "terminate":
                guard let pid = step.pid, pid > 0 else {
                    throw AutomationMacroError.invalidStep(position, "pid manquant pour « terminate »")
                }
            case "wait":
                guard let seconds = step.seconds, seconds >= 0, seconds <= 3600 else {
                    throw AutomationMacroError.invalidStep(position, "seconds doit être entre 0 et 3600")
                }
            case "screenshot":
                break
            case "ictrl":
                guard let method = step.method, !method.isEmpty else {
                    throw AutomationMacroError.invalidStep(position, "method manquant pour « ictrl » (ex. tap, drag, type, page_source)")
                }
                if let raw = step.params, !raw.isEmpty {
                    guard let data = raw.data(using: .utf8),
                          let object = try? JSONSerialization.jsonObject(with: data),
                          object is [String: Any] else {
                        throw AutomationMacroError.invalidStep(position, "params doit être un objet JSON texte (ex. {\"x\":120,\"y\":400})")
                    }
                }
            default:
                throw AutomationMacroError.unknownAction(position, step.action)
            }
        }
        var copy = self
        copy.name = trimmed
        return copy
    }

    /// Décode un JSON `notes.macro/1` importé (objet seul, BOM UTF-8 toléré)
    /// puis applique la validation complète.
    static func decodeImported(_ data: Data) throws -> AutomationMacro {
        var cleaned = data
        if cleaned.count >= 3, cleaned[cleaned.startIndex] == 0xEF,
           cleaned[cleaned.startIndex + 1] == 0xBB, cleaned[cleaned.startIndex + 2] == 0xBF {
            cleaned = Data(cleaned.dropFirst(3))
        }
        let macro = try JSONDecoder().decode(AutomationMacro.self, from: cleaned)
        return try macro.validated()
    }

    /// JSON lisible pour l'export (fichier .json, partage, copie).
    func exportJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}

enum AutomationMacroError: LocalizedError {
    case invalidFormat(String)
    case emptyName
    case emptySteps
    case badRepeat
    case invalidLoopPause
    case invalidStep(Int, String)
    case unknownAction(Int, String)
    case alreadyRunning
    case notFound(String)

    var errorDescription: String? {
        switch self {
        case .invalidFormat(let value):
            return "Format inconnu « \(value) » — attendu : \(AutomationMacro.currentFormat)."
        case .emptyName:
            return "La macro doit avoir un nom."
        case .emptySteps:
            return "La macro doit contenir au moins une étape."
        case .badRepeat:
            return "repeatCount doit être ≥ 1 (ou loop: true)."
        case .invalidLoopPause:
            return "pauseBetweenLoops doit être entre 0 et 3600 secondes."
        case .invalidStep(let position, let detail):
            return "Étape \(position) invalide : \(detail)."
        case .unknownAction(let position, let action):
            return "Étape \(position) : action inconnue « \(action) » (launch, terminate, wait, screenshot, ictrl)."
        case .alreadyRunning:
            return "Une macro est déjà en cours — arrête-la d'abord."
        case .notFound(let name):
            return "Macro « \(name) » introuvable."
        }
    }
}

final class AutomationMacroStore: ObservableObject {
    static let shared = AutomationMacroStore()

    @Published private(set) var macros: [AutomationMacro] = []

    private let lock = NSLock()
    private var storage: [AutomationMacro] = []
    private let fileURL: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NotesAutomation", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        fileURL = base.appendingPathComponent("macros.json")
        load()
    }

    func snapshot() -> [AutomationMacro] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func macro(named name: String) -> AutomationMacro? {
        snapshot().first { $0.name == name }
    }

    @discardableResult
    func save(_ macro: AutomationMacro) throws -> AutomationMacro {
        let valid = try macro.validated()
        lock.lock()
        if let index = storage.firstIndex(where: { $0.name == valid.name }) {
            storage[index] = valid
        } else {
            storage.append(valid)
        }
        let copy = storage
        lock.unlock()
        try persist(copy)
        publish(copy)
        return valid
    }

    func delete(named name: String) {
        lock.lock()
        storage.removeAll { $0.name == name }
        let copy = storage
        lock.unlock()
        try? persist(copy)
        publish(copy)
    }

    /// Importe un JSON `notes.macro/1` (même nom : remplace la macro existante).
    @discardableResult
    func importData(_ data: Data) throws -> AutomationMacro {
        let macro = try AutomationMacro.decodeImported(data)
        return try save(macro)
    }

    /// Exporte la macro en JSON lisible.
    func exportData(named name: String) throws -> Data {
        guard let macro = macro(named: name) else { throw AutomationMacroError.notFound(name) }
        return try macro.exportJSON()
    }

    private func persist(_ macros: [AutomationMacro]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(macros)
        try data.write(to: fileURL, options: .atomic)
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([AutomationMacro].self, from: data) else { return }
        lock.lock()
        storage = decoded
        lock.unlock()
        publish(decoded)
    }

    private func publish(_ copy: [AutomationMacro]) {
        if Thread.isMainThread {
            macros = copy
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.macros = copy
            }
        }
    }
}

final class AutomationMacroRunner: ObservableObject {
    static let shared = AutomationMacroRunner()

    @Published private(set) var isRunning = false
    @Published private(set) var runningName: String?
    @Published private(set) var iteration = 0
    /// Nombre total d'itérations ; nil quand la séquence tourne en boucle.
    @Published private(set) var totalIterations: Int?
    @Published private(set) var log: [String] = []

    private let queue = DispatchQueue(label: "com.notes.automation.runner", qos: .userInitiated)
    private let lock = NSLock()
    private var cancelRequested = false
    private var running = false
    private var currentName: String?
    private var currentIteration = 0
    private var currentTotal: Int?
    private var logLines: [String] = []

    private init() {}

    func run(_ macro: AutomationMacro) throws {
        let valid = try macro.validated()
        lock.lock()
        if running {
            lock.unlock()
            throw AutomationMacroError.alreadyRunning
        }
        cancelRequested = false
        running = true
        currentName = valid.name
        currentIteration = 0
        currentTotal = valid.isLooping ? nil : valid.effectiveRepeatCount
        logLines = []
        lock.unlock()
        append("Démarrage de « \(valid.name) »")
        publishState()
        queue.async { [weak self] in
            self?.execute(valid)
        }
    }

    func stop() {
        lock.lock()
        let wasRunning = running
        cancelRequested = true
        lock.unlock()
        if wasRunning {
            append("Arrêt demandé")
        }
    }

    private func isCancelled() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelRequested
    }

    func statusSnapshot() -> [String: Any] {
        lock.lock()
        defer { lock.unlock() }
        return [
            "running": running,
            "name": currentName ?? "",
            "iteration": currentIteration,
            "total": currentTotal ?? 0,
            "loop": currentTotal == nil,
            "log_tail": Array(logLines.suffix(20)),
        ]
    }

    private func execute(_ macro: AutomationMacro) {
        let engine = AutomationEngine.shared
        let total = macro.isLooping ? Int.max : macro.effectiveRepeatCount
        let pause = macro.effectivePauseBetweenLoops
        let repeatLabel = macro.isLooping ? "en boucle jusqu'à Stop" : "×\(macro.effectiveRepeatCount)"
        append("Séquence « \(macro.name) » : \(macro.steps.count) étape(s), \(repeatLabel)")
        if pause > 0 {
            append("Pause entre répétitions : \(secondsText(pause)) s")
        }
        var iteration = 0
        var stop = false
        var failureMessage: String?
        while iteration < total && !stop {
            if isCancelled() { break }
            iteration += 1
            lock.lock()
            currentIteration = iteration
            lock.unlock()
            publishState()
            let counterSuffix = macro.isLooping ? "" : "/\(macro.effectiveRepeatCount)"
            append("Itération \(iteration)\(counterSuffix)")
            for step in macro.steps {
                if isCancelled() {
                    stop = true
                    break
                }
                do {
                    switch step.action {
                    case "launch":
                        let bundleId = step.bundleId ?? ""
                        let pid = try engine.launchApp(bundleID: bundleId, killExisting: false)
                        append("Lancement \(bundleId) → PID \(pid)")
                    case "terminate":
                        let pid = step.pid ?? 0
                        try engine.terminateApp(pid: pid)
                        append("Arrêt du PID \(pid)")
                    case "wait":
                        waitInterruptible(step.seconds ?? 0)
                    case "screenshot":
                        let data = try engine.screenshotPNG()
                        append("Capture d'écran : \(data.count) octets")
                    case "ictrl":
                        // Toucher / glissement / saisie / arbre : exécutés par le moteur iCTRL.
                        let subMethod = step.method ?? ""
                        var subParams: [String: Any] = [:]
                        if let raw = step.params, !raw.isEmpty,
                           let data = raw.data(using: .utf8),
                           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                            subParams = object
                        }
                        let result = try ICTRLEngine.shared.call(method: subMethod, params: subParams)
                        append("iCTRL \(subMethod) → \(describeICTRLResult(result))")
                    default:
                        break
                    }
                } catch {
                    append("Erreur : \(error.localizedDescription)")
                    failureMessage = error.localizedDescription
                    stop = true
                    break
                }
            }
            // Pause entre deux répétitions (pas après la dernière d'un nombre fini).
            if pause > 0, !stop, !isCancelled(), iteration < total {
                append("Pause \(secondsText(pause)) s avant l'itération suivante")
                waitInterruptible(pause)
            }
        }
        let cancelled = isCancelled()
        lock.lock()
        running = false
        cancelRequested = false
        lock.unlock()
        if let failureMessage {
            append("Séquence arrêtée sur erreur : \(failureMessage)")
        } else if cancelled {
            append("Séquence arrêtée")
        } else {
            append("Séquence terminée")
        }
        publishState()
    }

    /// Résumé court d'un résultat iCTRL pour le journal de la macro.
    private func describeICTRLResult(_ result: Any) -> String {
        if let object = result as? [String: Any] {
            if let message = object["message"] as? String, !message.isEmpty { return message }
            if let source = object["source"] as? String { return "arbre d'accessibilité (\(source.count) caractères)" }
            if let count = object["total_returned"] as? NSNumber { return "\(count.intValue) élément(s)" }
        }
        return "ok"
    }

    private func secondsText(_ seconds: Double) -> String {
        let rounded = (seconds * 10).rounded() / 10
        if rounded == rounded.rounded() {
            return String(format: "%.0f", rounded)
        }
        return String(format: "%.1f", rounded)
    }

    private func waitInterruptible(_ seconds: Double) {
        var remaining = max(0, seconds)
        while remaining > 0 {
            if isCancelled() { return }
            let chunk = min(0.1, remaining)
            Thread.sleep(forTimeInterval: chunk)
            remaining -= chunk
        }
    }

    private func append(_ line: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let stamped = "[\(formatter.string(from: Date()))] \(line)"
        lock.lock()
        logLines.append(stamped)
        if logLines.count > 200 {
            logLines.removeFirst(logLines.count - 200)
        }
        let copy = logLines
        lock.unlock()
        DispatchQueue.main.async { [weak self] in
            self?.log = copy
        }
    }

    private func publishState() {
        lock.lock()
        let running = self.running
        let name = currentName
        let iteration = currentIteration
        let total = currentTotal
        lock.unlock()
        DispatchQueue.main.async { [weak self] in
            self?.isRunning = running
            self?.runningName = name
            self?.iteration = iteration
            self?.totalIterations = total
        }
    }
}
