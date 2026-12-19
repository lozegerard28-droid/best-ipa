//
//  OfflineMapStore.swift
//  Note's (StikKit)
//
//  Cartes hors ligne : packs de tuiles téléchargeables à l'avance (zoom 8–14),
//  stockés sur disque et servis même en mode avion. Overlay hybride :
//  disque → mémoire → réseau. Données © OpenStreetMap contributors (ODbL).
//

import Foundation
import MapKit
import SwiftUI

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

    var coordinateRegion: MKCoordinateRegion {
        MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: centerLatitude, longitude: centerLongitude),
            span: MKCoordinateSpan(latitudeDelta: spanLatitude, longitudeDelta: spanLongitude)
        )
    }
}

// MARK: - Gestionnaire (ObservableObject)

final class OfflineMapStore: ObservableObject {
    static let shared = OfflineMapStore()

    @Published private(set) var regions: [OfflineMapRegion] = []
    @Published private(set) var isDownloading = false
    @Published private(set) var downloadProgress: Double = 0
    @Published private(set) var downloadStatusText: String = ""

    private let indexURL: URL
    private let rootDirectory: URL
    private var downloadTask: Task<Void, Never>?

    static let maxTilesPerRegion = 2600
    private let tileSize: Int = 256

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let base = support.appendingPathComponent("OfflineMaps", isDirectory: true)
        rootDirectory = base
        indexURL = base.appendingPathComponent("index.json")
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        loadIndex()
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

    static func canDownload(region: MKCoordinateRegion, minZoom: Int, maxZoom: Int) -> Bool {
        tileCount(for: region, minZoom: minZoom, maxZoom: maxZoom) <= maxTilesPerRegion
    }

    // MARK: Téléchargement d'une région

    func downloadRegion(name: String, region: MKCoordinateRegion, minZoom: Int = 8, maxZoom: Int = 14) {
        guard !isDownloading else { return }
        isDownloading = true
        downloadProgress = 0
        downloadStatusText = "Préparation…"

        downloadTask = Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            let regionID = UUID()
            let dir = self.rootDirectory.appendingPathComponent(regionID.uuidString, isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

            var jobs: [(z: Int, x: Int, y: Int)] = []
            for z in minZoom...maxZoom {
                let range = Self.tileRange(for: region, zoom: z)
                for x in range.x {
                    for y in range.y {
                        jobs.append((z, x, y))
                        if jobs.count > Self.maxTilesPerRegion { break }
                    }
                    if jobs.count > Self.maxTilesPerRegion { break }
                }
                if jobs.count > Self.maxTilesPerRegion { break }
            }

            var done = 0
            var bytes: Int64 = 0
            var failures = 0
            let total = jobs.count

            await MainActor.run {
                self.downloadStatusText = "\(total) tuiles…"
            }

            for job in jobs {
                if Task.isCancelled {
                    break
                }
                if let data = await Self.fetchTile(z: job.z, x: job.x, y: job.y) {
                    let fileURL = dir.appendingPathComponent("\(job.z)-\(job.x)-\(job.y).png")
                    try? data.write(to: fileURL, options: .atomic)
                    bytes += Int64(data.count)
                } else {
                    failures += 1
                }
                done += 1
                if done % 12 == 0 || done == total {
                    let progress = Double(done) / Double(max(1, total))
                    let text = failures > 0
                        ? "Tuiles \(done)/\(total) (\(failures) indisponibles)"
                        : "Tuiles \(done)/\(total)"
                    await MainActor.run {
                        self.downloadProgress = progress
                        self.downloadStatusText = text
                    }
                }
            }

            let count = done - failures
            let record = OfflineMapRegion(
                id: regionID,
                name: name.isEmpty ? "Région" : name,
                centerLatitude: region.center.latitude,
                centerLongitude: region.center.longitude,
                spanLatitude: region.span.latitudeDelta,
                spanLongitude: region.span.longitudeDelta,
                minZoom: minZoom,
                maxZoom: maxZoom,
                tileCount: count,
                bytesOnDisk: bytes,
                createdAt: Date()
            )
            await MainActor.run {
                self.regions.append(record)
                self.saveIndex()
                self.isDownloading = false
                self.downloadProgress = 1
                self.downloadStatusText = failures == 0 && count > 0
                    ? "Région enregistrée (\(count) tuiles)"
                    : "Région enregistrée — \(failures) tuiles indisponibles (elles resteront en ligne)"
                LogManager.shared.addInfoLog("Cartes hors ligne : région « \(record.name) » enregistrée (\(count) tuiles)")
            }
        }
    }

    func cancelDownload() {
        downloadTask?.cancel()
        isDownloading = false
        downloadStatusText = "Téléchargement annulé"
    }

    static func fetchTile(z: Int, x: Int, y: Int) async -> Data? {
        let urlString = "https://tile.openstreetmap.org/\(z)/\(x)/\(y).png"
        guard let url = URL(string: urlString) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("Notes-iOS/2.5 (utilisation personnelle)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            return data
        } catch {
            return nil
        }
    }

    // MARK: Suppression

    func deleteRegion(_ region: OfflineMapRegion) {
        let dir = rootDirectory.appendingPathComponent(region.id.uuidString, isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        regions.removeAll { $0.id == region.id }
        saveIndex()
    }

    func totalBytesOnDisk() -> Int64 {
        regions.reduce(0) { $0 + $1.bytesOnDisk }
    }

    // MARK: Lecture d'une tuile (cache)

    func cachedTileData(z: Int, x: Int, y: Int) -> Data? {
        // Recherche dans tous les packs (la tuile appartient à la région qui la contient).
        for region in regions {
            let range = Self.tileRange(for: region.coordinateRegion, zoom: z)
            guard range.x.contains(x), range.y.contains(y), z >= region.minZoom, z <= region.maxZoom else { continue }
            let dir = rootDirectory.appendingPathComponent(region.id.uuidString, isDirectory: true)
            let url = dir.appendingPathComponent("\(z)-\(x)-\(y).png")
            if let data = try? Data(contentsOf: url), !data.isEmpty {
                return data
            }
        }
        return nil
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
