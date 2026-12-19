//
//  LCDownloadView.swift
//  LiveContainerSwiftUI
//
//  Téléchargement des IPA (sources, liens, mises à jour) : moteur Prism
//  (multi-connexions, vol de travail, reprise après interruption et
//  vérification de taille) — voir StikKit/Support/PrismDownloader.swift.
//

import SwiftUI

public final class DownloadHelper : ObservableObject {
    @Published var downloadProgress : Float = 0.0
    @Published var downloadedSize : Int64 = 0
    @Published var totalSize : Int64 = 0
    @Published var isDownloading = false
    @Published var cancelled = false
    private var prismTask: Task<PrismDownloadResult, Error>?

    func download(url: URL, to: URL) async throws {
        await MainActor.run {
            cancelled = false
            downloadProgress = 0.0
            downloadedSize = 0
            totalSize = 0
            isDownloading = true
        }

        let task = Task {
            try await PrismDownloader.shared.download(
                url: url,
                to: to,
                maxConnections: 6,
                overwrite: true
            ) { [weak self] progress in
                guard let self else { return }
                let received = progress.bytesReceived
                let total = progress.totalBytes
                let fraction = Float(progress.fraction)
                Task { @MainActor in
                    guard !self.cancelled else { return }
                    self.downloadedSize = received
                    self.totalSize = total
                    self.downloadProgress = fraction
                }
            }
        }
        prismTask = task

        do {
            let result = try await task.value
            await MainActor.run {
                self.downloadedSize = result.bytes
                self.totalSize = result.bytes
                self.downloadProgress = 1.0
                self.isDownloading = false
                self.prismTask = nil
            }
        } catch {
            let wasCancelled = await MainActor.run { () -> Bool in
                self.isDownloading = false
                self.prismTask = nil
                return self.cancelled || error is CancellationError
            }
            if wasCancelled { return }
            throw error
        }
    }

    func cancel() {
        cancelled = true
        prismTask?.cancel()
        isDownloading = false
    }
}

struct DownloadAlert : View {
    @StateObject var helper : DownloadHelper
    var body: some View {
        Color.black.opacity(0.2) // Semi-transparent grey background
            .edgesIgnoringSafeArea(.all) // Covers entire screen

        VStack {
            Text("lc.download.downloading".loc)
                .font(.headline)
                .padding(.top)

            ProgressView(value: helper.downloadProgress, total: 1)
                .padding()

            Text("\(formatBytes(helper.downloadedSize)) / \(formatBytes(helper.totalSize))")
                .font(.subheadline)
                .padding(.bottom)

            Button(action: cancelDownload) {
                Text("lc.common.cancel".loc)
                    .foregroundColor(.red)
                    .padding(.bottom)
            }
        }
        .frame(width: 300)
        .background(Color(UIColor.secondarySystemBackground))
        .cornerRadius(12)
        .shadow(radius: 10)
        .padding()
    }

    private func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB] // Allow KB, MB, and GB
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    func cancelDownload() {
        helper.cancel()
    }
}

public struct DownloadAlertModifier: ViewModifier {
    @ObservedObject var helper : DownloadHelper
    @State var show = false

    public func body(content: Content) -> some View {
        ZStack {
            content
            if show {
                DownloadAlert(helper: helper)
            }
        }
        .onChange(of: helper.isDownloading) { newVal in
            withAnimation(.easeInOut(duration: 0.1)) {
                show = newVal
            }
        }
    }
}

extension View {
    public func downloadAlert(helper: DownloadHelper) -> some View {
        self.modifier(DownloadAlertModifier(helper: helper))
    }
}
