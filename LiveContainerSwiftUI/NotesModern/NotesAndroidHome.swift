//
//  NotesAndroidHome.swift
//  Note's
//
//  Titres Android dans la bibliothèque unifiée : icône réelle extraite de
//  l'APK (ou repli générique), badge « APK » en haut à gauche, fiche de détail,
//  moteur (téléchargé à la première exécution d'un titre).
//

import SwiftUI
import UIKit

// MARK: - Icône Android réutilisable (grille, liste Réglages, fiche)

struct AndroidAppIconArtwork: View {
    let entry: AndroidLibraryEntry
    let size: CGFloat

    @State private var image: UIImage?

    private var iconTaskID: String {
        "\(entry.id.uuidString)|\(entry.iconFileName ?? "")"
    }

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
            } else {
                LinearGradient(
                    colors: [Color(red: 0.16, green: 0.55, blue: 0.28), Color(red: 0.10, green: 0.38, blue: 0.20)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .frame(width: size, height: size)
                .overlay {
                    Image(systemName: "gamecontroller.fill")
                        .font(.system(size: size * 0.38))
                        .foregroundColor(.white.opacity(0.92))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.234, style: .continuous))
        // Badge APK — coin haut-gauche, DANS l'icône : toujours visible
        .overlay(alignment: .topLeading) {
            apkBadge
        }
        .task(id: iconTaskID) {
            loadIcon()
        }
    }

    private var apkBadge: some View {
        let fontSize: CGFloat = max(6.5, min(8.5, size * 0.115))
        return Text("APK")
            .font(.system(size: fontSize, weight: .heavy, design: .rounded))
            .foregroundColor(.white)
            .padding(.horizontal, max(3.5, size * 0.06))
            .padding(.vertical, 2)
            .background(Capsule().fill(Color(red: 0.18, green: 0.80, blue: 0.44)))
            .overlay(Capsule().stroke(Color.white.opacity(0.8), lineWidth: 0.7))
            .padding(max(2, size * 0.035))
            .shadow(color: .black.opacity(0.35), radius: 1.5, x: 0, y: 1)
    }

    private func loadIcon() {
        if let url = AndroidLibrary.shared.iconURL(for: entry),
           FileManager.default.fileExists(atPath: url.path),
           let loaded = UIImage(contentsOfFile: url.path) {
            image = loaded
        } else {
            image = nil
            AndroidLibrary.shared.ensureIcon(for: entry.id)
        }
    }
}

// MARK: - Cellule de la grille (look SpringBoard + badge APK)

struct AndroidAppIconCell: View {
    let entry: AndroidLibraryEntry
    let metrics: NotesHomeGridMetrics
    let onTap: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 6) {
            Button(action: onTap) {
                AndroidAppIconArtwork(entry: entry, size: metrics.iconSize)
                    .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.38 : 0.15), radius: 7, x: 0, y: 4)
            }
            .buttonStyle(.plain)

            if metrics.showLabels {
                Text(entry.name)
                    .font(.system(size: metrics.labelFontSize, weight: .medium, design: .rounded))
                    .foregroundColor(colorScheme == .dark ? .white : .primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(width: metrics.labelWidth)
            }
        }
    }
}

// MARK: - Fiche de détail

struct AndroidAppDetailSheet: View {
    let entry: AndroidLibraryEntry
    let onDelete: () -> Void
    @StateObject private var library = AndroidLibrary.shared
    @Environment(\.presentationMode) private var presentationMode
    @State private var showDeleteConfirm = false

    /// Live copy so the extracted icon/name appear without reopening the sheet.
    private var current: AndroidLibraryEntry {
        library.entries.first(where: { $0.id == entry.id }) ?? entry
    }

    private var fileURL: URL {
        library.importDirectory.appendingPathComponent(current.fileName)
    }

    private var fileSizeText: String {
        let size = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }

    var body: some View {
        NavigationView {
            Form {
                Section {
                    HStack(spacing: 14) {
                        AndroidAppIconArtwork(entry: current, size: 64)
                            .shadow(color: Color.black.opacity(0.15), radius: 5, x: 0, y: 3)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(current.name).font(.headline)
                            Text(current.format.uppercased() + (current.hasOBB ? " · OBB" : ""))
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }

                Section(header: Text("Informations"), footer: Text("Le moteur Android est téléchargé à la première exécution d'un titre (la couche d'exécution complète est en cours d'intégration).")) {
                    LabeledContentCompat("Fichier", value: current.fileName)
                    if current.package != "—" && !current.package.isEmpty {
                        LabeledContentCompat("Package", value: current.package)
                    }
                    LabeledContentCompat("Taille", value: fileSizeText)
                    LabeledContentCompat("Ajouté le", value: current.addedAt.formatted(date: .abbreviated, time: .shortened))
                }

                Section {
                    NavigationLink(destination: AndroidEngineView()) {
                        Label("Lancer", systemImage: "play.fill")
                    }
                    Button {
                        stikPresentShareSheet(items: [fileURL])
                    } label: {
                        Label("Partager le fichier", systemImage: "square.and.arrow.up")
                    }
                    Button(role: .destructive) {
                        showDeleteConfirm = true
                    } label: {
                        Label("Supprimer de la bibliothèque", systemImage: "trash")
                    }
                }
            }
            .navigationTitle("Android")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("OK") { presentationMode.wrappedValue.dismiss() }
                }
            }
            .alert("Supprimer ce titre ?", isPresented: $showDeleteConfirm) {
                Button("Supprimer", role: .destructive) {
                    try? FileManager.default.removeItem(at: fileURL)
                    onDelete()
                }
                Button("Annuler", role: .cancel) {}
            } message: {
                Text("Le fichier \(current.fileName) sera retiré de Note's.")
            }
        }
        .navigationViewStyle(.stack)
    }
}

@available(iOS, introduced: 15.0, deprecated: 16.0)
fileprivate struct LabeledContentCompat: View {
    let label: String
    let value: String

    init(_ label: String, value: String) {
        self.label = label
        self.value = value
    }

    var body: some View {
        HStack {
            Text(label)
            Spacer()
            Text(value)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }
}

// MARK: - Moteur Android (statut + téléchargement à la 1re exécution)

final class AndroidEngineManager: ObservableObject {
    static let shared = AndroidEngineManager()

    enum EngineState {
        case notDownloaded
        case downloading
        case downloaded
    }

    @Published private(set) var state: EngineState
    @Published private(set) var progress: Double = 0
    @Published private(set) var statusText: String = ""
    @Published var lastError: String?

    private var downloadTask: URLSessionDownloadTask?
    private static let engineAssetURL = URL(
        string: "https://api.github.com/repos/Leviidev/Husk/releases/assets/711925305"
    )!

    private static var engineFileURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Android", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("HuskEngine.ipa")
    }

    private init() {
        state = FileManager.default.fileExists(atPath: Self.engineFileURL.path) ? .downloaded : .notDownloaded
    }

    func startDownload() {
        guard state != .downloading else { return }
        state = .downloading
        progress = 0
        statusText = "Connexion…"
        lastError = nil

        var request = URLRequest(url: Self.engineAssetURL, timeoutInterval: 60)
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        let task = URLSession.shared.downloadTask(with: request) { [weak self] location, response, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let error {
                    self.state = .notDownloaded
                    self.lastError = error.localizedDescription
                    return
                }
                guard let location else {
                    self.state = .notDownloaded
                    self.lastError = "Réponse vide du serveur."
                    return
                }
                do {
                    if FileManager.default.fileExists(atPath: Self.engineFileURL.path) {
                        try FileManager.default.removeItem(at: Self.engineFileURL)
                    }
                    try FileManager.default.moveItem(at: location, to: Self.engineFileURL)
                    self.state = .downloaded
                    self.statusText = "Moteur téléchargé ✓"
                } catch {
                    self.state = .notDownloaded
                    self.lastError = error.localizedDescription
                }
            }
        }
        // progression
        let observation = task.progress.observe(\.fractionCompleted) { [weak self] p, _ in
            DispatchQueue.main.async {
                self?.progress = p.fractionCompleted
                self?.statusText = "Moteur : \(Int(p.fractionCompleted * 100)) %"
            }
        }
        engineObservation = observation
        downloadTask = task
        task.resume()
    }

    private var engineObservation: NSKeyValueObservation?

    func cancelDownload() {
        downloadTask?.cancel()
        state = FileManager.default.fileExists(atPath: Self.engineFileURL.path) ? .downloaded : .notDownloaded
        statusText = ""
    }

    func deleteEngine() {
        try? FileManager.default.removeItem(at: Self.engineFileURL)
        state = .notDownloaded
    }

    var engineSizeText: String {
        let size = (try? FileManager.default.attributesOfItem(atPath: Self.engineFileURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }
}

// MARK: - Vue moteur

struct AndroidEngineView: View {
    @StateObject private var engine = AndroidEngineManager.shared

    var body: some View {
        Form {
            Section(header: Text("Moteur Android"), footer: Text("Le moteur est le même que celui des émulateurs Android : noyau Linux + UEFI + ART, téléchargés une seule fois. La couche d'exécution des APK est en cours d'intégration — l'import et la bibliothèque sont déjà complets.")) {
                HStack {
                    Label("Paquet du moteur", systemImage: engine.state == .downloaded ? "checkmark.seal.fill" : "arrow.down.circle")
                        .foregroundColor(engine.state == .downloaded ? .green : .secondary)
                    Spacer()
                    Text(engine.state == .downloaded ? "Téléchargé (\(engine.engineSizeText))" : "Non téléchargé")
                        .foregroundColor(.secondary)
                }

                if engine.state == .downloading {
                    ProgressView(value: engine.progress)
                    Text(engine.statusText).font(.caption).foregroundColor(.secondary)
                    Button(role: .cancel) {
                        engine.cancelDownload()
                    } label: {
                        Label("Annuler le téléchargement", systemImage: "xmark.circle")
                    }
                } else if engine.state == .notDownloaded {
                    Button {
                        engine.startDownload()
                    } label: {
                        Label("Télécharger le moteur (~142 Mo)", systemImage: "arrow.down.circle.fill")
                    }
                } else {
                    Button(role: .destructive) {
                        engine.deleteEngine()
                    } label: {
                        Label("Supprimer le moteur", systemImage: "trash")
                    }
                }

                if let error = engine.lastError {
                    Text(error).font(.caption).foregroundColor(.red)
                }
            }

            Section(header: Text("Bibliothèque")) {
                Text("Tes titres Android portent le badge APK dans la bibliothèque (onglet Apps) et sont stockés dans Documents/Android.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        }
        .navigationTitle("Moteur Android")
        .navigationBarTitleDisplayMode(.inline)
    }
}
