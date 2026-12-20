//
//  DiagnosticExport.swift
//  Note's (StikKit)
//
//  Copier / exporter un journal ou un diagnostic, partout dans Note's :
//  - « Copier » met le texte dans le presse-papiers ;
//  - « Exporter » écrit un fichier .txt daté dans le dossier temporaire et
//    ouvre la feuille de partage (Fichiers, AirDrop, Mail…).
//  Même rangée de boutons sur tous les écrans (Console, mode runner, journal
//  Android, JIT, JIT-Less, journal des tentatives, macros, erreurs…).
//

import SwiftUI
import UIKit

enum DiagnosticExport {
    /// Copie le texte brut dans le presse-papiers.
    static func copy(_ text: String) {
        UIPasteboard.general.string = text
    }

    /// Texte complet prêt à exporter : en-tête daté + contenu.
    static func exportText(_ text: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let header = "Note's — journal / diagnostic · \(formatter.string(from: Date()))\n\n"
        return header + text.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    /// Écrit le texte dans un fichier .txt daté puis ouvre la feuille de partage.
    @MainActor
    static func share(_ text: String, name: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        let safeName = name
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: "-")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Diagnostics", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("Notes-\(safeName.isEmpty ? "diagnostic" : safeName)-\(stamp).txt")
        let content = exportText(trimmed)
        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
            stikPresentShareSheet(items: [url])
        } catch {
            stikPresentShareSheet(items: [content])
        }
    }
}

/// Rangée « Copier » / « Exporter » à placer sous un journal ou un diagnostic.
struct DiagnosticActionsRow: View {
    let text: String
    let name: String
    var disabled: Bool = false
    @State private var copied = false
    @State private var copyResetTask: Task<Void, Never>?

    private var isEmpty: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                DiagnosticExport.copy(text)
                copied = true
                copyResetTask?.cancel()
                copyResetTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    guard !Task.isCancelled else { return }
                    copied = false
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    Text(copied ? "Copié" : "Copier")
                }
            }
            .accessibilityLabel(copied ? "Diagnostic copié" : "Copier le diagnostic")

            Button {
                DiagnosticExport.share(text, name: name)
            } label: {
                Label("Exporter", systemImage: "square.and.arrow.up")
            }
            .accessibilityLabel("Exporter le diagnostic")
        }
        .font(.caption.weight(.semibold))
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(disabled || isEmpty)
    }
}
