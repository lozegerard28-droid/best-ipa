//
//  AutomationMacrosView.swift
//  Note's (StikKit)
//
//  Écran « Macros iCTRL » (2.10.0) : liste, édition JSON (notes.macro/1),
//  lancement / arrêt, journal.
//

import SwiftUI
import UIKit

struct AutomationMacrosView: View {
    @StateObject private var store = AutomationMacroStore.shared
    @StateObject private var runner = AutomationMacroRunner.shared
    @State private var draftText = ""
    @State private var editingName: String?
    @State private var showEditor = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            Section(
                header: Text("Exécution"),
                footer: Text("Une macro enchaîne des étapes natives : « launch » (ouvrir une app par son identifiant), « wait » (attendre), « terminate » (fermer un processus), « screenshot » (capture d'écran). « loop: true » répète la macro jusqu'à Stop.")
            ) {
                if runner.isRunning {
                    HStack(spacing: 10) {
                        ProgressView()
                        VStack(alignment: .leading, spacing: 2) {
                            Text(runner.runningName ?? "Macro")
                                .font(.subheadline.weight(.semibold))
                            Text("Itération \(runner.iteration)")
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
                    Text("Aucune macro en cours.")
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

            Section(header: Text("Macros")) {
                if store.macros.isEmpty {
                    Text("Aucune macro enregistrée.")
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
                    Label("Nouvelle macro", systemImage: "plus.circle.fill")
                }
            }
        }
        .navigationTitle("Macros iCTRL")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showEditor) {
            editorSheet
        }
        .alert("Macro invalide", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var editorSheet: some View {
        NavigationView {
            VStack(alignment: .leading, spacing: 8) {
                Text("Format notes.macro/1 — actions : launch (bundleId), wait (seconds), terminate (pid), screenshot. « loop: true » répète jusqu'à Stop.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                TextEditor(text: $draftText)
                    .font(.system(.footnote, design: .monospaced))
                    .disableAutocorrection(true)
                    .autocapitalization(.none)
            }
            .padding(12)
            .navigationTitle(editingName == nil ? "Nouvelle macro" : "Modifier")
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

    private func macroSummary(_ macro: AutomationMacro) -> String {
        let repetition = macro.isLooping ? "en boucle jusqu'à Stop" : "×\(macro.effectiveRepeatCount)"
        let actions = macro.steps.map { $0.action }.joined(separator: " → ")
        return "\(macro.steps.count) étape(s) · \(repetition) · \(actions)"
    }

    private func start(_ macro: AutomationMacro) {
        do {
            try runner.run(macro)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func edit(_ macro: AutomationMacro) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        draftText = (try? encoder.encode(macro)).flatMap { String(data: $0, encoding: .utf8) } ?? AutomationMacro.template
        editingName = macro.name
        showEditor = true
    }

    private func newMacro() {
        let existing = Set(store.snapshot().map { $0.name })
        var index = existing.count + 1
        var name = "Macro \(index)"
        while existing.contains(name) {
            index += 1
            name = "Macro \(index)"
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
            let macro = try JSONDecoder().decode(AutomationMacro.self, from: data)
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

    private func copyJSON(_ macro: AutomationMacro) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(macro), let text = String(data: data, encoding: .utf8) {
            UIPasteboard.general.string = text
        }
    }
}
