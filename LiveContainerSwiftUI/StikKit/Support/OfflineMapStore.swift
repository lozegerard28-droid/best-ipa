//
//  OfflineMapStore.swift
//  Note's (StikKit)
//
//  Cartes hors ligne : packs complets téléchargeables à l'avance (toutes les
//  tuiles de la zone sur toute la plage de zoom + réseau routier OpenStreetMap
//  avec sens uniques, accès et limitations de vitesse), stockés sur disque et
//  servis même en mode avion. Overlay hybride : disque → mémoire → réseau.
//  Données © OpenStreetMap contributors (ODbL).
//

import Foundation
import MapKit
import SwiftUI
import UIKit

// MARK: - Region enregistrée

struct OfflineMapRegion: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var centerLatitude: Double
    var centerLongitude: Double
    var spanLatitude: Double
    var spanLongitude: Double
    var minZoom: Int
    var maxZoom: Int
    var tileCount: Int
    var bytesOnDisk: Int64
    var createdAt: Date
    /// Nombre de routes du réseau hors ligne (0/nil = réseau routier absent).
    var routingWayCount: Int? = nil
    /// Taille du fichier réseau routier (octets).
    var routingBytes: Int64? = nil

    var coordinateRegion: MKCoordinateRegion {
        MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: centerLatitude, longitude: centerLongitude),
            span: MKCoordinateSpan(latitudeDelta: spanLatitude, longitudeDelta: spanLongitude)
        )
    }

    var minLatitude: Double { centerLatitude - spanLatitude / 2 }
    var maxLatitude: Double { centerLatitude + spanLatitude / 2 }
    var minLongitude: Double { centerLongitude - spanLongitude / 2 }
    var maxLongitude: Double { centerLongitude + spanLongitude / 2 }
    var areaSquareKilometers: Double {
        OfflineRoutingDownloader.areaSquareKilometers(centerLatitude: centerLatitude, spanLatitude: spanLatitude, spanLongitude: spanLongitude)
    }
}

// MARK: - Gestionnaire (ObservableObject)

final class OfflineMapStore: ObservableObject {
    static let shared = OfflineMapStore()

    @Published private(set) var regions: [OfflineMapRegion] = []
    @Published private(set) var isDownloading = false
    @Published private(set) var downloadProgress: Double = 0
    @Published private(set) var downloadStatusText: String = ""
    /// Zone en cours de complément (tuiles manquantes + réseau routier).
    @Published private(set) var completingRegionID: UUID?

    private let indexURL: URL
    private let rootDirectory: URL
    private var downloadTask: Task<Void, Never>?

    static let maxTilesPerRegion = 2600
    static let maxRoutingAreaSquareKilometers = OfflineRoutingDownloader.maxAreaSquareKilometers
    private let tileSize: Int = 256

    private init() {
        let base = Self.mapsBaseDirectory()
        rootDirectory = base
        indexURL = base.appendingPathComponent("index.json")
        loadIndex()
    }

    static func mapsBaseDirectory() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let base = support.appendingPathComponent("OfflineMaps", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    static func routingFileURL(for region: OfflineMapRegion) -> URL {
        mapsBaseDirectory()
            .appendingPathComponent(region.id.uuidString, isDirectory: true)
            .appendingPathComponent("routing.bin")
    }

    func hasRoutingData(_ region: OfflineMapRegion) -> Bool {
        guard (region.routingWayCount ?? 0) > 0 else { return false }
        return FileManager.default.fileExists(atPath: Self.routingFileURL(for: region).path)
    }

    // MARK: Index

    private func loadIndex() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([OfflineMapRegion].self, from: data) else { return }
        regions = decoded.sorted { $0.createdAt < $1.createdAt }
    }

    private func saveIndex() {
        if let data = try? JSONEncoder().encode(regions) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    // MARK: Estimation / tuiles

    /// Nombre de tuiles pour une région et une plage de zoom.
    static func tileCount(for region: MKCoordinateRegion, minZoom: Int, maxZoom: Int) -> Int {
        var total = 0
        for z in minZoom...maxZoom {
            let range = tileRange(for: region, zoom: z)
            total += max(0, range.x.upperBound - range.x.lowerBound + 1) * max(0, range.y.upperBound - range.y.lowerBound + 1)
        }
        return total
    }

    static func tileRange(for region: MKCoordinateRegion, zoom: Int) -> (x: ClosedRange<Int>, y: ClosedRange<Int>) {
        let n = pow(2.0, Double(zoom))
        func xOf(_ lon: Double) -> Int {
            let v = (lon + 180.0) / 360.0 * n
            return Int(min(n - 1, max(0, Double(Int(v)))))
        }
        func yOf(_ lat: Double) -> Int {
            let latRad = lat * .pi / 180.0
            let v = (1.0 - log(tan(latRad) + 1.0 / cos(latRad)) / .pi) / 2.0 * n
            return Int(min(n - 1, max(0, Double(Int(v)))))
        }
        let minLat = max(-85.0, region.center.latitude - region.span.latitudeDelta / 2)
        let maxLat = min(85.0, region.center.latitude + region.span.latitudeDelta / 2)
        let minX = xOf(region.center.longitude - region.span.longitudeDelta / 2)
        let maxX = xOf(region.center.longitude + region.span.longitudeDelta / 2)
        let minY = yOf(maxLat)
        let maxY = yOf(minLat)
        return (min(minX, maxX)...max(minX, maxX), min(minY, maxY)...max(minY, maxY))
    }

    static func normalizedZoomRange(minZoom: Int, maxZoom: Int) -> (min: Int, max: Int) {
        (min(minZoom, maxZoom), max(minZoom, maxZoom))
    }

    static func areaSquareKilometers(for region: MKCoordinateRegion) -> Double {
        OfflineRoutingDownloader.areaSquareKilometers(
            centerLatitude: region.center.latitude,
            spanLatitude: region.span.latitudeDelta,
            spanLongitude: region.span.longitudeDelta
        )
    }

    static func canDownload(region: MKCoordinateRegion, minZoom: Int, maxZoom: Int) -> Bool {
        let zoom = normalizedZoomRange(minZoom: minZoom, maxZoom: maxZoom)
        guard tileCount(for: region, minZoom: zoom.min, maxZoom: zoom.max) <= maxTilesPerRegion else { return false }
        return areaSquareKilometers(for: region) <= maxRoutingAreaSquareKilometers
    }

    // MARK: Téléchargement d'une région (tuiles + réseau routier + limitations)

    func downloadRegion(name: String, region: MKCoordinateRegion, minZoom: Int = 8, maxZoom: Int = 14) {
        guard !isDownloading else { return }
        let zoom = Self.normalizedZoomRange(minZoom: minZoom, maxZoom: maxZoom)
        let total = Self.tileCount(for: region, minZoom: zoom.min, maxZoom: zoom.max)
        guard total > 0, total <= Self.maxTilesPerRegion else {
            downloadStatusText = "Zone trop grande : réduis la zone ou le zoom max (\(total) tuiles, max \(Self.maxTilesPerRegion))."
            return
        }
        guard Self.areaSquareKilometers(for: region) <= Self.maxRoutingAreaSquareKilometers else {
            downloadStatusText = "Zone trop grande pour le réseau routier hors ligne : réduis la zone (max \(Int(Self.maxRoutingAreaSquareKilometers)) km²)."
            return
        }
        let displayName = name.isEmpty ? "Région" : name
        isDownloading = true
        downloadProgress = 0
        downloadStatusText = "Préparation…"
        completingRegionID = nil

        downloadTask = Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            let regionID = UUID()
            let dir = self.rootDirectory.appendingPathComponent(regionID.uuidString, isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

            var record = OfflineMapRegion(
                id: regionID,
                name: displayName,
                centerLatitude: region.center.latitude,
                centerLongitude: region.center.longitude,
                spanLatitude: region.span.latitudeDelta,
                spanLongitude: region.span.longitudeDelta,
                minZoom: zoom.min,
                maxZoom: zoom.max,
                tileCount: 0,
                bytesOnDisk: 0,
                createdAt: Date()
            )

            // 1) TOUTES les tuiles de la zone, sur toute la plage de zoom (aucune troncature).
            var jobs: [(z: Int, x: Int, y: Int)] = []
            jobs.reserveCapacity(total)
            for z in zoom.min...zoom.max {
                let range = Self.tileRange(for: region, zoom: z)
                for x in range.x {
                    for y in range.y {
                        jobs.append((z, x, y))
                    }
                }
            }
            let tileOutcome = await Self.downloadTiles(jobs: jobs, into: dir) { done, tileTotal, failures in
                await MainActor.run {
                    self.downloadProgress = 0.6 * Double(done) / Double(max(1, tileTotal))
                    self.downloadStatusText = failures > 0
                        ? "Tuiles \(done)/\(tileTotal) (\(failures) indisponibles)"
                        : "Tuiles \(done)/\(tileTotal)"
                }
            }
            if Task.isCancelled {
                try? FileManager.default.removeItem(at: dir)
                await MainActor.run {
                    self.isDownloading = false
                    self.downloadStatusText = "Téléchargement annulé"
                }
                return
            }

            // 2) Réseau routier complet (rues, chemins, sens uniques, limitations) : itinéraires hors ligne.
            let routingURL = dir.appendingPathComponent("routing.bin")
            var routingResult: OfflineRoutingDownloadResult?
            var routingErrorText: String?
            do {
                let result = try await OfflineRoutingDownloader.download(region: record, to: routingURL) { value, text in
                    await MainActor.run {
                        self.downloadProgress = 0.6 + 0.38 * value
                        self.downloadStatusText = text
                    }
                }
                routingResult = result
            } catch is CancellationError {
                try? FileManager.default.removeItem(at: dir)
                await MainActor.run {
                    self.isDownloading = false
                    self.downloadStatusText = "Téléchargement annulé"
                }
                return
            } catch {
                routingErrorText = error.localizedDescription
            }
            if Task.isCancelled {
                try? FileManager.default.removeItem(at: dir)
                await MainActor.run {
                    self.isDownloading = false
                    self.downloadStatusText = "Téléchargement annulé"
                }
                return
            }

            let tileCount = jobs.count - tileOutcome.failures
            record.tileCount = tileCount
            record.bytesOnDisk = tileOutcome.bytes
            record.routingWayCount = routingResult?.wayCount ?? 0
            record.routingBytes = routingResult?.bytes ?? 0
            let finalText: String
            if tileOutcome.failures == 0, routingResult != nil {
                finalText = "Région enregistrée : \(tileCount) tuiles + réseau routier (\(routingResult?.wayCount ?? 0) routes)"
            } else if let routingErrorText {
                finalText = "Région enregistrée (\(tileCount) tuiles) — réseau routier indisponible : \(routingErrorText). Utilise « Compléter » pour réessayer."
            } else if tileOutcome.failures > 0 {
                finalText = "Région enregistrée — \(tileOutcome.failures) tuiles indisponibles. Utilise « Compléter » pour réessayer."
            } else {
                finalText = "Région enregistrée (\(tileCount) tuiles)"
            }
            await MainActor.run {
                self.regions.append(record)
                self.saveIndex()
                self.isDownloading = false
                self.downloadProgress = 1
                self.downloadStatusText = finalText
                LogManager.shared.addInfoLog("Cartes hors ligne : région « \(record.name) » enregistrée (\(tileCount) tuiles, \(record.routingWayCount ?? 0) routes hors ligne)")
            }
        }
    }

    /// Complète une zone déjà enregistrée : tuiles manquantes + réseau routier s'il manque.
    func completeRegion(_ region: OfflineMapRegion) {
        guard !isDownloading else { return }
        isDownloading = true
        completingRegionID = region.id
        downloadProgress = 0
        downloadStatusText = "Complément de « \(region.name) »…"
        downloadTask = Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            let dir = self.rootDirectory.appendingPathComponent(region.id.uuidString, isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let zoom = Self.normalizedZoomRange(minZoom: region.minZoom, maxZoom: region.maxZoom)
            var missingTiles: [(z: Int, x: Int, y: Int)] = []
            for z in zoom.min...zoom.max {
                let range = Self.tileRange(for: region.coordinateRegion, zoom: z)
                for x in range.x {
                    for y in range.y {
                        let fileURL = dir.appendingPathComponent("\(z)-\(x)-\(y).png")
                        let size = ((try? FileManager.default.attributesOfItem(atPath: fileURL.path))?[.size] as? NSNumber)?.int64Value ?? 0
                        if size > 0 { continue }
                        missingTiles.append((z, x, y))
                    }
                }
            }
            var tileFailures = 0
            if !missingTiles.isEmpty {
                let outcome = await Self.downloadTiles(jobs: missingTiles, into: dir) { done, tileTotal, failures in
                    await MainActor.run {
                        self.downloadProgress = 0.4 * Double(done) / Double(max(1, tileTotal))
                        self.downloadStatusText = "Tuiles manquantes \(done)/\(tileTotal)" + (failures > 0 ? " (\(failures) indisponibles)" : "")
                    }
                }
                tileFailures = outcome.failures
            }
            if Task.isCancelled {
                await MainActor.run {
                    self.isDownloading = false
                    self.completingRegionID = nil
                    self.downloadStatusText = "Complément annulé"
                }
                return
            }
            let routingURL = dir.appendingPathComponent("routing.bin")
            var wayCount = region.routingWayCount ?? 0
            var routingBytes = region.routingBytes ?? 0
            var routingError: String?
            let routingExists = FileManager.default.fileExists(atPath: routingURL.path)
            if wayCount == 0 || !routingExists {
                do {
                    let result = try await OfflineRoutingDownloader.download(region: region, to: routingURL) { value, text in
                        await MainActor.run {
                            self.downloadProgress = 0.4 + 0.58 * value
                            self.downloadStatusText = text
                        }
                    }
                    wayCount = result.wayCount
                    routingBytes = result.bytes
                } catch is CancellationError {
                    await MainActor.run {
                        self.isDownloading = false
                        self.completingRegionID = nil
                        self.downloadStatusText = "Complément annulé"
                    }
                    return
                } catch {
                    routingError = error.localizedDescription
                }
            }
            var count = 0
            var bytes: Int64 = 0
            if let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey]) {
                for file in files where file.pathExtension.lowercased() == "png" {
                    count += 1
                    bytes += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                }
            }
            await MainActor.run {
                if let index = self.regions.firstIndex(where: { $0.id == region.id }) {
                    self.regions[index].tileCount = count
                    self.regions[index].bytesOnDisk = bytes
                    self.regions[index].routingWayCount = wayCount
                    self.regions[index].routingBytes = routingBytes
                }
                self.saveIndex()
                self.isDownloading = false
                self.completingRegionID = nil
                self.downloadProgress = 1
                if let routingError {
                    self.downloadStatusText = "Complément terminé (\(count) tuiles) — réseau routier indisponible : \(routingError)"
                } else if tileFailures > 0 {
                    self.downloadStatusText = "Complément terminé — \(tileFailures) tuiles indisponibles"
                } else {
                    self.downloadStatusText = "Complément terminé : zone prête hors ligne (\(count) tuiles, \(wayCount) routes)"
                }
                LogManager.shared.addInfoLog("Cartes hors ligne : complément « \(region.name) » (\(count) tuiles, \(wayCount) routes hors ligne)")
            }
        }
    }

    func cancelDownload() {
        downloadTask?.cancel()
        downloadTask = nil
        isDownloading = false
        completingRegionID = nil
        downloadStatusText = "Téléchargement annulé"
    }

    static func fetchTile(z: Int, x: Int, y: Int) async -> Data? {
        let urlString = "https://tile.openstreetmap.org/\(z)/\(x)/\(y).png"
        guard let url = URL(string: urlString) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("Notes-iOS/3.5.6 (simulation GPS; usage personnel)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            return data
        } catch {
            return nil
        }
    }

    /// 2 nouveaux essais par tuile (réseau instable) : aucune tuile ne manque par hasard.
    static func fetchTileWithRetry(z: Int, x: Int, y: Int) async -> Data? {
        for attempt in 0..<3 {
            if Task.isCancelled { return nil }
            if let data = await fetchTile(z: z, x: x, y: y) { return data }
            if attempt < 2 {
                try? await Task.sleep(nanoseconds: UInt64(attempt + 1) * 600_000_000)
            }
        }
        return nil
    }

    /// Télécharge une liste de tuiles (4 en parallèle) dans le dossier de la zone.
    static func downloadTiles(
        jobs: [(z: Int, x: Int, y: Int)],
        into dir: URL,
        onProgress: @escaping @Sendable (Int, Int, Int) async -> Void
    ) async -> (bytes: Int64, failures: Int) {
        var bytes: Int64 = 0
        var failures = 0
        var done = 0
        let total = jobs.count
        let batchSize = 4
        var index = 0
        while index < jobs.count {
            if Task.isCancelled { break }
            let batch = Array(jobs[index..<min(index + batchSize, jobs.count)])
            let results = await withTaskGroup(of: (Int, Int, Int, Data?).self) { group -> [(Int, Int, Int, Data?)] in
                for job in batch {
                    group.addTask {
                        (job.z, job.x, job.y, await Self.fetchTileWithRetry(z: job.z, x: job.x, y: job.y))
                    }
                }
                var collected: [(Int, Int, Int, Data?)] = []
                for await item in group { collected.append(item) }
                return collected
            }
            for (z, x, y, data) in results {
                if let data {
                    try? data.write(to: dir.appendingPathComponent("\(z)-\(x)-\(y).png"), options: .atomic)
                    bytes += Int64(data.count)
                } else {
                    failures += 1
                }
                done += 1
            }
            index += batch.count
            await onProgress(done, total, failures)
        }
        return (bytes, failures)
    }

    // MARK: Suppression

    func deleteRegion(_ region: OfflineMapRegion) {
        let dir = rootDirectory.appendingPathComponent(region.id.uuidString, isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        regions.removeAll { $0.id == region.id }
        saveIndex()
    }

    func totalBytesOnDisk() -> Int64 {
        regions.reduce(0) { $0 + $1.bytesOnDisk + ($1.routingBytes ?? 0) }
    }

    // MARK: Lecture d'une tuile (cache)

    private func tileData(for region: OfflineMapRegion, z: Int, x: Int, y: Int) -> Data? {
        let dir = rootDirectory.appendingPathComponent(region.id.uuidString, isDirectory: true)
        let url = dir.appendingPathComponent("\(z)-\(x)-\(y).png")
        if let data = try? Data(contentsOf: url), !data.isEmpty {
            return data
        }
        return nil
    }

    func cachedTileData(z: Int, x: Int, y: Int) -> Data? {
        // Tuile exacte dans un pack (la tuile appartient à la région qui la contient).
        for region in regions {
            let range = Self.tileRange(for: region.coordinateRegion, zoom: z)
            guard range.x.contains(x), range.y.contains(y), z >= region.minZoom, z <= region.maxZoom else { continue }
            if let data = tileData(for: region, z: z, x: x, y: y) {
                return data
            }
        }
        // Hors plage de zoom : sur-zoom (z > maxZoom) ou sous-zoom (z < minZoom)
        // à partir des tuiles téléchargées — la carte reste lisible en mode avion.
        for region in regions {
            if z > region.maxZoom {
                let scale = z - region.maxZoom
                guard scale > 0, scale <= 6 else { continue }
                let parentX = x >> scale
                let parentY = y >> scale
                let range = Self.tileRange(for: region.coordinateRegion, zoom: region.maxZoom)
                guard range.x.contains(parentX), range.y.contains(parentY) else { continue }
                guard let parent = tileData(for: region, z: region.maxZoom, x: parentX, y: parentY) else { continue }
                if let data = Self.scaledTileData(from: parent, scale: scale, subX: x - (parentX << scale), subY: y - (parentY << scale)) {
                    return data
                }
            } else if z < region.minZoom {
                let scale = region.minZoom - z
                guard scale > 0, scale <= 3 else { continue }
                if let data = composedTileData(region: region, scale: scale, x: x, y: y) {
                    return data
                }
            }
        }
        return nil
    }

    /// Découpe la tuile parente (zoom max) et l'agrandit pour le zoom demandé.
    static func scaledTileData(from parent: Data, scale: Int, subX: Int, subY: Int) -> Data? {
        guard let image = UIImage(data: parent), let cgImage = image.cgImage else { return nil }
        let factor = CGFloat(1 << scale)
        let side = CGFloat(cgImage.width) / factor
        let rect = CGRect(x: CGFloat(subX) * side, y: CGFloat(subY) * side, width: side, height: side)
        guard let cropped = cgImage.cropping(to: rect) else { return nil }
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256))
        let scaled = renderer.image { _ in
            UIImage(cgImage: cropped).draw(in: CGRect(x: 0, y: 0, width: 256, height: 256))
        }
        return scaled.pngData()
    }

    /// Assemble la tuile demandée (zoom < zoom min) à partir des tuiles enfants.
    private func composedTileData(region: OfflineMapRegion, scale: Int, x: Int, y: Int) -> Data? {
        let factor = 1 << scale
        let baseX = x << scale
        let baseY = y << scale
        let range = Self.tileRange(for: region.coordinateRegion, zoom: region.minZoom)
        let childSide = CGFloat(256) / CGFloat(factor)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256))
        var drew = false
        let image = renderer.image { _ in
            for dy in 0..<factor {
                for dx in 0..<factor {
                    let childX = baseX + dx
                    let childY = baseY + dy
                    guard range.x.contains(childX), range.y.contains(childY),
                          let data = self.tileData(for: region, z: region.minZoom, x: childX, y: childY),
                          let child = UIImage(data: data) else { continue }
                    child.draw(in: CGRect(x: CGFloat(dx) * childSide, y: CGFloat(dy) * childSide, width: childSide, height: childSide))
                    drew = true
                }
            }
        }
        return drew ? image.pngData() : nil
    }

    var hasAnyRegion: Bool { !regions.isEmpty }
}

// MARK: - Overlay tuiles (disque → réseau)

final class HybridTileOverlay: MKTileOverlay {
    private let store = OfflineMapStore.shared
    private let memoryCache = NSCache<NSString, NSData>()

    override func loadTile(
        at path: MKTileOverlayPath,
        result: @escaping (Data?, Error?) -> Void
    ) {
        let key = "\(path.z)-\(path.x)-\(path.y)" as NSString
        if let cached = memoryCache.object(forKey: key) {
            result(cached as Data, nil)
            return
        }
        if let data = store.cachedTileData(z: path.z, x: path.x, y: path.y) {
            memoryCache.setObject(data as NSData, forKey: key)
            result(data, nil)
            return
        }
        // En ligne : tuile OpenStreetMap (mise en cache pour la prochaine fois).
        Task.detached(priority: .utility) { [weak self] in
            guard let self else { return result(nil, nil) }
            if let data = await OfflineMapStore.fetchTile(z: path.z, x: path.x, y: path.y) {
                self.memoryCache.setObject(data as NSData, forKey: key)
                result(data, nil)
            } else {
                result(nil, nil)
            }
        }
    }
}

// MARK: - Annotation typée

final class NoteMapAnnotation: MKPointAnnotation {
    let kind: String
    init(kind: String) {
        self.kind = kind
        super.init()
    }
}

// MARK: - Carte Note's (UIViewRepresentable — iOS 15)

/// Carte MKMapView avec tuiles hors ligne, épingles et itinéraire.
/// Remplace l'API SwiftUI Map (iOS 17) pour rester compatible iOS 15.
struct NoteMapView: UIViewRepresentable {
    /// Épingle choisie par l'utilisateur (nouveau point à simuler).
    var pinCoordinate: CLLocationCoordinate2D?
    /// Position réellement simulée sur l'appareil (peut différer de l'épingle choisie).
    var activeCoordinate: CLLocationCoordinate2D? = nil
    var routePolyline: MKPolyline?
    var routeStart: CLLocationCoordinate2D?
    var routeEnd: CLLocationCoordinate2D?
    var routeCurrent: CLLocationCoordinate2D?
    var showsOfflineTiles: Bool = true
    var focusRegion: MKCoordinateRegion?
    var focusToken: Int = 0
    var onTap: ((CLLocationCoordinate2D) -> Void)?
    var onRegionChange: ((MKCoordinateRegion) -> Void)?

    static let pinIdentifier = "notesPin"
    static let activeIdentifier = "notesActive"
    static let startIdentifier = "notesStart"
    static let endIdentifier = "notesEnd"
    static let currentIdentifier = "notesCurrent"

    static func sameCoordinate(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Bool {
        abs(a.latitude - b.latitude) < 1e-7 && abs(a.longitude - b.longitude) < 1e-7
    }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsCompass = true
        map.showsUserLocation = false
        map.isRotateEnabled = false
        map.mapType = .standard
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.numberOfTapsRequired = 1
        map.addGestureRecognizer(tap)
        if showsOfflineTiles {
            let overlay = HybridTileOverlay()
            overlay.tileSize = CGSize(width: 256, height: 256)
            map.addOverlay(overlay, level: .aboveLabels)
        }
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.syncAnnotations(on: map)
        context.coordinator.syncRoute(on: map)

        if let region = focusRegion, context.coordinator.lastFocusToken != focusToken {
            context.coordinator.lastFocusToken = focusToken
            map.setRegion(region, animated: true)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: NoteMapView
        var lastFocusToken = -1

        init(parent: NoteMapView) {
            self.parent = parent
        }

        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
            parent.onRegionChange?(mapView.region)
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let map = gesture.view as? MKMapView else { return }
            let point = gesture.location(in: map)
            let coordinate = map.convert(point, toCoordinateFrom: map)
            parent.onTap?(coordinate)
        }

        func syncAnnotations(on map: MKMapView) {
            var desired: [NoteMapAnnotation] = []
            func make(_ coordinate: CLLocationCoordinate2D, _ identifier: String, _ title: String) {
                let a = NoteMapAnnotation(kind: identifier)
                a.coordinate = coordinate
                a.title = title
                desired.append(a)
            }
            if parent.isRouteMode {
                if let c = parent.routeStart { make(c, NoteMapView.startIdentifier, "Départ") }
                if let c = parent.routeEnd { make(c, NoteMapView.endIdentifier, "Arrivée") }
                if let c = parent.routeCurrent { make(c, NoteMapView.currentIdentifier, "Position simulée") }
            } else {
                let selected = parent.pinCoordinate
                let active = parent.activeCoordinate
                let sameSpot: Bool = {
                    guard let selected, let active else { return false }
                    return NoteMapView.sameCoordinate(selected, active)
                }()
                if let c = active { make(c, NoteMapView.activeIdentifier, "Position active") }
                if let c = selected, !sameSpot { make(c, NoteMapView.pinIdentifier, "Nouvelle position") }
            }
            let existing = map.annotations.compactMap { $0 as? NoteMapAnnotation }
            let existingKeys = existing.map { "\($0.coordinate.latitude),\($0.coordinate.longitude),\($0.kind)" }
            let desiredKeys = desired.map { "\($0.coordinate.latitude),\($0.coordinate.longitude),\($0.kind)" }
            if existingKeys != desiredKeys {
                map.removeAnnotations(existing)
                map.addAnnotations(desired)
            }
        }

        func syncRoute(on map: MKMapView) {
            let routeOverlays = map.overlays.filter { $0 is MKPolyline }
            if let line = parent.routePolyline {
                // Identité de l'objet (pas seulement le nombre de points) : un
                // itinéraire recalculé avec autant de points doit se redessiner.
                if routeOverlays.count != 1 || (routeOverlays.first as? MKPolyline) !== line {
                    map.removeOverlays(routeOverlays)
                    // Le fond de tuiles (hors ligne / OSM) est au niveau
                    // .aboveLabels : le tracé doit être AU-DESSUS de lui, sinon
                    // les tuiles opaques le cachent complètement.
                    let tiles = map.overlays(in: .aboveLabels).filter { !($0 is MKPolyline) }
                    if let top = tiles.last {
                        // insertOverlay(_:above:) place l'overlay dans le niveau
                        // .aboveLabels, juste au-dessus de la tuile de fond.
                        map.insertOverlay(line, above: top)
                    } else {
                        map.addOverlay(line, level: .aboveLabels)
                    }
                }
            } else if !routeOverlays.isEmpty {
                map.removeOverlays(routeOverlays)
            }
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let tile = overlay as? MKTileOverlay {
                return MKTileOverlayRenderer(tileOverlay: tile)
            }
            if let line = overlay as? MKPolyline {
                let renderer = MKPolylineRenderer(polyline: line)
                renderer.strokeColor = UIColor.systemBlue
                renderer.lineWidth = 6
                renderer.lineCap = .round
                renderer.lineJoin = .round
                return renderer
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let point = annotation as? NoteMapAnnotation else { return nil }
            let kind = point.kind
            let identifier = "notes.annotation.\(kind)"
            let view = (mapView.dequeueReusableAnnotationView(withIdentifier: identifier) as? MKMarkerAnnotationView)
                ?? MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: identifier)
            view.annotation = annotation
            view.canShowCallout = false
            switch kind {
            case NoteMapView.startIdentifier:
                view.markerTintColor = .systemGreen
                view.glyphImage = UIImage(systemName: "play.fill")
            case NoteMapView.endIdentifier:
                view.markerTintColor = .systemRed
                view.glyphImage = UIImage(systemName: "flag.fill")
            case NoteMapView.currentIdentifier:
                view.markerTintColor = .systemBlue
                view.glyphImage = UIImage(systemName: "location.fill")
            case NoteMapView.activeIdentifier:
                view.markerTintColor = .systemBlue
                view.glyphImage = UIImage(systemName: "location.fill")
            default:
                view.markerTintColor = .systemRed
                view.glyphImage = UIImage(systemName: "mappin")
            }
            return view
        }
    }
}

extension NoteMapView {
    /// Indique à la carte qu'elle affiche un itinéraire (utilisée par syncAnnotations).
    var isRouteMode: Bool { routePolyline != nil || routeStart != nil || routeEnd != nil }
}
