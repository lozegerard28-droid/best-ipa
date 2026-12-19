//
//  PrismDownloader.swift
//  Note's (StikKit)
//
//  Téléchargeur « Prism » pour Note's : moteur HTTP(S) multi-connexions
//  segmenté avec vol de travail, reprise après interruption et vérification
//  d'empreinte. C'est le portage Swift/Foundation des techniques du moteur
//  Prism (fortography/prism-download-manager, MIT), adaptées à iOS :
//    - sonde unique `GET Range: bytes=0-0` (taille, support des plages,
//      validateur ETag/Last-Modified) sans télécharger le corps ;
//    - table de segments {start, pos, end} : un travailleur inactif reprend
//      le reste d'un segment réduit, sinon vole la moitié du plus gros reste
//      restant (arrondi 4 Kio) ;
//    - requêtes Range bornées (~4 Mio), écrites directement à leur position
//      finale dans « <nom>.prismpart » (pwrite), sans charger le fichier en
//      mémoire ;
//    - état de reprise atomique « <nom>.prismstate » (jamais au-delà des
//      octets réellement écrits), validateur `If-Range` pour reprendre ;
//    - fin : fsync, contrôle taille + SHA-256 éventuel, renommage atomique ;
//    - repli une seule connexion si le serveur ignore les plages (200).
//
//  researched: yes — sources :
//  https://github.com/FortoGraphy/prism-download-manager (MIT),
//  crates/prism-engine/README.md (probe Range, segmented/table.rs work
//  stealing, crash-safe resume, writer.rs, retries).
//
//  Marqueur CI : notes.prism.download
//

import CryptoKit
import Darwin
import Foundation

// MARK: - Types publics

struct PrismDownloadProgress {
    let bytesReceived: Int64
    let totalBytes: Int64
    let bytesPerSecond: Double

    var fraction: Double {
        totalBytes > 0 ? min(1, Double(bytesReceived) / Double(totalBytes)) : 0
    }
}

struct PrismDownloadResult {
    let url: URL
    let bytes: Int64
    let resumedFromBytes: Int64
    let usedConnections: Int
}

enum PrismDownloadError: LocalizedError {
    case invalidResponse
    case httpStatus(Int)
    case sizeMismatch(expected: Int64, actual: Int64)
    case checksumMismatch
    case notEnoughSpace
    case cancelled
    case network(String)

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "Réponse du serveur illisible."
        case .httpStatus(let code):
            return "Le serveur a répondu HTTP \(code)."
        case .sizeMismatch(let expected, let actual):
            return "Taille différente : \(actual) octets reçus au lieu de \(expected)."
        case .checksumMismatch:
            return "Empreinte SHA-256 différente : fichier corrompu ou modifié."
        case .notEnoughSpace:
            return "Espace de stockage insuffisant pour ce téléchargement."
        case .cancelled:
            return "Téléchargement annulé."
        case .network(let detail):
            return "Erreur réseau : \(detail)."
        }
    }
}

// MARK: - Types internes partagés (état de reprise)

private struct PrismSegmentState: Codable {
    var start: Int64
    var pos: Int64
    var end: Int64
}

private struct PrismResumeState: Codable {
    var version: Int
    var url: String
    var totalSize: Int64
    var etag: String?
    var lastModified: String?
    var segments: [PrismSegmentState]
}

private enum PrismInternalError: Error {
    case rangeNotSupported
}

// MARK: - Téléchargeur

final class PrismDownloader {
    static let shared = PrismDownloader()
    /// Marqueur distinctif présent dans le binaire (garde CI).
    static let marker = "notes.prism.download"

    fileprivate static let chunkSize: Int64 = 4 * 1024 * 1024
    fileprivate static let minSplit: Int64 = 2 * 1024 * 1024
    fileprivate static let alignment: Int64 = 4096
    fileprivate static let maxRetries = 6
    fileprivate static let partSuffix = ".prismpart"
    fileprivate static let stateSuffix = ".prismstate"

    private init() {}

    // MARK: API publique

    /// Télécharge `url` vers `destination`.
    ///
    /// Le fichier est écrit dans `<destination>.prismpart` avec son état de
    /// reprise `<destination>.prismstate`, puis déplacé atomiquement vers
    /// `destination` après contrôle de taille et d'empreinte SHA-256.
    /// Une annulation de la tâche Swift (`Task.cancel`) enregistre l'état et
    /// lève `CancellationError` : un appel ultérieur reprend où il s'était
    /// arrêté (même URL et même validateur ETag/Last-Modified).
    /// `onProgress` est appelé depuis une file d'arrière-plan (pas le fil
    /// principal).
    func download(
        url: URL,
        to destination: URL,
        expectedSize: Int64? = nil,
        expectedSHA256: String? = nil,
        headers: [String: String] = [:],
        maxConnections: Int = 6,
        overwrite: Bool = true,
        onProgress: (@Sendable (PrismDownloadProgress) -> Void)? = nil
    ) async throws -> PrismDownloadResult {
        let fm = FileManager.default
        let partURL = URL(fileURLWithPath: destination.path + Self.partSuffix)
        let stateURL = URL(fileURLWithPath: destination.path + Self.stateSuffix)

        if !overwrite, fm.fileExists(atPath: destination.path) {
            let size = (try? fm.attributesOfItem(atPath: destination.path)[.size] as? NSNumber)?.int64Value ?? 0
            return PrismDownloadResult(url: destination, bytes: size, resumedFromBytes: 0, usedConnections: 0)
        }

        try Task.checkCancellation()

        // S'assurer que le dossier parent existe.
        try? fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)

        // Sonde sans corps : Range 0-0. Un serveur sans plages répond 200.
        let probeRequest = Self.makeRequest(url: url, headers: headers, rangeHeader: "bytes=0-0")
        let probe = try await Self.probe(request: probeRequest)

        if let expectedSize, expectedSize > 0, let remoteTotal = probe.totalSize, remoteTotal != expectedSize {
            throw PrismDownloadError.sizeMismatch(expected: expectedSize, actual: remoteTotal)
        }

        // Espace disque (marge de sécurité de 64 Mio).
        let knownTotal = probe.totalSize ?? expectedSize
        if let knownTotal, knownTotal > 0 {
            if let values = try? destination.deletingLastPathComponent()
                .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
               let available = values.volumeAvailableCapacityForImportantUsage,
               available > 0, available < knownTotal + 64 * 1024 * 1024 {
                throw PrismDownloadError.notEnoughSpace
            }
        }

        if overwrite, fm.fileExists(atPath: destination.path) {
            try? fm.removeItem(at: destination)
        }

        if probe.supportsRanges, let total = probe.totalSize, total > 0, maxConnections > 1 {
            // Reprise éventuelle : état + validateur identiques.
            let resumeState = Self.loadResumeState(
                at: stateURL,
                partURL: partURL,
                originalURL: url,
                totalSize: total,
                probe: probe
            )
            if resumeState == nil {
                try? fm.removeItem(at: partURL)
                try? fm.removeItem(at: stateURL)
            } else if let state = resumeState {
                let resumed = state.segments.reduce(Int64(0)) { $0 + max(0, $1.pos - $1.start) }
                LogManager.shared.addInfoLog("Prism : reprise de \(destination.lastPathComponent) à \(resumed) / \(total) octets")
            }
            let target = max(1, min(maxConnections, Int(max(1, total / (8 * 1024 * 1024)))))
            let session = SegmentedSession(
                originalURL: url,
                requestURL: probe.finalURL ?? url,
                destination: destination,
                partURL: partURL,
                stateURL: stateURL,
                totalSize: total,
                etag: probe.etag,
                lastModified: probe.lastModified,
                headers: headers,
                maxConnections: target,
                resumeState: resumeState,
                expectedSHA256: expectedSHA256,
                onProgress: onProgress
            )
            do {
                let result = try await withTaskCancellationHandler {
                    try await session.run()
                } onCancel: {
                    session.cancelFromTask()
                }
                return result
            } catch PrismInternalError.rangeNotSupported {
                LogManager.shared.addInfoLog("Prism : plages refusées par le serveur — repli une connexion")
                try? fm.removeItem(at: partURL)
                try? fm.removeItem(at: stateURL)
                return try await runSingle(
                    url: url,
                    destination: destination,
                    partURL: partURL,
                    expectedSize: expectedSize ?? total,
                    expectedSHA256: expectedSHA256,
                    headers: headers,
                    onProgress: onProgress
                )
            }
        } else {
            try? fm.removeItem(at: partURL)
            try? fm.removeItem(at: stateURL)
            let expected = expectedSize ?? probe.totalSize
            return try await runSingle(
                url: url,
                destination: destination,
                partURL: partURL,
                expectedSize: expected,
                expectedSHA256: expectedSHA256,
                headers: headers,
                onProgress: onProgress
            )
        }
    }

    /// Petite requête GET (manifeste JSON, métadonnées) avec redirections.
    func fetchData(from url: URL, headers: [String: String] = [:], timeout: TimeInterval = 60) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw PrismDownloadError.invalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            throw PrismDownloadError.httpStatus(http.statusCode)
        }
        return data
    }

    /// Empreinte SHA-256 d'un fichier, lue par blocs de 4 Mio.
    static func sha256Hex(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let data = try handle.read(upToCount: 4 * 1024 * 1024) ?? Data()
            if data.isEmpty { break }
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Mono-connexion (repli)

    private func runSingle(
        url: URL,
        destination: URL,
        partURL: URL,
        expectedSize: Int64?,
        expectedSHA256: String?,
        headers: [String: String],
        onProgress: (@Sendable (PrismDownloadProgress) -> Void)?
    ) async throws -> PrismDownloadResult {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        for (key, value) in headers where key.caseInsensitiveCompare("Accept-Encoding") != .orderedSame {
            request.setValue(value, forHTTPHeaderField: key)
        }
        let session = SingleStreamSession(
            request: request,
            destination: destination,
            partURL: partURL,
            expectedSize: expectedSize,
            expectedSHA256: expectedSHA256,
            onProgress: onProgress
        )
        return try await withTaskCancellationHandler {
            try await session.run()
        } onCancel: {
            session.cancelFromTask()
        }
    }

    // MARK: Sonde

    fileprivate struct ProbeResult {
        let statusCode: Int
        let totalSize: Int64?
        let etag: String?
        let lastModified: String?
        let finalURL: URL?
        let supportsRanges: Bool
    }

    fileprivate static func makeRequest(url: URL, headers: [String: String], rangeHeader: String?) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if let rangeHeader {
            request.setValue(rangeHeader, forHTTPHeaderField: "Range")
        }
        for (key, value) in headers {
            let lowered = key.lowercased()
            if lowered == "range" || lowered == "accept-encoding" { continue }
            request.setValue(value, forHTTPHeaderField: key)
        }
        return request
    }

    private static func probe(request: URLRequest) async throws -> ProbeResult {
        let delegate = ProbeDelegate()
        do {
            let response = try await delegate.run(request: request)
            let status = response.statusCode
            let contentRange = headerValue("Content-Range", in: response)
            let rangeTotal = contentRange.flatMap(parseContentRangeTotal)
            let expectedLength = response.expectedContentLength > 0 ? response.expectedContentLength : nil
            let total: Int64?
            if status == 206 {
                total = rangeTotal ?? expectedLength
            } else if status == 416 {
                total = rangeTotal
            } else {
                total = expectedLength ?? rangeTotal
            }
            let rawETag = headerValue("ETag", in: response)
            let strongETag = rawETag.flatMap { value -> String? in
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.hasPrefix("W/") || trimmed.hasPrefix("w/") ? nil : trimmed
            }
            let lastModified = headerValue("Last-Modified", in: response)
            let supportsRanges = status == 206 && (total ?? 0) > 0
            return ProbeResult(
                statusCode: status,
                totalSize: total,
                etag: strongETag,
                lastModified: lastModified,
                finalURL: response.url,
                supportsRanges: supportsRanges
            )
        } catch let error as PrismDownloadError {
            throw error
        } catch {
            throw PrismDownloadError.network(error.localizedDescription)
        }
    }

    // MARK: Reprise

    private static func loadResumeState(
        at stateURL: URL,
        partURL: URL,
        originalURL: URL,
        totalSize: Int64,
        probe: ProbeResult
    ) -> PrismResumeState? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: partURL.path),
              let data = try? Data(contentsOf: stateURL),
              let state = try? JSONDecoder().decode(PrismResumeState.self, from: data) else {
            return nil
        }
        guard state.version == 1,
              state.url == originalURL.absoluteString,
              state.totalSize == totalSize,
              !state.segments.isEmpty else {
            return nil
        }
        // Validateur obligatoire : ETag fort identique, sinon Last-Modified identique.
        let validatorMatches: Bool
        if let stateETag = state.etag {
            validatorMatches = (probe.etag == stateETag)
        } else if let stateModified = state.lastModified {
            validatorMatches = (probe.lastModified == stateModified)
        } else {
            validatorMatches = false
        }
        guard validatorMatches else { return nil }

        guard let attrs = try? fm.attributesOfItem(atPath: partURL.path),
              let fileSize = (attrs[.size] as? NSNumber)?.int64Value,
              fileSize == totalSize else {
            return nil
        }

        var cleaned: [PrismSegmentState] = []
        var covered: Int64 = 0
        for segment in state.segments {
            let start = max(0, min(totalSize, segment.start))
            let end = max(start - 1, min(totalSize - 1, segment.end))
            guard start < totalSize, end >= start else { continue }
            let pos = max(start, min(end + 1, segment.pos))
            // Les segments doivent rester ordonnés et ne pas se chevaucher.
            if start < covered { continue }
            cleaned.append(PrismSegmentState(start: start, pos: pos, end: end))
            covered = end + 1
        }
        guard !cleaned.isEmpty else { return nil }
        var validated = state
        validated.segments = cleaned
        return validated
    }

    // MARK: Aides en-têtes

    fileprivate static func headerValue(_ name: String, in response: URLResponse) -> String? {
        guard let http = response as? HTTPURLResponse else { return nil }
        for (key, value) in http.allHeaderFields {
            if let keyString = key as? String, keyString.caseInsensitiveCompare(name) == .orderedSame {
                return "\(value)"
            }
        }
        return nil
    }

    /// « bytes 0-99/1234 » ou « bytes */1234 » -> 1234
    fileprivate static func parseContentRangeTotal(_ value: String) -> Int64? {
        guard let slash = value.lastIndex(of: "/") else { return nil }
        let tail = value[value.index(after: slash)...].trimmingCharacters(in: .whitespaces)
        if tail == "*" { return nil }
        return Int64(tail)
    }

    /// « bytes 100-199/1234 » -> 100
    fileprivate static func parseContentRangeStart(_ value: String) -> Int64? {
        let parts = value.split(separator: " ")
        guard parts.count >= 2, parts[0].lowercased() == "bytes" else { return nil }
        let rangePart = parts[1].split(separator: "/").first ?? ""
        let startPart = rangePart.split(separator: "-").first ?? ""
        return Int64(startPart)
    }

    fileprivate static func backoffDelay(attempt: Int) -> TimeInterval {
        let seconds = min(30.0, 0.5 * pow(2.0, Double(attempt)))
        return seconds * Double.random(in: 0.75...1.0)
    }
}

// MARK: - Sonde (annule dès les en-têtes reçus)

private final class ProbeDelegate: NSObject, URLSessionDataDelegate {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<HTTPURLResponse, Error>?
    private var session: URLSession?
    private var capturedResponse: HTTPURLResponse?
    private var capturedError: Error?

    func run(request: URLRequest) async throws -> HTTPURLResponse {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            self.continuation = continuation
            lock.unlock()
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 20
            config.timeoutIntervalForResource = 40
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            config.urlCache = nil
            let queue = OperationQueue()
            queue.maxConcurrentOperationCount = 1
            let session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
            lock.lock()
            self.session = session
            lock.unlock()
            session.dataTask(with: request).resume()
        }
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        // Capturer les en-têtes AVANT d'annuler : didCompleteWithError peut
        // être appelé entre-temps et ne doit pas écraser la réponse.
        if let http = response as? HTTPURLResponse {
            finish(response: http, error: nil)
        } else {
            finish(response: nil, error: PrismDownloadError.invalidResponse)
        }
        completionHandler(.cancel)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        finish(response: nil, error: error)
    }

    private func finish(response: HTTPURLResponse?, error: Error?) {
        lock.lock()
        if let response { capturedResponse = response }
        if let error, capturedResponse == nil, capturedError == nil { capturedError = error }
        let continuation = self.continuation
        self.continuation = nil
        let session = self.session
        self.session = nil
        let result = capturedResponse
        let failure = capturedError
        lock.unlock()
        session?.invalidateAndCancel()
        guard let continuation else { return }
        if let result {
            continuation.resume(returning: result)
        } else if let failure {
            if let urlError = failure as? URLError {
                continuation.resume(throwing: PrismDownloadError.network(urlError.localizedDescription))
            } else {
                continuation.resume(throwing: failure)
            }
        } else {
            continuation.resume(throwing: PrismDownloadError.invalidResponse)
        }
    }
}

// MARK: - Téléchargement segmenté (Prism multi-connexions + vol de travail)

private final class SegmentedSession: NSObject, URLSessionDataDelegate, URLSessionTaskDelegate {
    private struct Segment {
        var start: Int64
        var pos: Int64
        var end: Int64
        var task: URLSessionDataTask?
        var taskIdentifier: Int?
        var retries: Int
    }

    private struct TaskContext {
        let segmentIndex: Int
        let start: Int64
        let end: Int64
        var received: Int64 = 0
        var cancelled = false
        var invalidResponse = false
        var httpStatus: Int?
    }

    private let originalURL: URL
    private let requestURL: URL
    private let destination: URL
    private let partURL: URL
    private let stateURL: URL
    private let totalSize: Int64
    private let etag: String?
    private let lastModified: String?
    private let headers: [String: String]
    private let maxConnections: Int
    private let expectedSHA256: String?
    private let onProgress: (@Sendable (PrismDownloadProgress) -> Void)?

    private let lock = NSLock()
    private var segments: [Segment] = []
    private var contexts: [Int: TaskContext] = [:]
    private var fd: Int32 = -1
    private var finished = false
    private var cancelled = false
    private var finalizing = false
    private var fallbackRequested = false
    private let resumedFromBytes: Int64
    private var continuation: CheckedContinuation<PrismDownloadResult, Error>?
    private var session: URLSession?
    private var timer: DispatchSourceTimer?
    private var lastProgressAt = Date.distantPast
    private var lastBytesForSpeed: Int64 = 0
    private var lastSpeedTime = Date()
    private var speedEWMA: Double = 0

    init(
        originalURL: URL,
        requestURL: URL,
        destination: URL,
        partURL: URL,
        stateURL: URL,
        totalSize: Int64,
        etag: String?,
        lastModified: String?,
        headers: [String: String],
        maxConnections: Int,
        resumeState: PrismResumeState?,
        expectedSHA256: String?,
        onProgress: (@Sendable (PrismDownloadProgress) -> Void)?
    ) {
        self.originalURL = originalURL
        self.requestURL = requestURL
        self.destination = destination
        self.partURL = partURL
        self.stateURL = stateURL
        self.totalSize = totalSize
        self.etag = etag
        self.lastModified = lastModified
        self.headers = headers
        self.maxConnections = max(1, maxConnections)
        self.expectedSHA256 = expectedSHA256
        self.onProgress = onProgress

        var initialResumed: Int64 = 0
        if let resumeState {
            // Reprise : le fichier partiel existe déjà à la bonne taille.
            fd = open(partURL.path, O_RDWR)
            segments = resumeState.segments.map {
                Segment(start: $0.start, pos: $0.pos, end: $0.end, task: nil, taskIdentifier: nil, retries: 0)
            }
            initialResumed = resumeState.segments.reduce(Int64(0)) { $0 + max(0, $1.pos - $1.start) }
        } else {
            fd = open(partURL.path, O_RDWR | O_CREAT | O_TRUNC, 0o644)
            if fd >= 0 {
                ftruncate(fd, off_t(totalSize))
            }
            segments = Self.makeSegments(totalSize: totalSize, count: max(1, maxConnections))
        }
        self.resumedFromBytes = initialResumed
        super.init()
    }

    deinit {
        if fd >= 0 {
            close(fd)
            fd = -1
        }
    }

    private static func makeSegments(totalSize: Int64, count: Int) -> [Segment] {
        let maxSegments = Int(max(1, totalSize / 4096))
        let n = max(1, min(count, maxSegments))
        if n == 1 {
            return [Segment(start: 0, pos: 0, end: totalSize - 1, task: nil, taskIdentifier: nil, retries: 0)]
        }
        var boundaries: [Int64] = [0]
        for i in 1..<n {
            let raw = totalSize * Int64(i) / Int64(n)
            var aligned = (raw / PrismDownloader.alignment) * PrismDownloader.alignment
            if aligned <= boundaries.last! { aligned = boundaries.last! + 1 }
            if aligned >= totalSize { aligned = totalSize - 1 }
            if aligned <= boundaries.last! { continue }
            boundaries.append(aligned)
        }
        boundaries.append(totalSize)
        var result: [Segment] = []
        for i in 0..<(boundaries.count - 1) {
            let start = boundaries[i]
            let end = boundaries[i + 1] - 1
            guard end >= start else { continue }
            result.append(Segment(start: start, pos: start, end: end, task: nil, taskIdentifier: nil, retries: 0))
        }
        return result.isEmpty
            ? [Segment(start: 0, pos: 0, end: totalSize - 1, task: nil, taskIdentifier: nil, retries: 0)]
            : result
    }

    // MARK: Cycle de vie

    func run() async throws -> PrismDownloadResult {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            if cancelled || finished {
                lock.unlock()
                continuation.resume(throwing: CancellationError())
                return
            }
            self.continuation = continuation
            let count = segments.count
            let descriptor = fd
            lock.unlock()

            guard descriptor >= 0 else {
                finish(throwing: PrismDownloadError.network("impossible d'ouvrir le fichier partiel"))
                return
            }

            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 30
            config.timeoutIntervalForResource = 7 * 24 * 3600
            config.httpMaximumConnectionsPerHost = maxConnections + 2
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            config.urlCache = nil
            let queue = OperationQueue()
            queue.maxConcurrentOperationCount = 1
            let session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
            lock.lock()
            self.session = session
            let allDone = segments.allSatisfy { $0.pos > $0.end }
            lock.unlock()

            startTimer()

            // Déjà complet (reprise d'un fichier entièrement téléchargé) ?
            if allDone {
                completeTransfer()
                return
            }

            // Démarre jusqu'à 4 connexions tout de suite, puis le reste.
            let initial = min(count, min(4, maxConnections))
            for index in 0..<initial {
                startTask(for: index)
            }
            if count > initial {
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.4) { [weak self] in
                    guard let self else { return }
                    for index in initial..<count {
                        self.startTask(for: index)
                    }
                }
            }
        }
    }

    private func startTimer() {
        let queue = DispatchQueue(label: "notes.prism.progress", qos: .utility)
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.35, repeating: 0.35)
        timer.setEventHandler { [weak self] in
            self?.tick()
        }
        timer.resume()
        lock.lock()
        self.timer = timer
        lock.unlock()
    }

    /// Appelé toutes les ~0,35 s : progression + point de reprise atomique.
    private func tick() {
        lock.lock()
        if finished || cancelled || finalizing {
            lock.unlock()
            return
        }
        let total = totalSize
        let received = segments.reduce(Int64(0)) { partial, segment in
            partial + max(0, segment.pos - segment.start)
        }
        let snapshotSegments = segments.map {
            PrismSegmentState(start: $0.start, pos: $0.pos, end: $0.end)
        }
        let stateETag = etag
        let stateModified = lastModified
        let original = originalURL.absoluteString
        let now = Date()
        let elapsed = now.timeIntervalSince(lastSpeedTime)
        if elapsed >= 0.3 {
            let delta = max(0, received - lastBytesForSpeed)
            let instant = Double(delta) / elapsed
            speedEWMA = speedEWMA == 0 ? instant : (speedEWMA * 0.65 + instant * 0.35)
            lastBytesForSpeed = received
            lastSpeedTime = now
        }
        let speed = speedEWMA
        let stateURL = self.stateURL
        lock.unlock()

        let state = PrismResumeState(
            version: 1,
            url: original,
            totalSize: total,
            etag: stateETag,
            lastModified: stateModified,
            segments: snapshotSegments
        )
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: stateURL, options: .atomic)
        }
        onProgress?(PrismDownloadProgress(bytesReceived: received, totalBytes: total, bytesPerSecond: speed))
    }

    /// Annulation par `Task.cancel()` : état enregistré, puis `CancellationError`.
    func cancelFromTask() {
        lock.lock()
        if finished || cancelled {
            lock.unlock()
            return
        }
        cancelled = true
        let tasks = segments.compactMap { $0.task }
        for (identifier, var context) in contexts {
            context.cancelled = true
            contexts[identifier] = context
        }
        contexts.removeAll()
        let snapshotSegments = segments.map {
            PrismSegmentState(start: $0.start, pos: $0.pos, end: $0.end)
        }
        let state = PrismResumeState(
            version: 1,
            url: originalURL.absoluteString,
            totalSize: totalSize,
            etag: etag,
            lastModified: lastModified,
            segments: snapshotSegments
        )
        let stateURL = self.stateURL
        let timer = self.timer
        self.timer = nil
        let session = self.session
        self.session = nil
        let descriptor = fd
        fd = -1
        lock.unlock()

        for task in tasks { task.cancel() }
        timer?.cancel()
        session?.invalidateAndCancel()
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: stateURL, options: .atomic)
        }
        if descriptor >= 0 {
            fsync(descriptor)
            close(descriptor)
        }
        finish(throwing: CancellationError())
    }

    // MARK: Travailleurs

    private func startTask(for index: Int) {
        lock.lock()
        defer { lock.unlock() }
        guard !finished, !cancelled, !fallbackRequested else { return }
        guard index >= 0, index < segments.count else { return }
        guard let session else { return }
        let segment = segments[index]
        guard segment.pos <= segment.end, segment.task == nil else { return }
        let start = segment.pos
        let length = min(PrismDownloader.chunkSize, segment.end - start + 1)
        let end = start + length - 1
        var req = URLRequest(url: requestURL)
        req.httpMethod = "GET"
        req.timeoutInterval = 30
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        req.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
        if let etag {
            req.setValue(etag, forHTTPHeaderField: "If-Range")
        } else if let lastModified {
            req.setValue(lastModified, forHTTPHeaderField: "If-Range")
        }
        for (key, value) in headers {
            let lowered = key.lowercased()
            if lowered == "range" || lowered == "if-range" || lowered == "accept-encoding" { continue }
            req.setValue(value, forHTTPHeaderField: key)
        }
        let newTask = session.dataTask(with: req)
        let identifier = newTask.taskIdentifier
        segments[index].task = newTask
        segments[index].taskIdentifier = identifier
        contexts[identifier] = TaskContext(segmentIndex: index, start: start, end: end)
        newTask.resume()
    }

    /// Un travailleur a fini son segment : soit il reprend le reste d'un
    /// segment dont la fin a été réduite, soit il vole la moitié du plus gros
    /// reste restant.
    private func workerBecameIdle(at index: Int) {
        var victimIndex: Int?
        var newSegmentIndex: Int?
        var victimTaskToCancel: URLSessionDataTask?

        lock.lock()
        if finished || cancelled || fallbackRequested {
            lock.unlock()
            return
        }
        // Le segment a-t-il encore du travail (fin réduite par un vol) ?
        if index >= 0, index < segments.count, segments[index].pos <= segments[index].end, segments[index].task == nil {
            lock.unlock()
            startTask(for: index)
            return
        }
        // Tous les segments sont-ils terminés ?
        let allDone = segments.allSatisfy { $0.pos > $0.end }
        if allDone {
            lock.unlock()
            completeTransfer()
            return
        }
        // Vol : moitié du plus gros reste, si assez grand (>= 2 x 2 Mio).
        var best = -1
        var bestRemaining: Int64 = 0
        for (i, segment) in segments.enumerated() where segment.pos <= segment.end {
            let remaining = segment.end - segment.pos + 1
            if remaining > bestRemaining {
                bestRemaining = remaining
                best = i
            }
        }
        if best >= 0, best != index, bestRemaining >= 2 * PrismDownloader.minSplit {
            let segment = segments[best]
            let midpointRaw = segment.pos + bestRemaining / 2
            var midpoint = (midpointRaw / PrismDownloader.alignment) * PrismDownloader.alignment
            if midpoint <= segment.pos { midpoint = segment.pos + PrismDownloader.alignment }
            if midpoint <= segment.end {
                let oldEnd = segment.end
                let identifier = segment.taskIdentifier
                victimTaskToCancel = segment.task
                if let identifier, var context = contexts[identifier] {
                    context.cancelled = true
                    contexts[identifier] = context
                    contexts.removeValue(forKey: identifier)
                }
                segments[best].end = midpoint - 1
                segments[best].task = nil
                segments[best].taskIdentifier = nil
                // Relance le travailleur volé sur sa plage réduite.
                victimIndex = best
                segments.append(Segment(
                    start: midpoint,
                    pos: midpoint,
                    end: oldEnd,
                    task: nil,
                    taskIdentifier: nil,
                    retries: 0
                ))
                newSegmentIndex = segments.count - 1
            }
        }
        lock.unlock()

        victimTaskToCancel?.cancel()
        if let victimIndex {
            startTask(for: victimIndex)
        }
        if let newSegmentIndex {
            startTask(for: newSegmentIndex)
        }
    }

    // MARK: URLSessionDataDelegate

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let identifier = dataTask.taskIdentifier
        lock.lock()
        guard !finished, !cancelled, var context = contexts[identifier] else {
            lock.unlock()
            completionHandler(.cancel)
            return
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        let contentRange = PrismDownloader.headerValue("Content-Range", in: response)
        if status == 206 {
            let start = contentRange.flatMap(PrismDownloader.parseContentRangeStart)
            if start == context.start {
                lock.unlock()
                completionHandler(.allow)
                return
            }
            context.invalidResponse = true
            contexts[identifier] = context
            lock.unlock()
            completionHandler(.cancel)
            return
        }
        if status == 200 {
            // Le serveur ignore les plages : repli mono-connexion.
            fallbackRequested = true
            context.invalidResponse = true
            contexts[identifier] = context
            lock.unlock()
            completionHandler(.cancel)
            return
        }
        if status == 416 {
            context.invalidResponse = true
            context.httpStatus = 416
            contexts[identifier] = context
            lock.unlock()
            completionHandler(.cancel)
            return
        }
        context.httpStatus = status
        contexts[identifier] = context
        lock.unlock()
        completionHandler(.cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let identifier = dataTask.taskIdentifier
        lock.lock()
        defer { lock.unlock() }
        guard !finished, !cancelled, !fallbackRequested, var context = contexts[identifier] else { return }
        let offset = context.start + context.received
        context.received += Int64(data.count)
        contexts[identifier] = context
        let index = context.segmentIndex
        guard index >= 0, index < segments.count, fd >= 0 else { return }
        let segmentEnd = segments[index].end
        let allowed = max(0, min(Int64(data.count), segmentEnd - offset + 1))
        if allowed > 0 {
            data.withUnsafeBytes { rawBuffer in
                guard let base = rawBuffer.baseAddress else { return }
                _ = pwrite(fd, base, Int(allowed), off_t(offset))
            }
            let newPos = offset + allowed
            if newPos > segments[index].pos {
                segments[index].pos = newPos
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let identifier = task.taskIdentifier
        lock.lock()
        guard let context = contexts[identifier] else {
            lock.unlock()
            return
        }
        contexts.removeValue(forKey: identifier)
        let index = context.segmentIndex
        if index >= 0, index < segments.count, segments[index].taskIdentifier == identifier {
            segments[index].task = nil
            segments[index].taskIdentifier = nil
        }
        let wasCancelled = context.cancelled || cancelled
        let needsFallback = fallbackRequested
        let httpStatus = context.httpStatus
        let invalid = context.invalidResponse
        let segmentDone: Bool = {
            guard index >= 0, index < segments.count else { return false }
            return segments[index].pos > segments[index].end
        }()
        let retries = (index >= 0 && index < segments.count) ? segments[index].retries : 0
        lock.unlock()

        if finished || wasCancelled { return }
        if needsFallback {
            abortForFallback()
            return
        }
        if let httpStatus {
            if httpStatus == 416 {
                if segmentDone {
                    workerBecameIdle(at: index)
                } else {
                    retryOrFail(index: index, attempt: retries, message: "HTTP 416")
                }
            } else {
                retryOrFail(index: index, attempt: retries, message: "HTTP \(httpStatus)")
            }
            return
        }
        if invalid {
            retryOrFail(index: index, attempt: retries, message: "réponse Range invalide")
            return
        }
        if let error {
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
                return
            }
            retryOrFail(index: index, attempt: retries, message: error.localizedDescription)
            return
        }
        if segmentDone {
            workerBecameIdle(at: index)
        } else {
            // Requête suivante du même segment.
            startTask(for: index)
        }
    }

    private func retryOrFail(index: Int, attempt: Int, message: String) {
        lock.lock()
        guard !finished, !cancelled, !fallbackRequested else {
            lock.unlock()
            return
        }
        guard index >= 0, index < segments.count else {
            lock.unlock()
            return
        }
        if attempt >= PrismDownloader.maxRetries {
            lock.unlock()
            finish(throwing: PrismDownloadError.network(message))
            return
        }
        segments[index].retries = attempt + 1
        lock.unlock()
        let delay = PrismDownloader.backoffDelay(attempt: attempt)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.startTask(for: index)
        }
    }

    private func abortForFallback() {
        lock.lock()
        if finished || cancelled {
            lock.unlock()
            return
        }
        fallbackRequested = true
        let tasks = segments.compactMap { $0.task }
        for (identifier, var context) in contexts {
            context.cancelled = true
            contexts[identifier] = context
        }
        contexts.removeAll()
        let timer = self.timer
        self.timer = nil
        let session = self.session
        self.session = nil
        let descriptor = fd
        fd = -1
        lock.unlock()

        for task in tasks { task.cancel() }
        timer?.cancel()
        session?.invalidateAndCancel()
        if descriptor >= 0 {
            close(descriptor)
        }
        finish(throwing: PrismInternalError.rangeNotSupported)
    }

    // MARK: Finalisation

    private func completeTransfer() {
        lock.lock()
        if finished || cancelled || finalizing {
            lock.unlock()
            return
        }
        finalizing = true
        let descriptor = fd
        fd = -1
        let timer = self.timer
        self.timer = nil
        let session = self.session
        self.session = nil
        let resumed = resumedFromBytes
        let connections = maxConnections
        lock.unlock()

        timer?.cancel()
        session?.finishTasksAndInvalidate()
        if descriptor >= 0 {
            fsync(descriptor)
            close(descriptor)
        }

        do {
            let fm = FileManager.default
            let attrs = try fm.attributesOfItem(atPath: partURL.path)
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            if size != totalSize {
                throw PrismDownloadError.sizeMismatch(expected: totalSize, actual: size)
            }
            if let expected = expectedSHA256, !expected.isEmpty {
                let digest = try PrismDownloader.sha256Hex(of: partURL)
                if digest.lowercased() != expected.lowercased() {
                    try? fm.removeItem(at: partURL)
                    try? fm.removeItem(at: stateURL)
                    throw PrismDownloadError.checksumMismatch
                }
            }
            if fm.fileExists(atPath: destination.path) {
                try fm.removeItem(at: destination)
            }
            do {
                try fm.moveItem(at: partURL, to: destination)
            } catch {
                // Repli si part et destination ne sont pas sur le même volume.
                let data = try Data(contentsOf: partURL, options: .mappedIfSafe)
                try data.write(to: destination, options: .atomic)
                try? fm.removeItem(at: partURL)
            }
            try? fm.removeItem(at: stateURL)
            let result = PrismDownloadResult(
                url: destination,
                bytes: size,
                resumedFromBytes: resumed,
                usedConnections: connections
            )
            lock.lock()
            finished = true
            let continuation = self.continuation
            self.continuation = nil
            lock.unlock()
            onProgress?(PrismDownloadProgress(bytesReceived: totalSize, totalBytes: totalSize, bytesPerSecond: 0))
            continuation?.resume(returning: result)
        } catch {
            finish(throwing: error)
        }
    }

    private func finish(throwing error: Error) {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        finished = true
        let continuation = self.continuation
        self.continuation = nil
        let timer = self.timer
        self.timer = nil
        let session = self.session
        self.session = nil
        let descriptor = fd
        fd = -1
        lock.unlock()

        timer?.cancel()
        session?.invalidateAndCancel()
        if descriptor >= 0 {
            close(descriptor)
        }
        continuation?.resume(throwing: error)
    }
}

// MARK: - Téléchargement mono-connexion (repli sans plages)

private final class SingleStreamSession: NSObject, URLSessionDownloadDelegate {
    private let request: URLRequest
    private let destination: URL
    private let partURL: URL
    private let expectedSize: Int64?
    private let expectedSHA256: String?
    private let onProgress: (@Sendable (PrismDownloadProgress) -> Void)?

    private let lock = NSLock()
    private var session: URLSession?
    private var continuation: CheckedContinuation<PrismDownloadResult, Error>?
    private var finished = false
    private var cancelled = false
    private var result: PrismDownloadResult?
    private var failure: Error?
    private var lastProgressAt = Date.distantPast
    private var lastBytes: Int64 = 0
    private var lastSpeedTime = Date()
    private var speedEWMA: Double = 0

    init(
        request: URLRequest,
        destination: URL,
        partURL: URL,
        expectedSize: Int64?,
        expectedSHA256: String?,
        onProgress: (@Sendable (PrismDownloadProgress) -> Void)?
    ) {
        self.request = request
        self.destination = destination
        self.partURL = partURL
        self.expectedSize = expectedSize
        self.expectedSHA256 = expectedSHA256
        self.onProgress = onProgress
        super.init()
    }

    func run() async throws -> PrismDownloadResult {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            if cancelled || finished {
                lock.unlock()
                continuation.resume(throwing: CancellationError())
                return
            }
            self.continuation = continuation
            lock.unlock()
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 30
            config.timeoutIntervalForResource = 7 * 24 * 3600
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            config.urlCache = nil
            let queue = OperationQueue()
            queue.maxConcurrentOperationCount = 1
            let session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
            lock.lock()
            self.session = session
            lock.unlock()
            session.downloadTask(with: request).resume()
        }
    }

    func cancelFromTask() {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        cancelled = true
        let session = self.session
        self.session = nil
        lock.unlock()
        session?.invalidateAndCancel()
        try? FileManager.default.removeItem(at: partURL)
        finish(throwing: CancellationError())
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let now = Date()
        let total = expectedSize ?? (totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : 0)
        let elapsed = now.timeIntervalSince(lastSpeedTime)
        if elapsed >= 0.3 {
            let instant = Double(max(0, totalBytesWritten - lastBytes)) / elapsed
            speedEWMA = speedEWMA == 0 ? instant : (speedEWMA * 0.65 + instant * 0.35)
            lastBytes = totalBytesWritten
            lastSpeedTime = now
        }
        if now.timeIntervalSince(lastProgressAt) >= 0.25 || (total > 0 && totalBytesWritten >= total) {
            lastProgressAt = now
            onProgress?(PrismDownloadProgress(
                bytesReceived: totalBytesWritten,
                totalBytes: total,
                bytesPerSecond: speedEWMA
            ))
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        do {
            let fm = FileManager.default
            if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw PrismDownloadError.httpStatus(http.statusCode)
            }
            if fm.fileExists(atPath: partURL.path) {
                try fm.removeItem(at: partURL)
            }
            try fm.moveItem(at: location, to: partURL)
            let attrs = try fm.attributesOfItem(atPath: partURL.path)
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            if let expectedSize, expectedSize > 0, size != expectedSize {
                throw PrismDownloadError.sizeMismatch(expected: expectedSize, actual: size)
            }
            if let expectedSHA256, !expectedSHA256.isEmpty {
                let digest = try PrismDownloader.sha256Hex(of: partURL)
                if digest.lowercased() != expectedSHA256.lowercased() {
                    try? fm.removeItem(at: partURL)
                    throw PrismDownloadError.checksumMismatch
                }
            }
            if fm.fileExists(atPath: destination.path) {
                try fm.removeItem(at: destination)
            }
            try fm.moveItem(at: partURL, to: destination)
            let total = max(expectedSize ?? size, size)
            onProgress?(PrismDownloadProgress(bytesReceived: total, totalBytes: total, bytesPerSecond: 0))
            lock.lock()
            if !cancelled {
                result = PrismDownloadResult(url: destination, bytes: size, resumedFromBytes: 0, usedConnections: 1)
            }
            lock.unlock()
        } catch {
            lock.lock()
            failure = error
            lock.unlock()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let wasCancelled = cancelled
        let storedResult = result
        let storedFailure = failure
        let activeSession = self.session
        self.session = nil
        lock.unlock()
        activeSession?.invalidateAndCancel()

        if wasCancelled {
            finish(throwing: CancellationError())
            return
        }
        if let error {
            if let urlError = error as? URLError, urlError.code == .cancelled {
                finish(throwing: CancellationError())
            } else {
                finish(throwing: PrismDownloadError.network(error.localizedDescription))
            }
            return
        }
        if let storedFailure {
            finish(throwing: storedFailure)
        } else if let storedResult {
            finish(returning: storedResult)
        } else {
            finish(throwing: PrismDownloadError.invalidResponse)
        }
    }

    private func finish(returning value: PrismDownloadResult) {
        lock.lock()
        if finished { lock.unlock(); return }
        finished = true
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(returning: value)
    }

    private func finish(throwing error: Error) {
        lock.lock()
        if finished { lock.unlock(); return }
        finished = true
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(throwing: error)
    }
}
