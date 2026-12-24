//
//  AutomationMacrosView.swift
//  Note's (StikKit)
//
//  Écran « Séquences iCTRL » (2.10.0, enrichi 3.9.0) : liste des séquences
//  `notes.macro/1`, lancement / arrêt (N fois ou en boucle jusqu'à Stop),
//  édition JSON, duplication, export/import JSON (fichier ou texte), journal.
//  L'enregistrement des gestes se fait dans l'interface /remote, sur Safari
//  (sur l'iPhone) ou sur un ordinateur du même Wi-Fi : « ● Enregistrer »,
//  puis chaque action (toucher, appui long, glissement, saisie, app, lien…)
//  s'ajoute avec la pause écoulée depuis la précédente.
//

import Foundation
import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct AutomationMacrosView: View {
    @StateObject private var store = AutomationMacroStore.shared
    @StateObject private var runner = AutomationMacroRunner.shared
    @StateObject private var server = AutomationServer.shared
    @State private var draftText = ""
    @State private var editingName: String?
    @State private var showEditor = false
    @State private var showImport = false
    @State private var importText = ""
    @State private var showFileImporter = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            Section(header: Text("Enregistrer une séquence")) {
                Button {
                    openRemoteForRecording()
                } label: {
                    Label("Ouvrir /remote pour enregistrer", systemImage: "safari.fill")
                }
                .buttonStyle(.borderedProminent)
                Text("Le serveur local démarre tout seul. Dans /remote : « ● Enregistrer », fais ta séquence (pavé tactile : toucher, appui long, glissement ; texte ; app ; lien…), « ■ Arrêter », nomme, puis « ▶ Lancer la séquence ». Depuis un ordinateur du même Wi-Fi, utilise « Copier le lien PC » dans Contrôle à distance (iCTRL).")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section(
                header: Text("Exécution"),
                footer: Text("Une séquence enchaîne des étapes natives : « launch » (ouvrir une app par son identifiant), « wait » (attendre), « terminate » (fermer un processus), « screenshot » (capture) et « ictrl » (toucher, appui long, glissement, saisie, maison, lien…). « repeatCount » répète la séquence N fois ; « loop: true » la répète jusqu'à Stop ; « pauseBetweenLoops » ajoute une pause entre deux répétitions. Enregistre une séquence dans l'interface /remote (« ● Enregistrer ») : les pauses sont ajoutées automatiquement.")
            ) {
                if runner.isRunning {
                    HStack(spacing: 10) {
                        ProgressView()
                        VStack(alignment: .leading, spacing: 2) {
                            Text(runner.runningName ?? "Séquence")
                                .font(.subheadline.weight(.semibold))
                            Text(iterationText)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Button("Arrêter", role: .destructive) {
                            runner.stop()
                        }
                        .buttonStyle(.bordered)
                    }
                } else {
                    Text("Aucune séquence en cours.")
                        .foregroundColor(.secondary)
                }
                if !runner.log.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(runner.log.suffix(8)), id: \.self) { line in
                            Text(line)
                                .font(.caption.monospaced())
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        DiagnosticActionsRow(text: runner.log.joined(separator: "\n"), name: "journal-macro")
                    }
                }
            }

            Section(header: Text("Séquences")) {
                if store.macros.isEmpty {
                    Text("Aucune séquence enregistrée.")
                        .foregroundColor(.secondary)
                }
                ForEach(store.macros) { macro in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(macro.name)
                                    .font(.subheadline.weight(.semibold))
                                Text(macroSummary(macro))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            if runner.isRunning && runner.runningName == macro.name {
                                Button("Arrêter", role: .destructive) {
                                    runner.stop()
                                }
                                .buttonStyle(.bordered)
                            } else {
                                Button("Lancer") {
                                    start(macro)
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(runner.isRunning)
                            }
                        }
                        HStack(spacing: 16) {
                            Button("Modifier") { edit(macro) }
                            Button("Exporter") { export(macro) }
                            Button("Dupliquer") { duplicate(macro) }
                            Button("Copier le JSON") { copyJSON(macro) }
                            Button("Supprimer", role: .destructive) { store.delete(named: macro.name) }
                        }
                        .font(.caption)
                        .buttonStyle(.plain)
                        .foregroundColor(.accentColor)
                    }
                    .padding(.vertical, 2)
                }
                Button {
                    newMacro()
                } label: {
                    Label("Nouvelle séquence", systemImage: "plus.circle.fill")
                }
                Button {
                    importText = ""
                    showImport = true
                } label: {
                    Label("Importer un JSON", systemImage: "square.and.arrow.down")
                }
            }
        }
        .navigationTitle("Séquences iCTRL")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showEditor) {
            editorSheet
        }
        .sheet(isPresented: $showImport) {
            importSheet
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [UTType.json, .plainText]
        ) { result in
            switch result {
            case .success(let url): importFile(url)
            case .failure(let error): errorMessage = "Fichier illisible : \(error.localizedDescription)"
            }
        }
        .alert("Séquence invalide", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var iterationText: String {
        if let total = runner.totalIterations {
            return "Itération \(runner.iteration) / \(total)"
        }
        return "Itération \(runner.iteration) (en boucle)"
    }

    private var editorSheet: some View {
        NavigationView {
            VStack(alignment: .leading, spacing: 8) {
                Text("Format notes.macro/1 — actions : ictrl (method + params JSON texte : tap, long_press, drag, type, home, open_url…), launch (bundleId), wait (seconds), terminate (pid), screenshot. « repeatCount » : nombre de répétitions ; « loop: true » : en boucle jusqu'à Stop ; « pauseBetweenLoops » : pause entre répétitions (secondes).")
                    .font(.caption)
                    .foregroundColor(.secondary)
                TextEditor(text: $draftText)
                    .font(.system(.footnote, design: .monospaced))
                    .disableAutocorrection(true)
                    .autocapitalization(.none)
            }
            .padding(12)
            .navigationTitle(editingName == nil ? "Nouvelle séquence" : "Modifier")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") {
                        showEditor = false
                        editingName = nil
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") {
                        saveDraft()
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private var importSheet: some View {
        NavigationView {
            VStack(alignment: .leading, spacing: 10) {
                Text("Colle un JSON notes.macro/1 ou choisis un fichier .json exporté depuis Note's / /remote. Une séquence du même nom est remplacée.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Button {
                    showFileImporter = true
                } label: {
                    Label("Choisir un fichier .json…", systemImage: "folder")
                }
                .buttonStyle(.bordered)
                TextEditor(text: $importText)
                    .font(.system(.footnote, design: .monospaced))
                    .disableAutocorrection(true)
                    .autocapitalization(.none)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color(UIColor.separator), lineWidth: 0.5)
                    )
                Button {
                    importPasted()
                } label: {
                    Label("Importer le texte", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.borderedProminent)
                .disabled(importText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(14)
            .navigationTitle("Importer une séquence")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fermer") { showImport = false }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func macroSummary(_ macro: AutomationMacro) -> String {
        let repetition = macro.isLooping ? "en boucle jusqu'à Stop" : "×\(macro.effectiveRepeatCount)"
        let pause = macro.effectivePauseBetweenLoops > 0 ? " · pause \(secondsText(macro.effectivePauseBetweenLoops)) s" : ""
        let actions = macro.steps.map { describeStep($0) }.joined(separator: " → ")
        return "\(macro.steps.count) étape(s) · \(repetition)\(pause) · \(actions)"
    }

    private func describeStep(_ step: AutomationMacroStep) -> String {
        switch step.action {
        case "launch": return "ouvrir \(step.bundleId ?? "?")"
        case "terminate": return "fermer PID \(step.pid ?? 0)"
        case "wait": return "attendre \(secondsText(step.seconds ?? 0)) s"
        case "screenshot": return "capture"
        case "ictrl":
            let method = step.method ?? "?"
            if let raw = step.params, !raw.isEmpty,
               let data = raw.data(using: .utf8),
               let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                let x = valueText(object["x"])
                let y = valueText(object["y"])
                switch method {
                case "tap", "double_tap":
                    return "\(method == "tap" ? "toucher" : "double toucher") \(x)/\(y)"
                case "long_press":
                    return "appui long \(x)/\(y)"
                case "drag":
                    let fromX = valueText(object["from_x"])
                    let fromY = valueText(object["from_y"])
                    let toX = valueText(object["to_x"])
                    let toY = valueText(object["to_y"])
                    return "glisser \(fromX)/\(fromY) → \(toX)/\(toY)"
                case "type":
                    let text = object["text"] as? String ?? ""
                    let submit = (object["submit"] as? Bool) == true ? " + Entrée" : ""
                    return "écrire « \(text.prefix(24)) »\(submit)"
                case "home": return "maison"
                case "open_url": return "lien \(object["url"] as? String ?? "?")"
                default: return "iCTRL \(method)"
                }
            }
            return "iCTRL \(method)"
        default:
            return step.action
        }
    }

    private func secondsText(_ seconds: Double) -> String {
        let rounded = (seconds * 10).rounded() / 10
        if rounded == rounded.rounded() {
            return String(format: "%.0f", rounded)
        }
        return String(format: "%.1f", rounded)
    }

    private func valueText(_ value: Any?) -> String {
        if let number = value as? NSNumber { return number.stringValue }
        if let text = value as? String { return text }
        return "?"
    }

    private func start(_ macro: AutomationMacro) {
        do {
            try runner.run(macro)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func openRemoteForRecording() {
        server.start { ok in
            guard ok else {
                DispatchQueue.main.async {
                    errorMessage = server.lastError ?? "Le serveur local n'est pas en écoute."
                }
                return
            }
            if let url = URL(string: "http://127.0.0.1:\(server.port)/remote?token=\(server.token)") {
                DispatchQueue.main.async {
                    UIApplication.shared.open(url)
                }
            }
        }
    }

    private func edit(_ macro: AutomationMacro) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        draftText = (try? encoder.encode(macro)).flatMap { String(data: $0, encoding: .utf8) } ?? AutomationMacro.template
        editingName = macro.name
        showEditor = true
    }

    private func newMacro() {
        let existing = Set(store.snapshot().map { $0.name })
        var index = existing.count + 1
        var name = "Séquence \(index)"
        while existing.contains(name) {
            index += 1
            name = "Séquence \(index)"
        }
        draftText = AutomationMacro.template.replacingOccurrences(of: "\"Ma macro\"", with: "\"\(name)\"")
        editingName = nil
        showEditor = true
    }

    private func saveDraft() {
        guard let data = draftText.data(using: .utf8) else {
            errorMessage = "Texte illisible."
            return
        }
        do {
            let macro = try AutomationMacro.decodeImported(data)
            let saved = try store.save(macro)
            if let previous = editingName, previous != saved.name {
                store.delete(named: previous)
            }
            showEditor = false
            editingName = nil
        } catch {
            errorMessage = "JSON invalide : \(error.localizedDescription)"
        }
    }

    private func duplicate(_ macro: AutomationMacro) {
        let existing = Set(store.snapshot().map { $0.name })
        var copy = macro
        var base = "\(macro.name) (copie)"
        var name = base
        var index = 2
        while existing.contains(name) {
            name = "\(base) \(index)"
            index += 1
        }
        base = name
        copy.name = name
        do {
            _ = try store.save(copy)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func export(_ macro: AutomationMacro) {
        do {
            let data = try store.exportData(named: macro.name)
            let base = FileManager.default.temporaryDirectory.appendingPathComponent("NotesSequences", isDirectory: true)
            try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
            let safe = macro.name
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: ":", with: "_")
                .replacingOccurrences(of: "\\", with: "_")
            let url = base.appendingPathComponent(safe + ".json")
            try data.write(to: url, options: .atomic)
            stikPresentShareSheet(items: [url])
        } catch {
            errorMessage = "Export impossible : \(error.localizedDescription)"
        }
    }

    private func importPasted() {
        let trimmed = importText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8) else {
            errorMessage = "Texte illisible."
            return
        }
        do {
            _ = try store.importData(data)
            showImport = false
            importText = ""
        } catch {
            errorMessage = "JSON invalide : \(error.localizedDescription)"
        }
    }

    private func importFile(_ url: URL) {
        let didStart = url.startAccessingSecurityScopedResource()
        defer { if didStart { url.stopAccessingSecurityScopedResource() } }
        do {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if size > 1_000_000 {
                errorMessage = "Fichier trop grand (1 Mo maximum)."
                return
            }
            let data = try Data(contentsOf: url)
            _ = try store.importData(data)
            showImport = false
            importText = ""
        } catch {
            errorMessage = "Import impossible : \(error.localizedDescription)"
        }
    }

    private func copyJSON(_ macro: AutomationMacro) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let data = try? encoder.encode(macro), let text = String(data: data, encoding: .utf8) {
            UIPasteboard.general.string = text
        }
    }
}
