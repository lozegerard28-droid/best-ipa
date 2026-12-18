//
//  ScriptEditorView.swift
//  Note's (StikKit)
//
//  Remplacement autonome de l'éditeur de StikDebug (qui dépend du paquet SPM
//  CodeEditorView) : même nom et même init (scriptURL:) pour que ScriptListView
//  porté fonctionne sans dépendance supplémentaire. Coloration syntaxique :
//  phase ultérieure.
//

import SwiftUI
import UIKit

struct ScriptEditorView: View {
    let scriptURL: URL

    @State private var text: String = ""
    @State private var loaded = false
    @State private var savedFlash = false
    @Environment(\.presentationMode) private var presentationMode

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(scriptURL.lastPathComponent)
                    .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.head)
                Spacer()
                if savedFlash {
                    Label("Enregistré", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundColor(.green)
                        .transition(.opacity)
                }
                Button {
                    save()
                } label: {
                    Label("Enregistrer", systemImage: "square.and.arrow.down")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.borderless)
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(Color(UIColor.secondarySystemBackground))

            TextEditor(text: $text)
                .font(.system(size: 13, design: .monospaced))
                .autocapitalization(.none)
                .disableAutocorrection(true)
                .padding(6)
        }
        .navigationTitle("Script")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: load)
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        text = (try? String(contentsOf: scriptURL, encoding: .utf8)) ?? ""
    }

    private func save() {
        do {
            try text.write(to: scriptURL, atomically: true, encoding: .utf8)
            withAnimation(.easeOut(duration: 0.2)) { savedFlash = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                withAnimation { savedFlash = false }
            }
        } catch {
            LogManager.shared.addErrorLog("Écriture du script impossible : \(error.localizedDescription)")
        }
    }
}
