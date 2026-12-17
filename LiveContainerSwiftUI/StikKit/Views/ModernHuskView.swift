//
//  ModernHuskView.swift
//  Note's (StikKit — phase C : Husk)
//
//  ONGLET HUSK — gestion Android : bibliothèque APK/XAPK/APKM/APKS + OBB,
//  imports, téléchargements. Phase C branchera les moteurs (couche de
//  traduction, ART, QEMU) ; cette vue pose déjà l'import réel et la
//  bibliothèque persistante (une seule bibliothèque d'apps Note's).
//

import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct HuskLibraryEntry: Identifiable, Codable {
    var id: UUID
    var name: String
    var package: String
    var fileName: String
    var format: String       // apk / xapk / apkm / apks
    var addedAt: Date
    var hasOBB: Bool
}

final class HuskLibrary: ObservableObject {
    static let shared = HuskLibrary()

    @Published private(set) var entries: [HuskLibraryEntry] = []

    private let fileURL: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Husk", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("library.json")
    }()

    private init() {
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([HuskLibraryEntry].self, from: data) {
            entries = decoded
        }
    }

    var importDirectory: URL {
        fileURL.deletingLastPathComponent()
    }

    func add(entry: HuskLibraryEntry) {
        entries.insert(entry, at: 0)
        persist()
    }

    func remove(id: UUID) {
        entries.removeAll { $0.id == id }
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(entries) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

struct ModernHuskView: View {
    @StateObject private var library = HuskLibrary.shared
    @State private var showImporter = false
    @State private var status: String = ""

    var body: some View {
        NavigationView {
            List {
                Section(header: Text("Bibliothèque Android"), footer: Text("Formats pris en charge à l'import : .apk, .xapk, .apkm, .apks (+ OBB pour les jeux). Les moteurs (couche de traduction, Android émulé) arrivent avec la phase Husk.")) {
                    if library.entries.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Aucun titre importé", systemImage: "square.stack.3d.up.slash")
                                .foregroundColor(.secondary)
                            Text("Importe un APK pour commencer ta bibliothèque Android — elle vivra dans celle de Note's.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    } else {
                        ForEach(library.entries) { entry in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.name)
                                    .font(.headline)
                                Text("\(entry.package) · \(entry.format.uppercased())\(entry.hasOBB ? " · OBB" : "")")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                        .onDelete { offsets in
                            for i in offsets { library.remove(id: library.entries[i].id) }
                        }
                    }
                    Button {
                        showImporter = true
                    } label: {
                        Label("Importer un APK / XAPK / APKM / APKS", systemImage: "square.and.arrow.down.fill")
                    }
                    if !status.isEmpty {
                        Text(status).font(.caption).foregroundColor(.secondary)
                    }
                }

                Section(header: Text("Stockage des titres")) {
                    HStack {
                        Text("Dossier d'import")
                        Spacer()
                        Text("Documents/Husk/")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .navigationTitle("Husk")
        }
        .navigationViewStyle(.stack)
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.apkUTType, .xapkUTType, .apkmUTType, .apksUTType, .archive, .data],
            allowsMultipleSelection: true
        ) { result in
            handleImport(result)
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            status = "Import impossible : \(error.localizedDescription)"
        case .success(let urls):
            var imported = 0
            for url in urls {
                let accessing = url.startAccessingSecurityScopedResource()
                defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                let ext = url.pathExtension.lowercased()
                guard ["apk", "xapk", "apkm", "apks"].contains(ext) else { continue }
                let dest = library.importDirectory.appendingPathComponent(url.lastPathComponent)
                do {
                    if FileManager.default.fileExists(atPath: dest.path) {
                        try FileManager.default.removeItem(at: dest)
                    }
                    try FileManager.default.copyItem(at: url, to: dest)
                    let entry = HuskLibraryEntry(
                        id: UUID(),
                        name: url.deletingPathExtension().lastPathComponent,
                        package: "—",
                        fileName: url.lastPathComponent,
                        format: ext,
                        addedAt: Date(),
                        hasOBB: false
                    )
                    library.add(entry: entry)
                    imported += 1
                } catch {
                    status = "Copie impossible : \(error.localizedDescription)"
                }
            }
            if imported > 0 {
                status = "\(imported) titre(s) importé(s)."
                LogManager.shared.addInfoLog("Husk : \(imported) titre(s) importé(s) dans la bibliothèque.")
            }
        }
    }
}

extension UTType {
    static let apkUTType = UTType(filenameExtension: "apk") ?? .data
    static let xapkUTType = UTType(filenameExtension: "xapk") ?? .archive
    static let apkmUTType = UTType(filenameExtension: "apkm") ?? .archive
    static let apksUTType = UTType(filenameExtension: "apks") ?? .archive
}
