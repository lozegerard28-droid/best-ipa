//
//  ModernAndroidView.swift
//  Note's (StikKit)
//
//  ONGLET ANDROID — bibliothèque Android intégrée à Note's : APK/XAPK/APKM/APKS
//  + OBB, import réel, stockage persistant, statut du moteur.
//

import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct AndroidLibraryEntry: Identifiable, Codable {
    var id: UUID
    var name: String
    var package: String
    var fileName: String
    var format: String       // apk / xapk / apkm / apks
    var addedAt: Date
    var hasOBB: Bool
    /// PNG file name inside Documents/Android/Icons, extracted from the APK.
    /// Optional so libraries saved by older versions still decode.
    var iconFileName: String? = nil
}

final class AndroidLibrary: ObservableObject {
    static let shared = AndroidLibrary()

    @Published private(set) var entries: [AndroidLibraryEntry] = []

    private let fileURL: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Android", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("library.json")
    }()

    private var iconJobs = Set<UUID>()
    private var iconFailures = Set<UUID>()

    private init() {
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([AndroidLibraryEntry].self, from: data) {
            entries = decoded
        }
        DispatchQueue.main.async { [weak self] in
            self?.prepareMissingIcons()
        }
    }

    var importDirectory: URL {
        fileURL.deletingLastPathComponent()
    }

    var iconsDirectory: URL {
        let dir = importDirectory.appendingPathComponent("Icons", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func iconURL(for entry: AndroidLibraryEntry) -> URL? {
        guard let name = entry.iconFileName, !name.isEmpty else { return nil }
        return iconsDirectory.appendingPathComponent(name)
    }

    func add(entry: AndroidLibraryEntry) {
        entries.insert(entry, at: 0)
        persist()
        prepareIconIfNeeded(for: entry.id)
    }

    func remove(id: UUID) {
        if let entry = entries.first(where: { $0.id == id }), let url = iconURL(for: entry) {
            try? FileManager.default.removeItem(at: url)
        }
        iconJobs.remove(id)
        iconFailures.remove(id)
        entries.removeAll { $0.id == id }
        persist()
    }

    /// Extracts the real icon (and label/package) when an entry has none yet.
    func ensureIcon(for id: UUID) {
        prepareIconIfNeeded(for: id)
    }

    private func prepareMissingIcons() {
        for entry in entries {
            prepareIconIfNeeded(for: entry.id)
        }
    }

    private func prepareIconIfNeeded(for id: UUID) {
        guard let entry = entries.first(where: { $0.id == id }) else { return }
        if let name = entry.iconFileName, !name.isEmpty,
           FileManager.default.fileExists(atPath: iconsDirectory.appendingPathComponent(name).path) {
            return
        }
        guard !iconJobs.contains(id), !iconFailures.contains(id) else { return }

        iconJobs.insert(id)
        let sourceURL = importDirectory.appendingPathComponent(entry.fileName)
        let format = entry.format
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let meta = AndroidIconExtractor.extract(for: sourceURL, format: format)
            DispatchQueue.main.async {
                guard let self else { return }
                self.iconJobs.remove(id)
                guard let index = self.entries.firstIndex(where: { $0.id == id }) else { return }

                if let label = meta?.label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
                    self.entries[index].name = label
                }
                if let package = meta?.packageName, !package.isEmpty {
                    self.entries[index].package = package
                }

                var wroteIcon = false
                if let png = meta?.iconPNG {
                    let name = id.uuidString + ".png"
                    let url = self.iconsDirectory.appendingPathComponent(name)
                    do {
                        try png.write(to: url, options: .atomic)
                        self.entries[index].iconFileName = name
                        wroteIcon = true
                    } catch {
                        LogManager.shared.addErrorLog("Android : impossible d'enregistrer l'icône de \(self.entries[index].name) — \(error.localizedDescription)")
                    }
                }
                if !wroteIcon {
                    self.entries[index].iconFileName = nil
                    self.iconFailures.insert(id)
                }
                self.persist()
            }
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(entries) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

struct ModernAndroidView: View {
    @StateObject private var library = AndroidLibrary.shared
    @State private var showImporter = false
    @State private var status: String = ""

    var body: some View {
        NavigationView {
            List {
                Section(header: Text("Bibliothèque Android"), footer: Text("Formats pris en charge à l'import : .apk, .xapk, .apkm, .apks (+ OBB pour les jeux). Le moteur Android est téléchargé à la première exécution d'un titre.")) {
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
                            HStack(spacing: 12) {
                                AndroidAppIconArtwork(entry: entry, size: 44)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(entry.name)
                                        .font(.headline)
                                    Text("\(entry.package) · \(entry.format.uppercased())\(entry.hasOBB ? " · OBB" : "")")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                        .onDelete { offsets in
                            let ids = offsets.map { library.entries[$0].id }
                            for id in ids { library.remove(id: id) }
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

                Section(header: Text("Stockage"), footer: Text("Le moteur Android est téléchargé automatiquement à la première exécution d'un titre.")) {
                    HStack {
                        Text("Dossier d'import")
                        Spacer()
                        Text("Documents/Android/")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .navigationTitle("Android")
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
                    let entry = AndroidLibraryEntry(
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
                LogManager.shared.addInfoLog("Android : \(imported) titre(s) importé(s) dans la bibliothèque.")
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
