//
//  LCMultiLCManagementView.swift
//  LiveContainer
//
//  Created by s s on 2025/9/1.
//  Note's: download links for the other Note's copies + launch priority
//  of the installed copies for shared apps.
//

import Foundation
import SwiftUI
import UIKit

private let multiLCLaunchPriorityKey = "LCMultiLaunchPriority"

struct LaunchPriorityLC: Identifiable, Hashable {
    let scheme: String
    let displayName: String

    var id: String { scheme }
}

private let knownLiveContainers = [
    LaunchPriorityLC(scheme: "livecontainer", displayName: "Note's"),
    LaunchPriorityLC(scheme: "notes2", displayName: "Note's 2"),
    LaunchPriorityLC(scheme: "notes3", displayName: "Note's 3")
]

/// Télécharge l'IPA de la variante depuis la source actuelle (apps.json de la
/// source : `downloadURL` de l'entrée dont le bundle id correspond), dans les
/// données temporaires de Note's, puis ouvre la feuille de partage iOS — aucun
/// navigateur externe.
final class NotesCopyDownloader: NSObject, ObservableObject, URLSessionDownloadDelegate {
    @Published var isDownloading = false
    @Published var progress: Double?
    @Published var status: String?

    /// Sources à essayer dans l'ordre (apps.json publié par la distribution).
    private static let sources = [
        "https://anonymousdev-1.pages.dev/apps.json",
        "https://calcul-ette.pages.dev/apps.json"
    ]

    private var resolveSession: URLSession?
    private var downloadSession: URLSession?
    private var bundleIdentifier = ""
    private var displayName = "Note's"
    private var fileStem = "Notes"
    private var expectedFileName = "Notes.ipa"

    func start(bundleIdentifier: String, displayName: String, fileStem: String) {
        DispatchQueue.main.async {
            guard !self.isDownloading else { return }
            self.isDownloading = true
            self.progress = nil
            self.status = "Recherche du lien actuel dans la source…"
            self.bundleIdentifier = bundleIdentifier
            self.displayName = displayName
            self.fileStem = fileStem
            self.resolve(sourceIndex: 0)
        }
    }

    private func resolve(sourceIndex: Int) {
        guard sourceIndex < Self.sources.count, let url = URL(string: Self.sources[sourceIndex]) else {
            DispatchQueue.main.async { self.finish(error: "Lien introuvable dans la source (apps.json).") }
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: .ephemeral)
        resolveSession = session
        session.dataTask(with: request) { [weak self] data, _, _ in
            session.finishTasksAndInvalidate()
            guard let self else { return }
            if let data,
               let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
               let apps = object["apps"] as? [[String: Any]] {
                let wanted = self.bundleIdentifier.lowercased()
                if let entry = apps.first(where: { (($0["bundleIdentifier"] as? String) ?? "").lowercased() == wanted }),
                   let link = entry["downloadURL"] as? String,
                   let downloadURL = URL(string: link),
                   downloadURL.scheme?.lowercased() == "https" {
                    let version = (entry["version"] as? String) ?? ""
                    DispatchQueue.main.async {
                        self.status = version.isEmpty
                            ? "Téléchargement de \(self.displayName)…"
                            : "Téléchargement de \(self.displayName) \(version)…"
                        self.download(url: downloadURL, version: version)
                    }
                    return
                }
            }
            self.resolve(sourceIndex: sourceIndex + 1)
        }.resume()
    }

    private func download(url: URL, version: String) {
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        downloadSession = session
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        let safeVersion = version.replacingOccurrences(of: "/", with: "-")
        expectedFileName = safeVersion.isEmpty ? "\(fileStem).ipa" : "\(fileStem)-\(safeVersion).ipa"
        session.downloadTask(with: request).resume()
    }

    private func finish(error: String) {
        isDownloading = false
        progress = nil
        status = error
    }

    // MARK: URLSessionDownloadDelegate

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let fraction = min(1.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
        DispatchQueue.main.async { self.progress = fraction }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // Le fichier temporaire d'URLSession est supprimé au retour de cette
        // méthode : on le déplace tout de suite dans tmp/ de Note's.
        if let response = downloadTask.response as? HTTPURLResponse, !(200...299).contains(response.statusCode) {
            session.finishTasksAndInvalidate()
            DispatchQueue.main.async { self.finish(error: "Téléchargement impossible (HTTP \(response.statusCode)).") }
            return
        }
        let fileManager = FileManager.default
        let name = self.expectedFileName
        let destination = fileManager.temporaryDirectory.appendingPathComponent(name)
        do {
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.moveItem(at: location, to: destination)
            session.finishTasksAndInvalidate()
            DispatchQueue.main.async {
                self.isDownloading = false
                self.progress = nil
                self.status = "IPA prêt : \(name) (données temporaires de Note's)"
                stikPresentShareSheet(items: [destination])
            }
        } catch {
            session.finishTasksAndInvalidate()
            DispatchQueue.main.async {
                self.finish(error: "Écriture impossible dans les données temporaires : \(error.localizedDescription)")
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, (error as NSError).code != NSURLErrorCancelled else { return }
        session.finishTasksAndInvalidate()
        DispatchQueue.main.async {
            self.finish(error: "Téléchargement impossible : \(error.localizedDescription)")
        }
    }
}

struct NotesCopyDownloadButton : View {
    @State var detected: Bool
    @StateObject private var downloader = NotesCopyDownloader()
    let name: String
    let scheme: String
    let bundleIdentifier: String
    let fileStem: String

    init(name: String, scheme: String, bundleIdentifier: String, fileStem: String) {
        self._detected = State(initialValue: UIApplication.shared.canOpenURL(URL(string: "\(scheme)://")!))
        self.name = name
        self.scheme = scheme
        self.bundleIdentifier = bundleIdentifier
        self.fileStem = fileStem
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                downloader.start(bundleIdentifier: bundleIdentifier, displayName: name, fileStem: fileStem)
            } label: {
                HStack {
                    Text(name)
                    Spacer()
                    if downloader.isDownloading {
                        if let progress = downloader.progress {
                            Text("\(Int((progress * 100).rounded())) %")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        } else {
                            ProgressView()
                        }
                    } else if detected {
                        Text("✓")
                            .foregroundStyle(.green)
                    } else {
                        Text("↓")
                            .foregroundStyle(.gray)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(downloader.isDownloading)
            .accessibilityLabel("\(name) — télécharger l'IPA et partager")
            if let status = downloader.status {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear {
            detected = UIApplication.shared.canOpenURL(URL(string: "\(scheme)://")!)
        }
    }
}

struct LCMultiLCManagementView : View {
    @State var launchPriorityItems: [LaunchPriorityLC] = []

    var body: some View {
        Form {
            Section {
                NotesCopyDownloadButton(name: "Note's 2", scheme: "notes2",
                    bundleIdentifier: "com.anonymousdev-1.note-s2", fileStem: "Notes-2")
                NotesCopyDownloadButton(name: "Note's 3", scheme: "notes3",
                    bundleIdentifier: "com.anonymousdev-1.note-s3", fileStem: "Notes-3")
            } header: {
                Text("lc.settings.multiLCInstall".loc)
            }

            Section {
                ForEach(launchPriorityItems) { item in
                    Text(item.displayName)
                }
                .onMove { source, destination in
                    launchPriorityItems.move(fromOffsets: source, toOffset: destination)
                    saveLaunchPriority()
                }
            } header: {
                Text("lc.settings.multiLCLaunchPriority".loc)
            } footer: {
                Text("lc.settings.multiLCLaunchPriorityDesc".loc)
            }
        }
        .environment(\.editMode, .constant(.active))
        .onAppear {
            reloadLaunchPriorityItems()
        }
        .notesGlassSettingsPage()
        .navigationTitle("lc.settings.multiLC".loc)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func isInstalled(scheme: String) -> Bool {
        guard let url = URL(string: "\(scheme)://") else {
            return false
        }
        return UIApplication.shared.canOpenURL(url)
    }

    private func reloadLaunchPriorityItems() {
        let installedItems = knownLiveContainers.filter { isInstalled(scheme: $0.scheme) }
        let installedByScheme = Dictionary(uniqueKeysWithValues: installedItems.map { ($0.scheme, $0) })
        let installedSchemes = Set(installedItems.map(\.scheme))
        let savedSchemes = LCUtils.appGroupUserDefault.array(forKey: multiLCLaunchPriorityKey) as? [String] ?? []
        var orderedSchemes: [String] = []

        for rawScheme in savedSchemes {
            let scheme = rawScheme.lowercased()
            guard installedSchemes.contains(scheme), !orderedSchemes.contains(scheme) else {
                continue
            }
            orderedSchemes.append(scheme)
        }

        for item in installedItems {
            if !orderedSchemes.contains(item.scheme) {
                orderedSchemes.append(item.scheme)
            }
        }

        launchPriorityItems = orderedSchemes.compactMap { installedByScheme[$0] }
        saveLaunchPriority()
    }

    private func saveLaunchPriority() {
        LCUtils.appGroupUserDefault.set(launchPriorityItems.map(\.scheme), forKey: multiLCLaunchPriorityKey)
    }
}
