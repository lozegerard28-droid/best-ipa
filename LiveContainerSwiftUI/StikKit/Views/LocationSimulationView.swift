//
//  LocationSimulationView.swift
//  Note's (StikKit)
//
//  Simulation GPS complète : épingle sur carte, recherche, itinéraires
//  (à pied / en voiture), vitesse moyenne variable (km/h, allure ou Auto),
//  distance minimale, routes ou routes et chemins, favoris, import GPX/CSV
//  et cartes hors ligne.
//

import SwiftUI
import MapKit
import UIKit
import UniformTypeIdentifiers

private struct CoordinateSnapshot: Equatable {
    let latitude: Double
    let longitude: Double

    init(_ coordinate: CLLocationCoordinate2D) {
        latitude = coordinate.latitude
        longitude = coordinate.longitude
    }
}

private struct RouteSearchSelection {
    let title: String
    let coordinate: CLLocationCoordinate2D
}

private enum LocationSearchField: Hashable {
    case pin, start, end
}

private enum RouteSpeedSettingsKeys {
    static let entryMode = "notes.gps.speedEntryMode"
    static let speedKmh = "notes.gps.speedKmh"
    static let pace = "notes.gps.pace"
    static let walkingStyle = "notes.gps.walkingStyle"
    static let minDistanceKm = "notes.gps.minDistanceKm"
    static let pathKind = "notes.gps.pathKind"
    static let minSpeedKmh = "notes.gps.minSpeedKmh"
    static let maxSpeedKmh = "notes.gps.maxSpeedKmh"
}

enum RouteTravelMode: String, Codable, CaseIterable {
    case driving, walking, running, cycling

    /// Modes proposés dans l'interface (les modes historiques restent décodables
    /// pour les favoris enregistrés par les versions précédentes).
    static var selectableModes: [RouteTravelMode] { [.walking, .driving] }

    var title: LocalizedStringKey {
        switch self {
        case .driving: return "En voiture"
        case .walking: return "À pied"
        case .running: return "Course"
        case .cycling: return "Vélo"
        }
    }

    var icon: String {
        switch self {
        case .driving: return "car.fill"
        case .walking: return "figure.walk"
        case .running: return "figure.run"
        case .cycling: return "bicycle"
        }
    }

    var transportType: MKDirectionsTransportType {
        switch self {
        case .driving: return .automobile
        case .walking, .running: return .walking
        case .cycling: return .cycling
        }
    }

    var fixedSpeed: CLLocationSpeed? {
        switch self {
        case .driving: return nil
        case .walking: return 3 * 0.44704
        case .running: return 6 * 0.44704
        case .cycling: return 13 * 0.44704
        }
    }
}

private struct RouteSimulationPlan {
    let displayCoordinates: [CLLocationCoordinate2D]
    /// Distance de l'itinéraire simulé (après prolongement éventuel).
    let distance: CLLocationDistance
    /// Durée simulée (plan de vitesse ou estimation avant le plan).
    let expectedTravelTime: TimeInterval
    /// Distance réelle du trajet, sans détour ni prolongement.
    let realDistance: CLLocationDistance
    /// Durée réelle du trajet (service d'itinéraire), sans vitesse simulée.
    let realDuration: TimeInterval
}

private enum RouteSimulationDefaults {
    static let pathSamplingDistance: CLLocationDistance = 10
    static let playbackTickInterval: TimeInterval = 0.5
    static let minimumSpeedMetersPerSecond: CLLocationSpeed = 1.0
    static let importedRouteFallbackSpeedMetersPerSecond: CLLocationSpeed = 13.4
}

private struct RoutePlaybackSample {
    let coordinate: CLLocationCoordinate2D
    let delayFromPrevious: TimeInterval
    let distanceAlongRoute: CLLocationDistance
}

struct OpenStreetMapWay {
    let geometry: [CLLocationCoordinate2D]
    let speedLimitMetersPerSecond: CLLocationSpeed
}

private enum OpenStreetMapSpeedLimitService {
    static let endpoint = URL(string: "https://overpass-api.de/api/interpreter")!
    static let copyrightURL = URL(string: "https://www.openstreetmap.org/copyright")!
    static let boundingBoxPaddingDegrees = 0.0015
    static let nearestWayThreshold: CLLocationDistance = 40
    static let maximumProximityPoints = 48
}

private struct OverpassResponse: Decodable {
    let elements: [Element]

    struct Element: Decodable {
        let tags: [String: String]?
        let geometry: [Coordinate]?
    }

    struct Coordinate: Decodable {
        let lat: Double
        let lon: Double
    }
}

private extension MKPolyline {
    var coordinateArray: [CLLocationCoordinate2D] {
        var coordinates = [CLLocationCoordinate2D](
            repeating: CLLocationCoordinate2D(latitude: 0, longitude: 0),
            count: pointCount
        )
        getCoordinates(&coordinates, range: NSRange(location: 0, length: pointCount))
        return coordinates
    }
}

private func interpolateCoordinate(
    from start: CLLocationCoordinate2D,
    to end: CLLocationCoordinate2D,
    fraction: Double
) -> CLLocationCoordinate2D {
    CLLocationCoordinate2D(
        latitude: start.latitude + ((end.latitude - start.latitude) * fraction),
        longitude: start.longitude + ((end.longitude - start.longitude) * fraction)
    )
}

private func sampledRouteCoordinates(
    from coordinates: [CLLocationCoordinate2D],
    targetDistance: CLLocationDistance
) -> [CLLocationCoordinate2D] {
    guard coordinates.count > 1 else { return coordinates }

    var sampled = [coordinates[0]]
    for (start, end) in zip(coordinates, coordinates.dropFirst()) {
        let distance = CLLocation(latitude: start.latitude, longitude: start.longitude)
            .distance(from: CLLocation(latitude: end.latitude, longitude: end.longitude))
        let segmentCount = max(1, Int(ceil(distance / targetDistance)))
        for index in 1...segmentCount {
            let point = interpolateCoordinate(
                from: start,
                to: end,
                fraction: Double(index) / Double(segmentCount)
            )
            if sampled.last.map(CoordinateSnapshot.init) != CoordinateSnapshot(point) {
                sampled.append(point)
            }
        }
    }

    return sampled
}

private func midpointCoordinate(
    from start: CLLocationCoordinate2D,
    to end: CLLocationCoordinate2D
) -> CLLocationCoordinate2D {
    interpolateCoordinate(from: start, to: end, fraction: 0.5)
}

private func distanceAlong(_ coordinates: [CLLocationCoordinate2D]) -> CLLocationDistance {
    zip(coordinates, coordinates.dropFirst()).reduce(0) { total, pair in
        total + CLLocation(latitude: pair.0.latitude, longitude: pair.0.longitude)
            .distance(from: CLLocation(latitude: pair.1.latitude, longitude: pair.1.longitude))
    }
}

private func distanceFromPoint(
    _ point: MKMapPoint,
    toSegmentFrom start: MKMapPoint,
    to end: MKMapPoint
) -> CLLocationDistance {
    let dx = end.x - start.x
    let dy = end.y - start.y

    guard dx != 0 || dy != 0 else {
        return point.distance(to: start)
    }

    let projection = max(0, min(1, ((point.x - start.x) * dx + (point.y - start.y) * dy) / ((dx * dx) + (dy * dy))))
    let projectedPoint = MKMapPoint(
        x: start.x + (dx * projection),
        y: start.y + (dy * projection)
    )
    return point.distance(to: projectedPoint)
}

private func parseSpeedLimitMetersPerSecond(from rawValue: String) -> CLLocationSpeed? {
    let normalized = rawValue
        .lowercased()
        .split(separator: ";")
        .first?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

    guard !normalized.isEmpty else { return nil }
    guard normalized != "none",
          normalized != "signals",
          normalized != "implicit",
          normalized != "walk" else {
        return nil
    }

    let scanner = Scanner(string: normalized)
    guard let numericValue = scanner.scanDouble() else { return nil }

    if normalized.contains("mph") {
        return numericValue * 0.44704
    }
    if normalized.contains("knot") {
        return numericValue * 0.514444
    }

    return numericValue / 3.6
}

private func speedLimitMetersPerSecond(from tags: [String: String]) -> CLLocationSpeed? {
    if let maxspeed = tags["maxspeed"],
       let parsed = parseSpeedLimitMetersPerSecond(from: maxspeed) {
        return parsed
    }

    let directionalValues = [
        tags["maxspeed:forward"],
        tags["maxspeed:backward"]
    ]
        .compactMap { $0 }
        .compactMap(parseSpeedLimitMetersPerSecond(from:))

    guard !directionalValues.isEmpty else { return nil }
    return directionalValues.min()
}

private func overpassQuery(for coordinates: [CLLocationCoordinate2D]) -> String? {
    guard let first = coordinates.first else { return nil }
    let locale = Locale(identifier: "en_US_POSIX")
    let filter: String

    if coordinates.count <= OpenStreetMapSpeedLimitService.maximumProximityPoints {
        let route = coordinates.map {
            String(format: "%.6f,%.6f", locale: locale, $0.latitude, $0.longitude)
        }.joined(separator: ",")
        filter = "around:\(Int(OpenStreetMapSpeedLimitService.nearestWayThreshold) + 10),\(route)"
    } else {
        var minLatitude = first.latitude
        var maxLatitude = first.latitude
        var minLongitude = first.longitude
        var maxLongitude = first.longitude

        for coordinate in coordinates.dropFirst() {
            minLatitude = min(minLatitude, coordinate.latitude)
            maxLatitude = max(maxLatitude, coordinate.latitude)
            minLongitude = min(minLongitude, coordinate.longitude)
            maxLongitude = max(maxLongitude, coordinate.longitude)
        }

        let padding = OpenStreetMapSpeedLimitService.boundingBoxPaddingDegrees
        filter = String(format: "%.6f,%.6f,%.6f,%.6f", locale: locale,
                        minLatitude - padding, minLongitude - padding,
                        maxLatitude + padding, maxLongitude + padding)
    }

    return """
    [out:json][timeout:20];
    (
      way(\(filter))[highway][maxspeed];
      way(\(filter))[highway]["maxspeed:forward"];
      way(\(filter))[highway]["maxspeed:backward"];
    );
    out geom;
    """
}

/// Limitations de vitesse : Overpass en ligne, sinon les voies du réseau
/// routier téléchargé avec la carte (mode avion).
private func fetchOpenStreetMapWays(for coordinates: [CLLocationCoordinate2D]) async throws -> [OpenStreetMapWay] {
    if let online = try? await fetchOpenStreetMapWaysOnline(for: coordinates), !online.isEmpty {
        return online
    }
    return await OfflineRouteEngine.shared.speedLimitWays(covering: coordinates, regions: OfflineMapStore.shared.regions)
}

private func fetchOpenStreetMapWaysOnline(for coordinates: [CLLocationCoordinate2D]) async throws -> [OpenStreetMapWay] {
    guard let query = overpassQuery(for: coordinates) else { return [] }

    var components = URLComponents(url: OpenStreetMapSpeedLimitService.endpoint, resolvingAgainstBaseURL: false)
    components?.queryItems = [URLQueryItem(name: "data", value: query)]
    guard let url = components?.url else { return [] }

    let (data, response) = try await URLSession.shared.data(from: url)

    if let httpResponse = response as? HTTPURLResponse,
       !(200...299).contains(httpResponse.statusCode) {
        throw NSError(
            domain: "NotesVitessesOSM",
            code: httpResponse.statusCode,
            userInfo: [NSLocalizedDescriptionKey: "Overpass a répondu HTTP \(httpResponse.statusCode)."]
        )
    }

    let decoded = try JSONDecoder().decode(OverpassResponse.self, from: data)
    return decoded.elements.compactMap { element in
        guard let tags = element.tags,
              let speedLimit = speedLimitMetersPerSecond(from: tags),
              let geometry = element.geometry?.map({ CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }),
              geometry.count > 1 else {
            return nil
        }

        return OpenStreetMapWay(
            geometry: geometry,
            speedLimitMetersPerSecond: speedLimit
        )
    }
}

private func nearestSpeedLimit(
    forSegmentFrom start: CLLocationCoordinate2D,
    to end: CLLocationCoordinate2D,
    using ways: [OpenStreetMapWay]
) -> CLLocationSpeed? {
    let midpoint = MKMapPoint(midpointCoordinate(from: start, to: end))
    var bestMatch: (speed: CLLocationSpeed, distance: CLLocationDistance)?

    for way in ways {
        for (wayStart, wayEnd) in zip(way.geometry, way.geometry.dropFirst()) {
            let candidateDistance = distanceFromPoint(
                midpoint,
                toSegmentFrom: MKMapPoint(wayStart),
                to: MKMapPoint(wayEnd)
            )

            if bestMatch == nil || candidateDistance < bestMatch!.distance {
                bestMatch = (way.speedLimitMetersPerSecond, candidateDistance)
            }
        }
    }

    guard let bestMatch,
          bestMatch.distance <= OpenStreetMapSpeedLimitService.nearestWayThreshold else {
        return nil
    }

    return bestMatch.speed
}

private func buildPlaybackSamples(
    from displayCoordinates: [CLLocationCoordinate2D],
    speedWays: [OpenStreetMapWay],
    configuration: RouteSpeedConfiguration,
    savedSegmentSpeeds: [CLLocationSpeed]?,
    onProgress: @Sendable (Int) async -> Void
) async -> (samples: [RoutePlaybackSample], segmentSpeeds: [CLLocationSpeed]?, speedPlan: RouteSpeedPlan?) {
    guard let firstCoordinate = displayCoordinates.first else { return ([], nil, nil) }
    let segmentCount = displayCoordinates.count - 1
    guard segmentCount > 0 else {
        let single = RoutePlaybackSample(coordinate: firstCoordinate, delayFromPrevious: 0, distanceAlongRoute: 0)
        return ([single], nil, nil)
    }

    var lastReportedPercent = -1
    var segmentDistances: [CLLocationDistance] = []
    segmentDistances.reserveCapacity(segmentCount)
    var speedLimits: [CLLocationSpeed?] = []
    speedLimits.reserveCapacity(segmentCount)

    for (index, (start, end)) in zip(displayCoordinates, displayCoordinates.dropFirst()).enumerated() {
        guard !Task.isCancelled else { return ([], nil, nil) }
        let percent = index * 100 / segmentCount
        if percent != lastReportedPercent {
            lastReportedPercent = percent
            await onProgress(percent)
        }
        let segmentDistance = CLLocation(latitude: start.latitude, longitude: start.longitude)
            .distance(from: CLLocation(latitude: end.latitude, longitude: end.longitude))
        segmentDistances.append(segmentDistance)
        if configuration.isDriving {
            let saved: CLLocationSpeed? = {
                guard let savedSegmentSpeeds, index < savedSegmentSpeeds.count else { return nil }
                return savedSegmentSpeeds[index]
            }()
            speedLimits.append(saved ?? nearestSpeedLimit(forSegmentFrom: start, to: end, using: speedWays))
        } else {
            speedLimits.append(nil)
        }
    }

    guard !Task.isCancelled else { return ([], nil, nil) }
    guard segmentDistances.contains(where: { $0 > 0.01 }) else {
        let single = RoutePlaybackSample(coordinate: firstCoordinate, delayFromPrevious: 0, distanceAlongRoute: 0)
        return ([single], nil, nil)
    }

    let plan = RouteSpeedSimulator.makePlan(
        segmentDistances: segmentDistances,
        speedLimits: speedLimits,
        configuration: configuration
    )

    var samples = [RoutePlaybackSample(coordinate: firstCoordinate, delayFromPrevious: 0, distanceAlongRoute: 0)]
    var distanceBeforeSegment = 0.0

    for (index, (start, end)) in zip(displayCoordinates, displayCoordinates.dropFirst()).enumerated() {
        guard !Task.isCancelled else { return ([], nil, nil) }
        let segmentDistance = segmentDistances[index]
        guard segmentDistance > 0.01 else { continue }
        let speed = max(plan.segmentSpeeds[index], RouteSpeedSimulator.minimumSpeed)
        let segmentTravelTime = segmentDistance / speed
        let segmentStepCount = max(1, Int(ceil(segmentTravelTime / RouteSimulationDefaults.playbackTickInterval)))
        let stepDelay = segmentTravelTime / Double(segmentStepCount)

        for step in 1...segmentStepCount {
            let fraction = Double(step) / Double(segmentStepCount)
            let coordinate = interpolateCoordinate(from: start, to: end, fraction: fraction)
            if samples.last.map({ CoordinateSnapshot($0.coordinate) }) != CoordinateSnapshot(coordinate) {
                samples.append(RoutePlaybackSample(
                    coordinate: coordinate,
                    delayFromPrevious: stepDelay,
                    distanceAlongRoute: distanceBeforeSegment + segmentDistance * fraction
                ))
            }
        }
        distanceBeforeSegment += segmentDistance
    }

    await onProgress(100)
    let storedSpeeds: [CLLocationSpeed]? = configuration.isDriving ? plan.segmentSpeeds : nil
    return (samples, storedSpeeds, plan)
}

private func prefetchRoutePlaybackSamples(
    displayCoordinates: [CLLocationCoordinate2D],
    configuration: RouteSpeedConfiguration,
    fetchRoadSpeeds: Bool,
    savedSegmentSpeeds: [CLLocationSpeed]?,
    onProgress: @Sendable (Int) async -> Void
) async -> (samples: [RoutePlaybackSample], segmentSpeeds: [CLLocationSpeed]?, speedPlan: RouteSpeedPlan?) {
    let speedWays: [OpenStreetMapWay]
    if fetchRoadSpeeds && savedSegmentSpeeds == nil {
        speedWays = (try? await fetchOpenStreetMapWays(for: displayCoordinates)) ?? []
    } else {
        speedWays = []
    }
    guard !Task.isCancelled else { return ([], nil, nil) }
    return await buildPlaybackSamples(
        from: displayCoordinates,
        speedWays: speedWays,
        configuration: configuration,
        savedSegmentSpeeds: savedSegmentSpeeds,
        onProgress: onProgress
    )
}

private enum CoordinateImportError: LocalizedError {
    case emptyFile
    case noCoordinates

    var errorDescription: String? {
        switch self {
        case .emptyFile:
            return "Le fichier sélectionné est vide."
        case .noCoordinates:
            return "No valid coordinates were found. Use GPX, GeoJSON, JSON, CSV, or plain text with latitude and longitude values."
        }
    }
}

private enum CoordinateImportParser {
    static let supportedContentTypes: [UTType] = [
        .plainText,
        .commaSeparatedText,
        .json,
        .xml,
        UTType(filenameExtension: "gpx", conformingTo: .xml) ?? .xml,
        UTType(filenameExtension: "kml", conformingTo: .xml) ?? .xml,
        UTType(filenameExtension: "geojson", conformingTo: .json) ?? .json
    ]

    private enum CoordinateOrder {
        case latitudeLongitude
        case longitudeLatitude
    }

    static func parse(url: URL) throws -> [CLLocationCoordinate2D] {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                url.stopAccessingSecurityScopedResource()
            }
        }

        let data = try Data(contentsOf: url)
        guard !data.isEmpty else { throw CoordinateImportError.emptyFile }

        let fileExtension = url.pathExtension.lowercased()
        if fileExtension == "json" || fileExtension == "geojson" {
            if let coordinates = try? parseJSONCoordinates(from: data),
               !coordinates.isEmpty {
                return coordinates
            }
        }

        if fileExtension == "gpx" || fileExtension == "kml" || fileExtension == "xml" {
            let coordinates = parseXMLCoordinates(from: data)
            if !coordinates.isEmpty {
                return coordinates
            }
        }

        if let text = decodedText(from: data) {
            let coordinates = parseInline(text)
            if !coordinates.isEmpty {
                return coordinates
            }
        }

        if let coordinates = try? parseJSONCoordinates(from: data),
           !coordinates.isEmpty {
            return coordinates
        }

        let coordinates = parseXMLCoordinates(from: data)
        if !coordinates.isEmpty {
            return coordinates
        }

        throw CoordinateImportError.noCoordinates
    }

    static func parseInline(_ text: String) -> [CLLocationCoordinate2D] {
        sanitized(parseTextCoordinates(from: text))
    }

    private static func decodedText(from data: Data) -> String? {
        String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .utf16)
            ?? String(data: data, encoding: .ascii)
    }

    private static func sanitized(_ coordinates: [CLLocationCoordinate2D]) -> [CLLocationCoordinate2D] {
        var result: [CLLocationCoordinate2D] = []
        for coordinate in coordinates where CLLocationCoordinate2DIsValid(coordinate) {
            if result.last.map(CoordinateSnapshot.init) == CoordinateSnapshot(coordinate) {
                continue
            }
            result.append(coordinate)
        }
        return result
    }

    private static func coordinate(
        first: Double,
        second: Double,
        order: CoordinateOrder
    ) -> CLLocationCoordinate2D? {
        let preferred: CLLocationCoordinate2D
        let fallback: CLLocationCoordinate2D

        switch order {
        case .latitudeLongitude:
            preferred = CLLocationCoordinate2D(latitude: first, longitude: second)
            fallback = CLLocationCoordinate2D(latitude: second, longitude: first)
        case .longitudeLatitude:
            preferred = CLLocationCoordinate2D(latitude: second, longitude: first)
            fallback = CLLocationCoordinate2D(latitude: first, longitude: second)
        }

        if CLLocationCoordinate2DIsValid(preferred) {
            return preferred
        }
        if CLLocationCoordinate2DIsValid(fallback) {
            return fallback
        }
        return nil
    }

    private static func parseJSONCoordinates(from data: Data) throws -> [CLLocationCoordinate2D] {
        let object = try JSONSerialization.jsonObject(with: data)
        return sanitized(coordinates(fromJSONObject: object, order: .latitudeLongitude))
    }

    private static func coordinates(
        fromJSONObject object: Any,
        order: CoordinateOrder
    ) -> [CLLocationCoordinate2D] {
        if let dictionary = object as? [String: Any] {
            if let latitude = numberValue(forAnyKey: ["latitude", "lat"], in: dictionary),
               let longitude = numberValue(forAnyKey: ["longitude", "lon", "lng"], in: dictionary),
               let coordinate = coordinate(first: latitude, second: longitude, order: .latitudeLongitude) {
                return [coordinate]
            }

            if let geometry = dictionary["geometry"] {
                return coordinates(fromJSONObject: geometry, order: order)
            }

            if let type = dictionary["type"] as? String {
                let loweredType = type.lowercased()
                if loweredType == "featurecollection",
                   let features = dictionary["features"] as? [Any] {
                    return features.flatMap { coordinates(fromJSONObject: $0, order: .longitudeLatitude) }
                }
                if loweredType == "geometrycollection",
                   let geometries = dictionary["geometries"] as? [Any] {
                    return geometries.flatMap { coordinates(fromJSONObject: $0, order: .longitudeLatitude) }
                }
                if let coordinateObject = dictionary["coordinates"] {
                    return coordinates(fromJSONObject: coordinateObject, order: .longitudeLatitude)
                }
            }

            return dictionary.values.flatMap { coordinates(fromJSONObject: $0, order: order) }
        }

        if let array = object as? [Any] {
            if array.count >= 2,
               let first = numericValue(array[0]),
               let second = numericValue(array[1]),
               let coordinate = coordinate(first: first, second: second, order: order) {
                return [coordinate]
            }

            return array.flatMap { coordinates(fromJSONObject: $0, order: order) }
        }

        return []
    }

    private static func numericValue(_ value: Any) -> Double? {
        if let number = value as? NSNumber {
            return number.doubleValue
        }
        if let string = value as? String {
            return Double(string.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    private static func numberValue(forAnyKey keys: [String], in dictionary: [String: Any]) -> Double? {
        let keyedValues = Dictionary(uniqueKeysWithValues: dictionary.map { ($0.key.lowercased(), $0.value) })
        for key in keys {
            if let value = keyedValues[key],
               let number = numericValue(value) {
                return number
            }
        }
        return nil
    }

    private static func parseXMLCoordinates(from data: Data) -> [CLLocationCoordinate2D] {
        let collector = XMLCoordinateCollector()
        let parser = XMLParser(data: data)
        parser.delegate = collector
        guard parser.parse() else { return [] }
        return sanitized(collector.coordinates)
    }

    private final class XMLCoordinateCollector: NSObject, XMLParserDelegate {
        var coordinates: [CLLocationCoordinate2D] = []
        private var isCollectingKMLCoordinates = false
        private var kmlCoordinateBuffer = ""

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String] = [:]
        ) {
            let name = elementName.lowercased()
            if ["wpt", "trkpt", "rtept"].contains(name),
               let latitude = Double(attributeDict["lat"] ?? ""),
               let longitude = Double(attributeDict["lon"] ?? ""),
               let coordinate = CoordinateImportParser.coordinate(
                    first: latitude,
                    second: longitude,
                    order: .latitudeLongitude
               ) {
                coordinates.append(coordinate)
            } else if name == "coordinates" {
                isCollectingKMLCoordinates = true
                kmlCoordinateBuffer = ""
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if isCollectingKMLCoordinates {
                kmlCoordinateBuffer += string
            }
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            guard elementName.lowercased() == "coordinates" else { return }
            coordinates.append(contentsOf: CoordinateImportParser.parseKMLCoordinateText(kmlCoordinateBuffer))
            isCollectingKMLCoordinates = false
            kmlCoordinateBuffer = ""
        }
    }

    private static func parseKMLCoordinateText(_ text: String) -> [CLLocationCoordinate2D] {
        text
            .split(whereSeparator: { $0.isWhitespace })
            .compactMap { token -> CLLocationCoordinate2D? in
                let values = token
                    .split(separator: ",")
                    .compactMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                guard values.count >= 2 else { return nil }
                return coordinate(first: values[0], second: values[1], order: .longitudeLatitude)
            }
    }

    private static func parseTextCoordinates(from text: String) -> [CLLocationCoordinate2D] {
        var coordinates: [CLLocationCoordinate2D] = []
        var headerIndices: (latitude: Int, longitude: Int)?

        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            let fields = splitFields(trimmed)
            if headerIndices == nil,
               let detectedHeader = detectHeader(in: fields) {
                headerIndices = detectedHeader
                continue
            }

            if let headerIndices,
               fields.indices.contains(headerIndices.latitude),
               fields.indices.contains(headerIndices.longitude),
               let latitude = numbers(in: fields[headerIndices.latitude]).first,
               let longitude = numbers(in: fields[headerIndices.longitude]).first,
               let coordinate = coordinate(first: latitude, second: longitude, order: .latitudeLongitude) {
                coordinates.append(coordinate)
                continue
            }

            let values = numbers(in: trimmed)
            if values.count >= 2,
               let coordinate = coordinate(first: values[0], second: values[1], order: .latitudeLongitude) {
                coordinates.append(coordinate)
            }
        }

        return coordinates
    }

    private static func splitFields(_ line: String) -> [String] {
        line
            .split { character in
                character == "," ||
                character == ";" ||
                character == "\t"
            }
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    private static func detectHeader(in fields: [String]) -> (latitude: Int, longitude: Int)? {
        let lowered = fields.map { $0.lowercased() }
        guard let latitude = lowered.firstIndex(where: { $0 == "lat" || $0 == "latitude" }),
              let longitude = lowered.firstIndex(where: { $0 == "lon" || $0 == "lng" || $0 == "long" || $0 == "longitude" }) else {
            return nil
        }
        return (latitude, longitude)
    }

    private static func numbers(in text: String) -> [Double] {
        let pattern = #"[-+]?(?:\d+(?:\.\d*)?|\.\d+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            guard let matchRange = Range(match.range, in: text) else { return nil }
            return Double(text[matchRange])
        }
    }
}

// MARK: - Bookmark Model

private struct LocationBookmark: Identifiable, Codable {
    struct Point: Codable {
        let latitude: Double
        let longitude: Double

        init(_ coordinate: CLLocationCoordinate2D) {
            latitude = coordinate.latitude
            longitude = coordinate.longitude
        }

        var coordinate: CLLocationCoordinate2D {
            CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        }
    }

    struct SpeedSettings: Codable {
        var entryMode: String
        var speedKmhText: String
        var paceText: String
        var walkingStyle: String
        var minDistanceKmText: String
        var pathKind: String
        var minSpeedKmhText: String
        var maxSpeedKmhText: String
    }

    struct Route: Codable {
        let startTitle: String
        let destinationTitle: String
        let destination: Point
        let travelMode: RouteTravelMode
        let importedTrack: [Point]?
        var drivingRoute: DrivingRoute? = nil
        var speedSettings: SpeedSettings? = nil
    }

    struct DrivingRoute: Codable {
        let track: [Point]
        let segmentSpeeds: [CLLocationSpeed]
    }

    var id: UUID = UUID()
    var name: String
    var latitude: Double
    var longitude: Double
    var route: Route? = nil

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

// MARK: - Search Completer

@MainActor
final class LocationSearchCompleter: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    @Published private(set) var results: [MKLocalSearchCompletion] = []
    @Published private(set) var completedQuery: String?
    private let completer = MKLocalSearchCompleter()
    private(set) var query = ""

    var isSearching: Bool { !query.isEmpty && completedQuery != query }

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
    }

    func update(query: String) {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard self.query != query else { return }
        self.query = query
        results = []
        completedQuery = nil
        completer.queryFragment = query
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let query = completer.queryFragment
        let results = completer.results
        Task { @MainActor in
            guard !query.isEmpty, self.query == query else { return }
            self.results = results
            self.completedQuery = query
        }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        let query = completer.queryFragment
        Task { @MainActor in
            guard !query.isEmpty, self.query == query else { return }
            self.results = []
            self.completedQuery = query
        }
    }
}

/// Démarrage de simulation mis en attente pendant que l'assistant de liaison
/// ouvre la liaison (5G seule).
private enum PendingLinkStart {
    case point(CLLocationCoordinate2D)
    case route
}

struct LocationSimulationView: View {
    // La simulation GPS ouvre son propre tunnel RPPairing (simulate_location) :
    // l'état de connexion affiché ici est celui de ce tunnel, pas celui du tunnel JIT.
    @State private var locationConnectionNotice: String?
    @State private var connectionErrorMessage: String?
    @State private var didCopyGPSDiagnostic = false
    @ObservedObject private var simulationSession = LocationSimulationSession.shared
    @ObservedObject private var linkCenter = LocationLinkCenter.shared
    @State private var showLinkGuide = false
    @State private var pendingLinkStart: PendingLinkStart?
    @State private var coordinate: CLLocationCoordinate2D?
    @State private var focusRegionRequest: MKCoordinateRegion?
    @State private var focusRegionToken = 0
    @State private var offlineTilesEnabled = true
    @State private var showOfflineManager = false
    /// Zoom automatique sur la position actuelle de l'appareil (une fois par visite).
    @State private var didAutoFocusCurrentLocation = false
    /// Popup d'autorisation de localisation (Toujours / quand l'app est active).
    @State private var showLocationPermissionPrompt = false
    private let deviceLocationProvider = DeviceLocationProvider.shared

    @State private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    @State private var routeLoadTask: Task<Void, Never>?
    @State private var routeSpeedPrefetchTask: Task<Void, Never>?
    @State private var routePlaybackTask: Task<Void, Never>?
    @State private var isBusy = false
    @State private var isLoadingRoute = false
    @State private var isPrefetchingRouteSpeeds = false
    @State private var routeSpeedPrefetchPercent: Int?
    @State private var isImportingCoordinates = false
    @State private var showAlert = false
    @State private var alertTitle = ""
    @State private var alertMessage = ""

    @State private var searchText = ""
    @State private var startSearchText = ""
    @State private var destinationSearchText = ""
    @FocusState private var focusedSearchField: LocationSearchField?
    @State private var searchRequests: [LocationSearchField: UUID] = [:]
    @State private var pendingSearchSubmission: (field: LocationSearchField, query: String)?
    @StateObject private var pinSearchCompleter = LocationSearchCompleter()
    @StateObject private var startSearchCompleter = LocationSearchCompleter()
    @StateObject private var destinationSearchCompleter = LocationSearchCompleter()
    @State private var showCoordinateImporter = false
    @State private var isRouteMode = false
    // À pied par défaut : la recherche des limitations de vitesse (Overpass)
    // ne se déclenche qu'une fois « En voiture » choisi explicitement.
    @State private var travelMode: RouteTravelMode = .walking
    @State private var importedTrack: [CLLocationCoordinate2D]?
    @State private var routeStartSelection: RouteSearchSelection?
    @State private var routeEndSelection: RouteSearchSelection?
    @State private var routePlan: RouteSimulationPlan?
    @State private var routePolyline: MKPolyline?
    @State private var routePlaybackSamples: [RoutePlaybackSample] = []
    @State private var routeSegmentSpeeds: [CLLocationSpeed]?
    @State private var savedDrivingRoute: LocationBookmark.DrivingRoute?
    @State private var routePlaybackCoordinate: CLLocationCoordinate2D?
    @State private var simulatedCoordinate: CLLocationCoordinate2D?
    @State private var isShowingCompletedRoute = false
    @State private var hasRestoredSimulation = false
    @State private var routeRequestID = UUID()
    @State private var routeSpeedPlan: RouteSpeedPlan?
    @State private var routeExtensionNotice: String?
    @State private var showRouteSettings = false
    @State private var speedEntryMode: RouteSpeedEntryMode = .auto
    @State private var speedKmhText = ""
    @State private var paceText = ""
    @State private var walkingAutoStyle: WalkingAutoStyle = .normal
    @State private var minDistanceKmText = ""
    @State private var pathKind: RoutePathKind = .roadsAndPaths
    @State private var minSpeedKmhText = ""
    @State private var maxSpeedKmhText = ""
    /// Trajet réel (sans prolongement) : sert de base à la distance minimale.
    @State private var baseRouteGeometry: RouteGeometryResult?
    /// Valeurs de distance minimale strictement supérieures à la distance réelle.
    @State private var routeMinimumOptions: [CLLocationDistance] = []
    /// Distance minimale choisie (0 = distance réelle seule).
    @State private var selectedMinimumDistance: CLLocationDistance = 0
    @State private var showRoutePreview = false
    /// Vitesse modifiable pendant la simulation d'itinéraire.
    @StateObject private var playbackSpeed = RoutePlaybackSpeedControl()

    private static let routeDurationFormatter: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute]
        formatter.unitsStyle = .abbreviated
        formatter.zeroFormattingBehavior = .dropAll
        return formatter
    }()

    // Bookmarks
    @State private var bookmarks: [LocationBookmark] = []
    @State private var showBookmarks = false
    @State private var showSaveBookmark = false
    @State private var newBookmarkName = ""

    private var pairingFilePath: String {
        PairingFileStore.prepareURL().path
    }

    private var pairingExists: Bool {
        FileManager.default.fileExists(atPath: pairingFilePath)
    }

    private var deviceIP: String {
        DeviceConnectionContext.targetIPAddress
    }

    private var routeStartCoordinate: CLLocationCoordinate2D? {
        routeStartSelection?.coordinate
    }

    private var routeEndCoordinate: CLLocationCoordinate2D? {
        routeEndSelection?.coordinate
    }

    private var hasActiveSimulation: Bool {
        simulationSession.isActive || simulatedCoordinate != nil || routePlaybackTask != nil
    }

    /// Une simulation tourne mais la liaison n'est pas ouverte : bandeau
    /// « Liaison interrompue » cliquable (l'assistant garde la main).
    private var showsLinkLostBanner: Bool {
        hasActiveSimulation && !linkCenter.linkOpen && locationConnectionNotice == nil && connectionErrorMessage == nil
    }

    private var isRouteRunning: Bool {
        routePlaybackTask != nil || (simulationSession.routeCoordinates != nil && !simulationSession.hasReachedRouteDestination)
    }

    private var displayedRouteCoordinate: CLLocationCoordinate2D? {
        simulationSession.routeCoordinates == nil ? routePlaybackCoordinate : simulationSession.coordinate
    }

    /// Résumé compact sur UNE ligne pour le panneau du bas : le détail complet
    /// (vitesse, réglages, limitations) reste dans l'aperçu de l'itinéraire.
    private var routeSummaryText: String? {
        guard let routePlan else { return nil }
        let realDistance = RouteSpeedParser.formatDistanceKilometers(routePlan.realDistance)
        let realDuration = RouteSpeedParser.formatDuration(routePlan.realDuration)
        let extended = routePlan.distance > routePlan.realDistance + 50
        guard extended else { return "Réel : \(realDistance) • \(realDuration)" }
        let simulated = RouteSpeedParser.formatDistanceKilometers(routePlan.distance)
        let duration = RouteSpeedParser.formatDuration(routeSpeedPlan?.totalDuration ?? routePlan.expectedTravelTime)
        return "Réel \(realDistance) → \(simulated) • \(duration)"
    }

    private var routeStatusText: String {
        if isShowingCompletedRoute, simulationSession.hasReachedRouteDestination {
            return "Arrivée atteinte. Position maintenue."
        }
        if isRouteRunning {
            return "Simulation d'itinéraire active."
        }
        if isLoadingRoute {
            return "Calcul de l'itinéraire…"
        }
        if isPrefetchingRouteSpeeds {
            let isFetchingRoadSpeeds = travelMode == .driving && savedDrivingRoute == nil
            if let percent = routeSpeedPrefetchPercent {
                let progress = (Double(percent) / 100).formatted(.percent.precision(.fractionLength(0)))
                return isFetchingRoadSpeeds ? "Recherche des limitations de vitesse… \(progress)" : "Préparation de l'itinéraire… \(progress)"
            }
            return isFetchingRoadSpeeds ? "Recherche des limitations de vitesse…" : "Préparation de l'itinéraire…"
        }
        if routePlan != nil {
            return "Itinéraire prêt."
        }
        if searchRequests[.start] != nil || searchRequests[.end] != nil {
            return "Recherche de lieux…"
        }
        if routeStartSelection == nil {
            return String(localized: "Touche la carte ou cherche un départ.")
        }
        return String(localized: "Touche la carte ou cherche une arrivée.")
    }

    private var routeAttributionLink: some View {
        Link(
            "Speed limit data © OpenStreetMap contributors (ODbL)",
            destination: OpenStreetMapSpeedLimitService.copyrightURL
        )
        .font(.caption2)
        .foregroundStyle(.secondary)
    }

    private var locationPicker: some View {
        VStack(spacing: 8) {
            if isRouteMode {
                HStack(spacing: 10) {
                    searchField("Start", icon: "circle.fill", color: .green, field: .start, text: $startSearchText)
                    Button(action: swapRouteEndpoints) {
                        Image(systemName: "arrow.up.arrow.down")
                            .frame(width: 44, height: 44)
                    }
                    .frame(width: 44)
                    .accessibilityLabel("Inverser départ et arrivée")
                    .disabled(startSearchText.isEmpty && destinationSearchText.isEmpty)
                }
                HStack(spacing: 10) {
                    searchField("Arrivée", icon: "flag.checkered", color: .red, field: .end, text: $destinationSearchText)
                    Menu {
                        Picker("Mode de déplacement", selection: Binding(get: { travelMode }, set: { mode in
                            guard travelMode != mode else { return }
                            travelMode = mode
                            saveRouteSpeedSettings()
                            refreshRoute()
                        })) {
                            ForEach(RouteTravelMode.selectableModes, id: \.self) { mode in
                                Label(mode.title, systemImage: mode.icon).tag(mode)
                            }
                        }
                    } label: {
                        Image(systemName: travelMode.icon)
                            .frame(width: 44, height: 44)
                    }
                    .frame(width: 44)
                    .accessibilityLabel("Mode de déplacement")
                    .accessibilityValue(Text(travelMode.title))
                }
            } else {
                searchField("Rechercher un lieu…", icon: "mappin", color: .red, field: .pin, text: $searchText)
            }

            if !showBookmarks, let field = focusedSearchField, let completer = activeSearchCompleter,
               !completer.results.isEmpty,
               completer.query == searchQuery(for: field).trimmingCharacters(in: .whitespacesAndNewlines) {
                searchResultsList(completer.results, for: field)
            }
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .disabled(isBusy || isRouteRunning)
    }

    private func searchField(_ title: LocalizedStringKey, icon: String, color: Color,
                             field: LocationSearchField, text: Binding<String>) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(color)
                .accessibilityHidden(true)
            TextField(title, text: Binding(get: { text.wrappedValue }, set: { value in
                guard text.wrappedValue != value else { return }
                text.wrappedValue = value
                updateSearch(value, for: field)
            }))
            .autocorrectionDisabled()
            .focused($focusedSearchField, equals: field)
            .submitLabel(.search)
            .onSubmit { submitSearch(field) }
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 38)
        .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
    }

    private func searchResultsList(_ results: [MKLocalSearchCompletion], for field: LocationSearchField) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(results, id: \.self) { result in
                    Button {
                        selectSearchResult(result, field: field)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(result.title).font(.subheadline)
                            if !result.subtitle.isEmpty {
                                Text(result.subtitle).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider()
                }
            }
        }
        .frame(height: CGFloat(min(results.count, 4)) * 49)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            NoteMapView(
                pinCoordinate: coordinate,
                activeCoordinate: simulatedCoordinate,
                routePolyline: routePolyline,
                routeStart: routeStartCoordinate,
                routeEnd: routeEndCoordinate,
                routeCurrent: displayedRouteCoordinate,
                showsOfflineTiles: offlineTilesEnabled,
                focusRegion: focusRegionRequest,
                focusToken: focusRegionToken,
                onTap: { loc in selectMapPoint(loc) }
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                Spacer()

                VStack(spacing: 8) {
                    if isImportingCoordinates {
                        ProgressView("Import des coordonnées…")
                            .font(.footnote)
                    }

                    if isRouteMode {
                        routeControls
                    } else {
                        pinControls
                    }
                }
                .padding(8)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            }
        }
        .safeAreaInset(edge: .top) {
            VStack(spacing: 8) {
                if !pairingExists || locationConnectionNotice != nil || connectionErrorMessage != nil || showsLinkLostBanner {
                    Group {
                        if !pairingExists {
                            gpsStatusBanner(
                                icon: "doc.badge.plus",
                                color: .orange,
                                title: "Fichier d'appairage introuvable",
                                detail: "Importe ton fichier d'appairage dans Réglages › Outils, puis reviens ici."
                            )
                        } else if let notice = locationConnectionNotice {
                            Label(notice, systemImage: "link")
                                .font(.subheadline)
                                .foregroundStyle(.green)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else if let error = connectionErrorMessage {
                            gpsErrorBanner(error)
                        } else if showsLinkLostBanner {
                            Button {
                                presentLinkGuide(pending: nil)
                            } label: {
                                gpsStatusBanner(
                                    icon: "link",
                                    color: .orange,
                                    title: "Liaison interrompue",
                                    detail: "Touche ici pour rouvrir l'assistant de liaison (Wi-Fi, coupure des données 2 à 3 s ou mode avion bref)."
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(12)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
                locationPicker
                if showBookmarks {
                    bookmarkPicker
                }
            }
            .padding(.horizontal)
            .padding(.top, 4)
        }
        .onChange(of: connectionErrorMessage) { _ in didCopyGPSDiagnostic = false }
        .onReceive(NotificationCenter.default.publisher(for: .locationTunnelConnected).receive(on: DispatchQueue.main)) { notification in
            locationConnectionNotice = notification.object as? String
        }
        .onChange(of: linkCenter.linkOpen) { open in
            guard open else { return }
            if let start = pendingLinkStart {
                pendingLinkStart = nil
                if showLinkGuide { showLinkGuide = false }
                DispatchQueue.main.async { performPendingLinkStart(start) }
            } else if showLinkGuide {
                showLinkGuide = false
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            if hasActiveSimulation, !linkCenter.linkOpen {
                ensureLinkGuideForLostLink()
            }
        }
        .onChange(of: simulationSession.isActive) { isActive in
            guard !isActive else { return }
            simulatedCoordinate = nil
            isShowingCompletedRoute = false
            cancelRoutePlayback(resetMarker: true)
            endBackgroundTask()
            locationConnectionNotice = nil
            pendingLinkStart = nil
            linkCenter.endTrying()
        }
        .task(id: locationConnectionNotice) {
            guard locationConnectionNotice != nil else { return }
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            guard !Task.isCancelled else { return }
            locationConnectionNotice = nil
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarLeading) {
                Button {
                    focusedSearchField = nil
                    showBookmarks.toggle()
                } label: {
                    Image(systemName: showBookmarks ? "bookmark.fill" : "bookmark")
                }
                .accessibilityLabel(showBookmarks ? "Masquer les favoris" : "Afficher les favoris")

                Button(action: toggleRouteMode) {
                    Image(systemName: isRouteMode ? "mappin" : "point.topleft.down.curvedto.point.bottomright.up")
                }
                .accessibilityLabel(isRouteMode ? "Revenir à un point unique" : "Passer en itinéraire")
                .disabled(isBusy || isRouteRunning)

                Button {
                    showCoordinateImporter = true
                } label: {
                    Image(systemName: "square.and.arrow.down")
                }
                .disabled(isBusy || isRouteRunning || isImportingCoordinates)
                .accessibilityLabel("Importer des coordonnées")

                Button {
                    showOfflineManager = true
                } label: {
                    Image(systemName: "square.and.arrow.down.on.square")
                }
                .disabled(isBusy || isRouteRunning)
                .accessibilityLabel("Cartes hors ligne")
            }
        }
        .sheet(isPresented: $showOfflineManager) {
            OfflineMapsManagerView()
        }
        .sheet(isPresented: $showRouteSettings) {
            routeSettingsSheet
        }
        .sheet(isPresented: $showRoutePreview) {
            routePreviewSheet
        }
        .sheet(isPresented: $showLinkGuide, onDismiss: { linkGuideDismissed() }) {
            LocationLinkGuideView(
                center: linkCenter,
                pendingMessage: linkGuidePendingMessage,
                onClose: { showLinkGuide = false }
            )
        }
        .alert(alertTitle, isPresented: $showAlert) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(alertMessage)
        }
        .alert("Ajouter aux favoris", isPresented: $showSaveBookmark) {
            TextField("Nom", text: $newBookmarkName)
            Button("Enregistrer") { addBookmark() }
            Button("Annuler", role: .cancel) { newBookmarkName = "" }
        } message: {
            Text(isRouteMode ? "Saisis un nom pour cet itinéraire." : "Saisis un nom pour ce lieu.")
        }
        .alert("Autoriser la localisation", isPresented: $showLocationPermissionPrompt) {
            Button("Toujours autoriser") { requestDeviceLocation(preferAlways: true) }
            Button("Autoriser quand l'app est active") { requestDeviceLocation(preferAlways: false) }
            Button("Ne pas autoriser", role: .cancel) { }
        } message: {
            Text("Note's utilise ta position pour centrer la carte de simulation GPS. « Toujours autoriser » permet aussi la localisation en arrière-plan (continuité de la simulation) ; iOS confirme ton choix juste après.")
        }
        .onChange(of: focusedSearchField) { field in
            if pendingSearchSubmission?.field != field {
                pendingSearchSubmission = nil
            }
            if let field {
                showBookmarks = false
                let query = searchQuery(for: field)
                if query.trimmingCharacters(in: .whitespacesAndNewlines) != confirmedRouteSelection(for: field)?.title {
                    searchCompleter(for: field).update(query: query)
                }
            }
        }
        .onChange(of: activeSearchCompleter?.completedQuery) { query in
            guard let submission = pendingSearchSubmission, submission.field == focusedSearchField,
                  submission.query == query else { return }
            pendingSearchSubmission = nil
            submitSearch(submission.field)
        }
        .fileImporter(
            isPresented: $showCoordinateImporter,
            allowedContentTypes: CoordinateImportParser.supportedContentTypes,
            allowsMultipleSelection: false
        ) { result in
            importCoordinates(result)
        }
        .onAppear {
            linkCenter.start()
            loadBookmarks()
            loadRouteSpeedSettings()
            if let routeCoordinates = simulationSession.routeCoordinates, isRouteRunning || !hasRestoredSimulation {
                isRouteMode = true
                isShowingCompletedRoute = simulationSession.hasReachedRouteDestination
                travelMode = simulationSession.routeTravelMode
                routePolyline = makeRoutePolyline(for: routeCoordinates)
                if routeStartSelection == nil, let first = routeCoordinates.first {
                    routeStartSelection = .init(title: "Route Start", coordinate: first)
                    startSearchText = routeStartSelection?.title ?? ""
                }
                if routeEndSelection == nil, let last = routeCoordinates.last {
                    routeEndSelection = .init(title: "Route End", coordinate: last)
                    destinationSearchText = routeEndSelection?.title ?? ""
                }
                if let routePolyline {
                    focusOnMapRect(routePolyline.boundingMapRect)
                }
            } else {
                if let activeCoordinate = simulationSession.coordinate,
                   !hasRestoredSimulation || simulationSession.routeCoordinates == nil {
                    simulatedCoordinate = activeCoordinate
                    if !isRouteMode { selectPin(activeCoordinate) }
                }
                if isRouteMode, !isShowingCompletedRoute, routePlaybackSamples.isEmpty,
                   routeStartSelection != nil, routeEndSelection != nil {
                    refreshRoute(savedDrivingRoute: savedDrivingRoute, autoPresentPreview: false)
                }
            }
            hasRestoredSimulation = true
            autoFocusOnCurrentLocationIfNeeded()
            if simulationSession.isActive, !linkCenter.linkOpen {
                ensureLinkGuideForLostLink()
            }
        }
        .onDisappear {
            locationConnectionNotice = nil
            searchRequests.removeAll()
            dismissLocationSearch()
            if isLoadingRoute || isPrefetchingRouteSpeeds {
                resetRoutePlan()
            }
            endBackgroundTask()
        }
    }

    /// À l'ouverture du menu, si aucun itinéraire ni aucune simulation ne cadrent
    /// déjà la carte, demande la position réelle de l'appareil et zoome dessus.
    /// Le popup propose « Toujours autoriser » et « Autoriser quand l'app est active ».
    private func autoFocusOnCurrentLocationIfNeeded() {
        guard !didAutoFocusCurrentLocation else { return }
        if isRouteMode || simulationSession.coordinate != nil || coordinate != nil { return }
        didAutoFocusCurrentLocation = true
        switch deviceLocationProvider.authorizationStatus {
        case .notDetermined:
            showLocationPermissionPrompt = true
        case .authorizedAlways, .authorizedWhenInUse:
            requestDeviceLocation(preferAlways: false)
        case .denied, .restricted:
            break
        @unknown default:
            break
        }
    }

    private func requestDeviceLocation(preferAlways: Bool) {
        deviceLocationProvider.requestCurrentLocation(preferAlways: preferAlways) { location in
            guard let location else { return }
            focusOnCoordinate(location, meters: 1000)
        }
    }

    private func focusOnMapRect(_ rect: MKMapRect) {
        focusRegionRequest = MKCoordinateRegion(rect)
        focusRegionToken += 1
    }

    private func focusOnCoordinate(_ coordinate: CLLocationCoordinate2D, meters: CLLocationDistance) {
        focusRegionRequest = MKCoordinateRegion(
            center: coordinate,
            latitudinalMeters: meters,
            longitudinalMeters: meters
        )
        focusRegionToken += 1
    }

    // MARK: - Bookmarks

    private func loadBookmarks() {
        guard let data = UserDefaults.standard.data(forKey: "locationBookmarks"),
              let decoded = try? JSONDecoder().decode([LocationBookmark].self, from: data) else { return }
        bookmarks = decoded
    }

    private func saveBookmarks() {
        if let data = try? JSONEncoder().encode(bookmarks) {
            UserDefaults.standard.set(data, forKey: "locationBookmarks")
        }
    }

    private func addBookmark() {
        let name = newBookmarkName.trimmingCharacters(in: .whitespacesAndNewlines)
        if isRouteMode, let start = routeStartSelection, let end = routeEndSelection {
            let usesSessionRoute = isRouteRunning || isShowingCompletedRoute
            let sessionTrack = usesSessionRoute ? simulationSession.routeCoordinates : nil
            let sessionSpeeds = usesSessionRoute ? simulationSession.routeSegmentSpeeds : nil
            let track = importedTrack ?? (routePlan == nil ? sessionTrack : nil)
            let drivingRoute: LocationBookmark.DrivingRoute?
            if travelMode == .driving,
               let path = routePlan?.displayCoordinates ?? sessionTrack,
               let speeds = routeSegmentSpeeds ?? sessionSpeeds {
                drivingRoute = .init(track: path.map(LocationBookmark.Point.init), segmentSpeeds: speeds)
            } else {
                drivingRoute = nil
            }
            bookmarks.append(LocationBookmark(
                name: name.isEmpty ? "\(start.title) → \(end.title)" : name,
                latitude: start.coordinate.latitude,
                longitude: start.coordinate.longitude,
                route: .init(startTitle: start.title, destinationTitle: end.title,
                             destination: .init(end.coordinate), travelMode: travelMode,
                             importedTrack: track?.map(LocationBookmark.Point.init),
                             drivingRoute: drivingRoute,
                             speedSettings: currentBookmarkSpeedSettings())
            ))
        } else if !isRouteMode, let coordinate {
            bookmarks.append(LocationBookmark(
                name: name.isEmpty ? coordinateName(coordinate) : name,
                latitude: coordinate.latitude,
                longitude: coordinate.longitude
            ))
        }
        saveBookmarks()
        newBookmarkName = ""
    }

    private var bookmarkPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            if bookmarks.isEmpty {
                Text("Aucun favori enregistré")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(bookmarks) { bookmark in
                            HStack {
                                Button {
                                    openBookmark(bookmark)
                                } label: {
                                    Label(bookmark.name, systemImage: bookmark.route == nil ? "mappin" : "point.topleft.down.curvedto.point.bottomright.up")
                                        .lineLimit(1)
                                        .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(isBusy || isRouteRunning)

                                Button(role: .destructive) {
                                    bookmarks.removeAll { $0.id == bookmark.id }
                                    saveBookmarks()
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .accessibilityLabel("Supprimer \(bookmark.name)")
                            }
                        }
                    }
                }
                .frame(height: CGFloat(min(bookmarks.count, 4)) * 42)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private func openBookmark(_ bookmark: LocationBookmark) {
        guard !isRouteRunning else { return }
        showBookmarks = false
        searchRequests.removeAll()
        dismissLocationSearch()
        if let route = bookmark.route {
            isRouteMode = true
            travelMode = route.travelMode
            routeStartSelection = .init(title: route.startTitle, coordinate: bookmark.coordinate)
            routeEndSelection = .init(title: route.destinationTitle, coordinate: route.destination.coordinate)
            startSearchText = route.startTitle
            destinationSearchText = route.destinationTitle
            importedTrack = route.importedTrack?.map(\.coordinate)
            if let settings = route.speedSettings {
                applySpeedSettings(settings)
            }
            refreshRoute(savedDrivingRoute: route.drivingRoute)
        } else {
            isRouteMode = false
            resetRouteSelection()
            searchText = bookmark.name
            selectPin(bookmark.coordinate)
        }
    }

    private func setRoutePlan(_ plan: RouteSimulationPlan?) {
        routePlan = plan
        routePolyline = plan.flatMap { makeRoutePolyline(for: $0.displayCoordinates) }
    }

    private func makeRoutePolyline(for coordinates: [CLLocationCoordinate2D]) -> MKPolyline? {
        guard coordinates.count > 1 else { return nil }
        return coordinates.withUnsafeBufferPointer { buffer in
            guard let baseAddress = buffer.baseAddress else { return nil }
            return MKPolyline(coordinates: baseAddress, count: buffer.count)
        }
    }

    // MARK: - Location

    private var activeSearchCompleter: LocationSearchCompleter? {
        focusedSearchField.map { searchCompleter(for: $0) }
    }

    private func searchCompleter(for field: LocationSearchField) -> LocationSearchCompleter {
        switch field {
        case .pin: return pinSearchCompleter
        case .start: return startSearchCompleter
        case .end: return destinationSearchCompleter
        }
    }

    private func searchQuery(for field: LocationSearchField) -> String {
        switch field {
        case .pin: return searchText
        case .start: return startSearchText
        case .end: return destinationSearchText
        }
    }

    private func confirmedRouteSelection(for field: LocationSearchField) -> RouteSearchSelection? {
        switch field {
        case .pin: return nil
        case .start: return routeStartSelection
        case .end: return routeEndSelection
        }
    }

    private func updateSearch(_ query: String, for field: LocationSearchField) {
        if query.trimmingCharacters(in: .whitespacesAndNewlines) == confirmedRouteSelection(for: field)?.title {
            return
        }
        pendingSearchSubmission = nil
        searchRequests[field] = nil
        switch field {
        case .pin:
            break
        case .start:
            if routeStartSelection != nil {
                routeStartSelection = nil
                importedTrack = nil
                resetRoutePlan()
            }
        case .end:
            if routeEndSelection != nil {
                routeEndSelection = nil
                importedTrack = nil
                resetRoutePlan()
            }
        }
        searchCompleter(for: field).update(query: query)
    }

    private func dismissLocationSearch() {
        pendingSearchSubmission = nil
        searchRequests[.pin] = nil
        activeSearchCompleter?.update(query: "")
        focusedSearchField = nil
    }

    private func selectSearchResult(_ result: MKLocalSearchCompletion, field: LocationSearchField) {
        pendingSearchSubmission = nil
        let requestID = UUID()
        searchRequests[field] = requestID
        let request = MKLocalSearch.Request(completion: result)
        MKLocalSearch(request: request).start { response, error in
            DispatchQueue.main.async {
                guard searchRequests[field] == requestID else { return }
                searchRequests[field] = nil
                guard isRouteMode == (field != .pin), !isBusy, !isRouteRunning else { return }
                guard let item = response?.mapItems.first else {
                    alertTitle = "Recherche impossible"
                    alertMessage = error?.localizedDescription ?? "Impossible de résoudre ce lieu."
                    showAlert = true
                    return
                }

                let name = item.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let title = name.isEmpty ? result.title : name
                let advanceToDestination = field == .start && focusedSearchField == .start
                searchCompleter(for: field).update(query: "")
                applySearchSelection(.init(title: title, coordinate: item.placemark.coordinate), field: field)
                if field == .pin {
                    searchText = ""
                } else if advanceToDestination {
                    focusedSearchField = .end
                }
            }
        }
    }

    private func submitSearch(_ field: LocationSearchField) {
        let query = searchQuery(for: field).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        if query == confirmedRouteSelection(for: field)?.title {
            dismissLocationSearch()
            return
        }
        let parsedCoordinates = coordinates(in: query)
        if field == .pin, !parsedCoordinates.isEmpty {
            dismissLocationSearch()
            applyImportedCoordinates(parsedCoordinates, sourceName: "Importé")
        } else if let coordinate = parsedCoordinates.first, parsedCoordinates.count == 1 {
            applySearchSelection(.init(title: coordinateName(coordinate), coordinate: coordinate), field: field)
        } else {
            let completer = searchCompleter(for: field)
            completer.update(query: query)
            if completer.isSearching {
                pendingSearchSubmission = (field, query)
            } else if let firstResult = completer.results.first {
                selectSearchResult(firstResult, field: field)
            } else {
                alertTitle = "Recherche impossible"
                alertMessage = "Aucun lieu correspondant."
                showAlert = true
            }
        }
    }

    private func coordinates(in query: String) -> [CLLocationCoordinate2D] {
        guard query.range(of: #"^[0-9\s.,;+\-]+$"#, options: .regularExpression) != nil else { return [] }
        return CoordinateImportParser.parseInline(query)
    }

    private func applySearchSelection(_ selection: RouteSearchSelection, field: LocationSearchField) {
        guard !isBusy, !isRouteRunning else { return }
        searchRequests[field] = nil
        if focusedSearchField == field { dismissLocationSearch() }
        switch field {
        case .pin:
            searchText = selection.title
            selectPin(selection.coordinate)
        case .start:
            routeStartSelection = selection
            startSearchText = selection.title
        case .end:
            routeEndSelection = selection
            destinationSearchText = selection.title
        }
        if field != .pin {
            importedTrack = nil
            refreshRoute()
        }
    }

    private func coordinateName(_ coordinate: CLLocationCoordinate2D) -> String {
        String(format: "%.4f, %.4f", coordinate.latitude, coordinate.longitude)
    }

    private func importCoordinates(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let sourceName = url.deletingPathExtension().lastPathComponent
            isImportingCoordinates = true

            Task {
                do {
                    let coordinates = try await Task.detached(priority: .userInitiated) {
                        try CoordinateImportParser.parse(url: url)
                    }.value

                    await MainActor.run {
                        isImportingCoordinates = false
                        applyImportedCoordinates(
                            coordinates,
                            sourceName: sourceName.isEmpty ? "Importé" : sourceName
                        )
                    }
                } catch {
                    await MainActor.run {
                        isImportingCoordinates = false
                        showImportError(error)
                    }
                }
            }
        case .failure(let error):
            showImportError(error)
        }
    }

    private func applyImportedCoordinates(
        _ importedCoordinates: [CLLocationCoordinate2D],
        sourceName: String
    ) {
        guard !isRouteRunning else { return }

        let coordinates = importedCoordinates.filter(CLLocationCoordinate2DIsValid)
        guard let firstCoordinate = coordinates.first else {
            showImportError(CoordinateImportError.noCoordinates)
            return
        }

        if coordinates.count == 1 {
            isRouteMode = false
            resetRouteSelection()
            searchText = coordinateName(firstCoordinate)
            selectPin(firstCoordinate)
            return
        }

        guard let lastCoordinate = coordinates.last else { return }
        dismissLocationSearch()
        isRouteMode = true
        importedTrack = coordinates
        routeStartSelection = .init(title: "\(sourceName) Start", coordinate: firstCoordinate)
        routeEndSelection = .init(title: "\(sourceName) Destination", coordinate: lastCoordinate)
        startSearchText = routeStartSelection?.title ?? ""
        destinationSearchText = routeEndSelection?.title ?? ""
        refreshRoute()
    }

    // MARK: - Distance minimale, trajet réel et aperçu

    private func requestedMinimumDistance(for realDistance: CLLocationDistance, options: [CLLocationDistance]) -> CLLocationDistance {
        guard let kilometers = RouteSpeedParser.parseDistanceKilometers(minDistanceKmText) else { return 0 }
        let requested = kilometers * 1000
        guard requested > realDistance + 0.5, !options.isEmpty else { return 0 }
        return options.first(where: { $0 >= requested - 0.5 }) ?? options.last ?? 0
    }

    /// L'utilisateur choisit une distance minimale strictement supérieure à la
    /// distance réelle (liste construite par RouteMinimumDistanceScale) : on
    /// reconstruit l'itinéraire à partir du trajet réel déjà calculé.
    private func selectMinimumDistance(_ value: CLLocationDistance) {
        guard value != selectedMinimumDistance, !isRouteRunning else { return }
        let realDistance = routePlan?.realDistance ?? 0
        let valid = value > realDistance + 0.5
        let target = valid ? value : 0
        selectedMinimumDistance = target
        minDistanceKmText = target > 0 ? RouteSpeedParser.formatKilometersForStorage(target) : ""
        saveRouteSpeedSettings()
        LogManager.shared.addInfoLog("Distance minimale · notes.gps.minDistanceScale · \(RouteSpeedParser.formatDistanceKilometers(target)) (réelle \(RouteSpeedParser.formatDistanceKilometers(realDistance)))")
        // Depuis la feuille de réglages, c'est refreshRoute() (au retour)
        // qui reconstruit l'itinéraire avec tous les nouveaux réglages.
        if !showRouteSettings {
            rebuildRouteForMinimumDistance()
        }
    }

    @MainActor
    private func deliverBaseRoute(
        _ baseGeometry: RouteGeometryResult,
        requestID: UUID,
        mode: RouteTravelMode,
        savedSegmentSpeeds: [CLLocationSpeed]? = nil,
        imported: Bool = false,
        preSampled: Bool = false,
        autoPresentPreview: Bool = true
    ) async {
        guard !Task.isCancelled, routeRequestID == requestID else { return }
        let baseSampled = preSampled
            ? baseGeometry.coordinates
            : sampledRouteCoordinates(
                from: baseGeometry.coordinates,
                targetDistance: RouteSimulationDefaults.pathSamplingDistance
            )
        let realDistance = distanceAlong(baseSampled)
        let realDuration = baseGeometry.expectedTravelTime > 0
            ? baseGeometry.expectedTravelTime
            : realDistance / max(0.5, RouteSpeedSimulator.defaultDrivingLimit)
        let options = RouteMinimumDistanceScale.options(
            above: realDistance,
            isDriving: mode == .driving,
            roadsAndPaths: pathKind == .roadsAndPaths
        )
        let selected = requestedMinimumDistance(for: realDistance, options: options)
        let geometry: RouteGeometryResult
        if selected > 0, realDistance + 1 < selected {
            if imported {
                let track = extendCoordinatesByPingPong(baseSampled, minDistance: selected)
                let distance = distanceAlong(track)
                let factor = baseGeometry.distance > 0 ? distance / baseGeometry.distance : 1
                geometry = RouteGeometryResult(
                    coordinates: track,
                    distance: distance,
                    expectedTravelTime: baseGeometry.expectedTravelTime * factor,
                    extended: true
                )
            } else if let start = routeStartSelection?.coordinate, let end = routeEndSelection?.coordinate {
                geometry = await extendRouteGeometryIfNeeded(
                    baseGeometry,
                    start: start,
                    end: end,
                    minDistance: selected,
                    mode: mode
                )
            } else {
                geometry = baseGeometry
            }
        } else {
            geometry = baseGeometry
        }
        guard !Task.isCancelled, routeRequestID == requestID else { return }
        let displayCoordinates = geometry.extended
            ? sampledRouteCoordinates(from: geometry.coordinates, targetDistance: RouteSimulationDefaults.pathSamplingDistance)
            : baseSampled
        let actualDistance = distanceAlong(displayCoordinates)
        let fallbackSpeed = initialRouteFallbackSpeed()
        let plan = RouteSimulationPlan(
            displayCoordinates: displayCoordinates,
            distance: actualDistance,
            expectedTravelTime: actualDistance / max(0.5, fallbackSpeed),
            realDistance: realDistance,
            realDuration: realDuration
        )
        let notice: String? = geometry.extended
            ? "Itinéraire prolongé à \(RouteSpeedParser.formatDistanceKilometers(actualDistance)) pour respecter la distance minimale."
            : nil
        baseRouteGeometry = RouteGeometryResult(
            coordinates: baseSampled,
            distance: realDistance,
            expectedTravelTime: realDuration,
            extended: false
        )
        routeMinimumOptions = options
        selectedMinimumDistance = selected
        setRoutePlan(plan)
        routeExtensionNotice = notice
        isLoadingRoute = false
        if let routePolyline {
            focusOnMapRect(routePolyline.boundingMapRect)
        }
        // Les vitesses enregistrées ne s'appliquent qu'au tracé d'origine :
        // après un détour, chaque portion est relue sur les routes.
        let reusableSavedSpeeds = geometry.extended ? nil : savedSegmentSpeeds
        prefetchRouteSpeeds(for: displayCoordinates, requestID: requestID, savedSegmentSpeeds: reusableSavedSpeeds)
        LogManager.shared.addInfoLog("Itinéraire réel · notes.gps.previewData · \(RouteSpeedParser.formatDistanceKilometers(realDistance)) · \(RouteSpeedParser.formatDuration(realDuration)) · mode \(mode == .driving ? "voiture" : "à pied") · minimum \(RouteSpeedParser.formatDistanceKilometers(selected))")
        if autoPresentPreview {
            presentRoutePreview()
        }
    }

    /// Recalcule seulement le prolongement (distance minimale) à partir du
    /// trajet réel déjà calculé : pas de nouvelle recherche de base.
    private func rebuildRouteForMinimumDistance() {
        guard let base = baseRouteGeometry, !isRouteRunning else { return }
        routeLoadTask?.cancel()
        routeSpeedPrefetchTask?.cancel()
        routeRequestID = UUID()
        let requestID = routeRequestID
        isLoadingRoute = true
        isPrefetchingRouteSpeeds = false
        routeSpeedPrefetchPercent = nil
        let mode = travelMode
        let imported = importedTrack != nil
        let savedSpeeds = savedDrivingRoute?.segmentSpeeds
        routeLoadTask = Task {
            await self.deliverBaseRoute(
                base,
                requestID: requestID,
                mode: mode,
                savedSegmentSpeeds: savedSpeeds,
                imported: imported,
                preSampled: true,
                autoPresentPreview: false
            )
        }
    }

    private var minimumDistanceBinding: Binding<CLLocationDistance> {
        Binding(
            get: { selectedMinimumDistance },
            set: { selectMinimumDistance($0) }
        )
    }

    private func presentRoutePreview() {
        guard let plan = routePlan else { return }
        LogManager.shared.addInfoLog("Aperçu de l'itinéraire · notes.gps.preview · réel \(RouteSpeedParser.formatDistanceKilometers(plan.realDistance)) (\(RouteSpeedParser.formatDuration(plan.realDuration))) · simulé \(RouteSpeedParser.formatDistanceKilometers(plan.distance)) · mode \(travelMode == .driving ? "voiture" : "à pied")")
        showRoutePreview = true
    }

    private func editSettingsFromPreview() {
        showRoutePreview = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            showRouteSettings = true
        }
    }

    private func changePlaybackSpeed(increase: Bool) {
        if increase {
            playbackSpeed.increase()
        } else {
            playbackSpeed.decrease()
        }
        LogManager.shared.addInfoLog("Vitesse en cours · notes.gps.liveSpeed · ×\(RouteSpeedParser.formatMultiplier(playbackSpeed.current()))")
    }

    private func prefetchRouteSpeeds(
        for displayCoordinates: [CLLocationCoordinate2D],
        requestID: UUID,
        savedSegmentSpeeds: [CLLocationSpeed]? = nil
    ) {
        routeSpeedPrefetchTask?.cancel()
        routeSpeedPrefetchPercent = nil
        isPrefetchingRouteSpeeds = true
        let configuration = currentSpeedConfiguration()
        let fetchRoadSpeeds = configuration.isDriving && savedSegmentSpeeds == nil
        routeSpeedPrefetchTask = Task.detached(priority: .utility) {
            let playback = await prefetchRoutePlaybackSamples(
                displayCoordinates: displayCoordinates,
                configuration: configuration,
                fetchRoadSpeeds: fetchRoadSpeeds,
                savedSegmentSpeeds: savedSegmentSpeeds
            ) { percent in
                await MainActor.run {
                    guard !Task.isCancelled, routeRequestID == requestID else { return }
                    routeSpeedPrefetchPercent = percent
                }
            }
            await MainActor.run {
                guard !Task.isCancelled, routeRequestID == requestID else { return }
                routePlaybackSamples = playback.samples
                routeSegmentSpeeds = playback.segmentSpeeds
                routeSpeedPlan = playback.speedPlan
                if let speedPlan = playback.speedPlan {
                    LogManager.shared.addInfoLog("RouteSpeedSimulator · \(RouteSpeedSimulator.logMarker) · \(RouteSpeedParser.formatDistanceKilometers(speedPlan.totalDistance)) · moy. \(RouteSpeedParser.formatKilometersPerHour(speedPlan.averageSpeed)) km/h · cible \(RouteSpeedParser.formatKilometersPerHour(speedPlan.targetAverageSpeed)) km/h · min \(RouteSpeedParser.formatKilometersPerHour(speedPlan.minimumSpeed)) · max \(RouteSpeedParser.formatKilometersPerHour(speedPlan.maximumSpeed))")
                }
                if let plan = routePlan {
                    let duration: TimeInterval
                    if let speedPlan = playback.speedPlan {
                        duration = speedPlan.totalDuration
                    } else {
                        duration = playback.samples.reduce(0) { $0 + $1.delayFromPrevious }
                    }
                    if duration > 0 {
                        routePlan = .init(displayCoordinates: plan.displayCoordinates, distance: plan.distance,
                                          expectedTravelTime: duration, realDistance: plan.realDistance,
                                          realDuration: plan.realDuration)
                    }
                }
                isPrefetchingRouteSpeeds = false
                routeSpeedPrefetchTask = nil
            }
        }
    }

    private func showImportError(_ error: Error) {
        alertTitle = "Import impossible"
        alertMessage = error.localizedDescription
        showAlert = true
    }

    private func gpsErrorMessage(code: Int32) -> String {
        LocationSimulationErrorText.message(for: code)
    }

    private func gpsStatusBanner(icon: String, color: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(color)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func gpsErrorBanner(_ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 4) {
                Text("Connexion à l'appareil impossible")
                    .font(.subheadline)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button {
                UIPasteboard.general.string = gpsDiagnosticText(detail)
                didCopyGPSDiagnostic = true
            } label: {
                Image(systemName: didCopyGPSDiagnostic ? "checkmark" : "doc.on.doc")
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(didCopyGPSDiagnostic ? "Erreur copiée" : "Copier l'erreur")
            .task(id: didCopyGPSDiagnostic) {
                guard didCopyGPSDiagnostic else { return }
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                guard !Task.isCancelled else { return }
                didCopyGPSDiagnostic = false
            }
            Button {
                DiagnosticExport.share(gpsDiagnosticText(detail), name: "diagnostic-gps")
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Exporter le diagnostic")
        }
    }

    private func gpsDiagnosticText(_ detail: String) -> String {
        let details = connectionDiagnosticDetails().components(separatedBy: "\n").joined(separator: ", ")
        return "Note's GPS:\n\(detail)\n\(details)"
    }

    @ViewBuilder
    private var pinControls: some View {
        if let coord = coordinate {
            Text(String(format: "%.6f, %.6f", coord.latitude, coord.longitude))
                .font(.footnote.monospaced())
                .foregroundStyle(.secondary)
            if let active = simulatedCoordinate, !NoteMapView.sameCoordinate(active, coord) {
                Label(
                    String(format: "Position active : %.6f, %.6f — « Simuler la position » la déplace ici.", active.latitude, active.longitude),
                    systemImage: "location.fill"
                )
                .font(.caption.monospaced())
                .foregroundStyle(.blue)
                .multilineTextAlignment(.center)
            }
        } else {
            Text("Touche la carte ou cherche un lieu.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }

        HStack(spacing: 12) {
            Button("Arrêter", action: clear)
                .buttonStyle(.bordered)
                .tint(.red)
                .disabled(!pairingExists || isBusy || !hasActiveSimulation)

            Button("Simuler la position", action: simulate)
                .buttonStyle(.borderedProminent)
                .disabled(coordinate == nil || !pairingExists || isBusy || isLoadingRoute)

            resetSelectionButton

            Button {
                showSaveBookmark = true
            } label: {
                Image(systemName: "bookmark")
            }
            .buttonStyle(.bordered)
            .tint(.blue)
            .accessibilityLabel("Ajouter le lieu aux favoris")
            .disabled(coordinate == nil)
        }
    }

    private var canStartRouteSimulation: Bool {
        pairingExists && !isBusy && !isRouteRunning && !isLoadingRoute && !isPrefetchingRouteSpeeds
            && routePlan != nil && !routePlaybackSamples.isEmpty
    }

    private var liveSpeedControls: some View {
        HStack(spacing: 10) {
            Button {
                changePlaybackSpeed(increase: false)
            } label: {
                Image(systemName: "minus.circle")
                    .frame(width: 30, height: 24)
            }
            .disabled(playbackSpeed.multiplier <= RoutePlaybackSpeedControl.minimumMultiplier + 0.001)
            .accessibilityLabel("Ralentir la simulation")

            Text("×\(RouteSpeedParser.formatMultiplier(playbackSpeed.multiplier))")
                .font(.footnote.monospacedDigit().weight(.semibold))
                .frame(minWidth: 38)

            Button {
                changePlaybackSpeed(increase: true)
            } label: {
                Image(systemName: "plus.circle")
                    .frame(width: 30, height: 24)
            }
            .disabled(playbackSpeed.multiplier >= RoutePlaybackSpeedControl.maximumMultiplier - 0.001)
            .accessibilityLabel("Accélérer la simulation")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    private func routeIconButton(_ systemName: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.footnote.weight(.medium))
                .frame(width: 26, height: 24)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .accessibilityLabel(label)
    }

    private var routeControls: some View {
        VStack(spacing: 6) {
            if isLoadingRoute {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Calcul de l'itinéraire…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if isPrefetchingRouteSpeeds {
                HStack(spacing: 6) {
                    if let percent = routeSpeedPrefetchPercent {
                        ProgressView(value: Double(percent), total: 100)
                            .controlSize(.small)
                            .frame(width: 64)
                        Text(travelMode == .driving ? "Limitations… \(percent) %" : "Préparation… \(percent) %")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ProgressView().controlSize(.small)
                        Text(travelMode == .driving ? "Limitations…" : "Préparation…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } else if isShowingCompletedRoute, simulationSession.hasReachedRouteDestination {
                Text("Arrivée atteinte.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !isLoadingRoute, routePlan == nil, !isPrefetchingRouteSpeeds {
                Text(routeStartSelection == nil ? "Choisis un départ." : (routeEndSelection == nil ? "Choisis une arrivée." : "Itinéraire…"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !isLoadingRoute, let routeSummaryText {
                Text(routeSummaryText)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }

            if isRouteRunning {
                liveSpeedControls
            }

            HStack(spacing: 6) {
                routeIconButton("map", label: "Aperçu de l'itinéraire") { presentRoutePreview() }
                    .disabled(routePlan == nil || isBusy || isRouteRunning)
                routeIconButton("slider.horizontal.3", label: "Réglages du trajet") { showRouteSettings = true }
                    .disabled(isBusy || isRouteRunning || isLoadingRoute || isPrefetchingRouteSpeeds)
                routeIconButton("bookmark", label: "Ajouter l'itinéraire aux favoris") { showSaveBookmark = true }
                    .disabled(routeStartSelection == nil || routeEndSelection == nil)
                resetSelectionButton
                    .controlSize(.small)
                    .font(.footnote.weight(.medium))
                Spacer(minLength: 2)
                if hasActiveSimulation {
                    Button("Arrêter", action: clear)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .font(.footnote)
                        .tint(.red)
                        .disabled(!pairingExists || isBusy)
                }
                Button("Démarrer", action: simulateRoute)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .font(.footnote.weight(.semibold))
                    .disabled(!canStartRouteSimulation)
            }

            if travelMode == .driving, routePlan != nil {
                routeAttributionLink
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
    }

    private var resetSelectionButton: some View {
        let hasSelection = isRouteMode ? routeStartSelection != nil || routeEndSelection != nil : coordinate != nil
        return Button {
            if isRouteMode {
                resetRouteSelection()
            } else {
                dismissLocationSearch()
                coordinate = nil
                searchText = ""
            }
        } label: {
            Image(systemName: "arrow.counterclockwise")
        }
        .buttonStyle(.bordered)
        .accessibilityLabel(isRouteMode ? "Réinitialiser l'itinéraire" : "Réinitialiser la position")
        .disabled(!hasSelection || isBusy || isRouteRunning)
    }

    private func simulate() {
        guard pairingExists, let coord = coordinate, !isBusy else { return }
        startSimulation(.point(coord))
    }

    private func simulateRoute() {
        guard pairingExists,
              routePlan != nil,
              routePlaybackSamples.first?.coordinate != nil,
              !isBusy, !isRouteRunning else {
            return
        }
        startSimulation(.route)
    }

    /// Démarre la simulation demandée. En 5G seule (sans Wi-Fi), iOS refuse
    /// une nouvelle liaison : on ouvre l'assistant de liaison, qui crée la
    /// liaison dès que Wi-Fi / données coupées / mode avion le permettent,
    /// puis le démarrage reprend tout seul.
    private func startSimulation(_ start: PendingLinkStart) {
        guard let coordinate = startCoordinate(start) else { return }
        if !linkCenter.linkOpen, linkCenter.isCellularOnly {
            presentLinkGuide(pending: start)
            return
        }
        performSimulationStart(start, at: coordinate)
    }

    private func startCoordinate(_ start: PendingLinkStart) -> CLLocationCoordinate2D? {
        switch start {
        case .point(let coordinate):
            return coordinate
        case .route:
            return routePlaybackSamples.first?.coordinate
        }
    }

    private func performSimulationStart(_ start: PendingLinkStart, at coordinate: CLLocationCoordinate2D) {
        let isRoute: Bool
        if case .route = start { isRoute = true } else { isRoute = false }
        replaceSimulation(
            at: coordinate,
            start: start,
            errorTitle: isRoute ? "Simulation d'itinéraire impossible" : "Simulation impossible",
            errorMessage: { code in gpsErrorMessage(code: code) }
        ) {
            switch start {
            case .point(let point):
                routePlaybackCoordinate = nil
                beginBackgroundTask()
                LocationSimulationSession.shared.clearRoute()
                startResendLoop(with: point)
            case .route:
                performRouteStart(at: coordinate)
            }
        }
    }

    private func performPendingLinkStart(_ start: PendingLinkStart) {
        guard let coordinate = startCoordinate(start) else { return }
        performSimulationStart(start, at: coordinate)
    }

    private func performRouteStart(at firstCoordinate: CLLocationCoordinate2D) {
        guard let routePlan else { return }
        beginBackgroundTask()
        isShowingCompletedRoute = false
        let speedPlan = routeSpeedPlan
        let duration = speedPlan?.totalDuration
            ?? routePlaybackSamples.reduce(0) { $0 + $1.delayFromPrevious }
        let routeID = LocationSimulationSession.shared.startRoute(
            at: firstCoordinate,
            coordinates: routePlan.displayCoordinates,
            travelMode: travelMode,
            segmentSpeeds: routeSegmentSpeeds,
            distance: routePlaybackSamples.last?.distanceAlongRoute ?? routePlan.distance,
            duration: duration
        )
        simulatedCoordinate = nil
        routePlaybackCoordinate = firstCoordinate
        playbackSpeed.reset()
        startRoutePlayback(routeID: routeID, speedPlan: speedPlan)
    }

    private func replaceSimulation(
        at coordinate: CLLocationCoordinate2D,
        start: PendingLinkStart,
        errorTitle: String,
        errorMessage: @escaping (Int32) -> String,
        onSuccess: @escaping () -> Void
    ) {
        // Keep a resend of the old position from landing after the replacement.
        simulationSession.pauseResending()
        isBusy = true
        LocationSimulationCommandQueue.shared.async {
            let code = locationUpdateCode(for: coordinate)
            DispatchQueue.main.async {
                isBusy = false
                if code == 0 {
                    connectionErrorMessage = nil
                    onSuccess()
                } else if isLinkFailureCode(code) {
                    simulationSession.resumeResending()
                    presentLinkGuide(pending: start)
                } else {
                    simulationSession.resumeResending()
                    alertTitle = errorTitle
                    alertMessage = "\(errorMessage(code)) (code \(code))"
                    connectionErrorMessage = alertMessage
                    locationConnectionNotice = nil
                    showAlert = true
                }
            }
        }
    }

    /// Codes qui signifient « liaison indisponible » (tunnel refusé ou liaison
    /// perdue) : l'assistant de liaison prend le relais au lieu d'une alerte.
    private func isLinkFailureCode(_ code: Int32) -> Bool {
        code == 3 || code == 9 || code == 10 || code == 13
    }

    // MARK: Assistant de liaison

    private var linkGuidePendingMessage: String? {
        if pendingLinkStart != nil {
            return "La simulation démarrera automatiquement dès que la liaison sera créée. Tu pourras ensuite remettre les données cellulaires ou couper le Wi-Fi : la 5G reste allumée."
        }
        if isRouteRunning {
            return "La simulation d'itinéraire est en pause à la dernière position. Elle reprendra automatiquement dès que la liaison sera rétablie."
        }
        if hasActiveSimulation {
            return "La position est maintenue à la dernière valeur connue. Elle sera renvoyée automatiquement dès que la liaison sera rétablie."
        }
        return nil
    }

    private func presentLinkGuide(pending: PendingLinkStart?) {
        pendingLinkStart = pending
        linkCenter.beginTrying()
        if !showLinkGuide {
            showLinkGuide = true
        }
    }

    /// Appelé quand la liaison tombe pendant une simulation active : tente la
    /// réouverture en arrière-plan et propose l'assistant si l'app est visible.
    private func ensureLinkGuideForLostLink() {
        guard hasActiveSimulation else { return }
        linkCenter.beginTrying()
        guard UIApplication.shared.applicationState != .background else { return }
        if !showLinkGuide {
            showLinkGuide = true
        }
    }

    private func linkGuideDismissed() {
        pendingLinkStart = nil
        if linkCenter.linkOpen {
            linkCenter.endTrying()
        } else if !hasActiveSimulation {
            linkCenter.endTrying()
        }
    }

    private func runLocationCommand(
        errorTitle: String,
        errorMessage: @escaping (Int32) -> String,
        operation: @escaping () -> Int32,
        onFailure: @escaping () -> Void = {},
        onSuccess: @escaping () -> Void
    ) {
        isBusy = true
        LocationSimulationCommandQueue.shared.async {
            let code = operation()
            DispatchQueue.main.async {
                isBusy = false
                if code == 0 {
                    connectionErrorMessage = nil
                    onSuccess()
                } else {
                    onFailure()
                    alertTitle = errorTitle
                    alertMessage = "\(errorMessage(code)) (code \(code))"
                    connectionErrorMessage = alertMessage
                    locationConnectionNotice = nil
                    showAlert = true
                }
            }
        }
    }

    private func clear() {
        guard pairingExists, !isBusy else { return }
        pendingLinkStart = nil
        linkCenter.endTrying()
        if showLinkGuide { showLinkGuide = false }
        cancelRoutePlayback(resetMarker: true)
        stopResendLoop()
        LocationSimulationSession.shared.clearRoute()
        runLocationCommand(
            errorTitle: "Échec de l'arrêt",
            errorMessage: { code in gpsErrorMessage(code: code) },
            operation: clear_simulated_location
        ) {
            endBackgroundTask()
            LocationSimulationSession.shared.stop()
            locationConnectionNotice = nil
        }
    }

    private func beginBackgroundTask() {
        guard backgroundTaskID == .invalid else { return }
        backgroundTaskID = UIApplication.shared.beginBackgroundTask { endBackgroundTask() }
    }

    private func endBackgroundTask() {
        guard backgroundTaskID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTaskID)
        backgroundTaskID = .invalid
    }

    private func startResendLoop(with coordinate: CLLocationCoordinate2D) {
        simulatedCoordinate = coordinate
        LocationSimulationSession.shared.startResending(at: coordinate) {
            // En 5G seule, une nouvelle liaison est refusée par iOS : ne pas
            // insister toutes les 4 s, l'assistant s'en charge dès que le
            // chemin réseau le permet (Wi-Fi, données coupées, mode avion).
            if !LocationLinkCenter.shared.linkOpen, LocationLinkCenter.shared.isCellularOnly {
                ensureLinkGuideForLostLink()
                return
            }
            LocationSimulationCommandQueue.shared.async {
                let code = locationUpdateCode(for: coordinate)
                if isLinkFailureCode(code) {
                    DispatchQueue.main.async {
                        ensureLinkGuideForLostLink()
                    }
                }
            }
        }
    }

    private func stopResendLoop() {
        LocationSimulationSession.shared.pauseResending()
        simulatedCoordinate = nil
    }

    private func cancelRoutePlayback(resetMarker: Bool) {
        routePlaybackTask?.cancel()
        routePlaybackTask = nil
        playbackSpeed.reset()
        if resetMarker {
            routePlaybackCoordinate = nil
        }
    }

    private func selectPin(_ coordinate: CLLocationCoordinate2D) {
        guard !isRouteRunning else { return }
        self.coordinate = coordinate
        focusMap(on: coordinate)
    }

    private func focusMap(on coordinate: CLLocationCoordinate2D) {
        focusOnCoordinate(coordinate, meters: 1000)
    }

    private func selectMapPoint(_ coordinate: CLLocationCoordinate2D) {
        guard !isBusy, !isRouteRunning else { return }
        let field = isRouteMode
            ? focusedSearchField ?? (routeStartSelection == nil ? .start : .end)
            : .pin
        applySearchSelection(.init(title: coordinateName(coordinate), coordinate: coordinate), field: field)
    }

    private func toggleRouteMode() {
        searchRequests.removeAll()
        dismissLocationSearch()
        isRouteMode.toggle()
        if isRouteMode {
            if routeStartSelection == nil, let coordinate {
                let title = searchText.isEmpty ? coordinateName(coordinate) : searchText
                routeStartSelection = .init(title: title, coordinate: coordinate)
                startSearchText = title
            }
            refreshRoute()
        } else {
            resetRoutePlan()
            if simulationSession.hasReachedRouteDestination, let destination = simulationSession.coordinate {
                searchText = coordinateName(destination)
                selectPin(destination)
            } else if coordinate == nil, let start = routeStartSelection {
                searchText = start.title
                selectPin(start.coordinate)
            } else if let coordinate {
                focusMap(on: coordinate)
            }
        }
    }

    private func swapRouteEndpoints() {
        dismissLocationSearch()
        searchRequests[.start] = nil
        searchRequests[.end] = nil
        let oldStart = routeStartSelection
        let oldStartText = startSearchText
        routeStartSelection = routeEndSelection
        startSearchText = destinationSearchText
        routeEndSelection = oldStart
        destinationSearchText = oldStartText
        importedTrack = importedTrack.map { Array($0.reversed()) }
        refreshRoute()
    }

    private func resetRouteSelection() {
        searchRequests.removeAll()
        dismissLocationSearch()
        resetRoutePlan()
        routeStartSelection = nil
        routeEndSelection = nil
        startSearchText = ""
        destinationSearchText = ""
        importedTrack = nil
        savedDrivingRoute = nil
    }

    private func resetRoutePlan() {
        isShowingCompletedRoute = false
        routeLoadTask?.cancel()
        routeLoadTask = nil
        routeSpeedPrefetchTask?.cancel()
        routeSpeedPrefetchTask = nil
        routeRequestID = UUID()
        setRoutePlan(nil)
        routePlaybackSamples = []
        routeSegmentSpeeds = nil
        routeSpeedPlan = nil
        routeExtensionNotice = nil
        routePlaybackCoordinate = nil
        routeSpeedPrefetchPercent = nil
        isLoadingRoute = false
        isPrefetchingRouteSpeeds = false
        baseRouteGeometry = nil
        routeMinimumOptions = []
        selectedMinimumDistance = 0
    }

    private func refreshRoute(savedDrivingRoute: LocationBookmark.DrivingRoute? = nil, autoPresentPreview: Bool = true) {
        resetRoutePlan()
        self.savedDrivingRoute = nil

        guard let routeStart = routeStartSelection?.coordinate,
              let routeEnd = routeEndSelection?.coordinate else {
            if let point = routeStartSelection?.coordinate ?? routeEndSelection?.coordinate {
                focusMap(on: point)
            }
            return
        }

        let requestID = routeRequestID
        let mode = travelMode
        let selectedPathKind = pathKind

        // Favori voiture : tracé et vitesses par portion déjà enregistrés.
        if mode == .driving, let savedDrivingRoute,
           savedDrivingRoute.track.count > 1,
           savedDrivingRoute.segmentSpeeds.count == savedDrivingRoute.track.count - 1,
           savedDrivingRoute.segmentSpeeds.allSatisfy({ $0.isFinite && $0 > 0 }) {
            let savedTrack = savedDrivingRoute.track.map(\.coordinate)
            let savedDistance = distanceAlong(savedTrack)
            var realDuration = savedDistance / RouteSpeedSimulator.defaultDrivingLimit
            var simulated = 0.0
            for (index, pair) in zip(savedTrack, savedTrack.dropFirst()).enumerated() {
                let segment = CLLocation(latitude: pair.0.latitude, longitude: pair.0.longitude)
                    .distance(from: CLLocation(latitude: pair.1.latitude, longitude: pair.1.longitude))
                simulated += segment / savedDrivingRoute.segmentSpeeds[index]
            }
            if simulated > 0 { realDuration = simulated }
            self.savedDrivingRoute = savedDrivingRoute
            let base = RouteGeometryResult(coordinates: savedTrack, distance: savedDistance,
                                           expectedTravelTime: realDuration, extended: false)
            routeLoadTask = Task {
                await self.deliverBaseRoute(
                    base,
                    requestID: requestID,
                    mode: mode,
                    savedSegmentSpeeds: savedDrivingRoute.segmentSpeeds,
                    imported: importedTrack != nil,
                    preSampled: true,
                    autoPresentPreview: autoPresentPreview
                )
            }
            return
        }

        // Tracé importé (GPX/CSV) : le trajet réel est le tracé lui-même.
        if let importedTrack {
            let distance = distanceAlong(importedTrack)
            let duration = distance / max(0.5, initialRouteFallbackSpeed())
            let base = RouteGeometryResult(coordinates: importedTrack, distance: distance,
                                           expectedTravelTime: duration, extended: false)
            routeLoadTask = Task {
                await self.deliverBaseRoute(
                    base,
                    requestID: requestID,
                    mode: mode,
                    imported: true,
                    autoPresentPreview: autoPresentPreview
                )
            }
            return
        }

        let startPoint = MKMapPoint(routeStart)
        let endPoint = MKMapPoint(routeEnd)
        let bounds = MKMapRect(x: min(startPoint.x, endPoint.x), y: min(startPoint.y, endPoint.y),
                               width: abs(startPoint.x - endPoint.x), height: abs(startPoint.y - endPoint.y))
        let padding = 500 * MKMapPointsPerMeterAtLatitude(routeEnd.latitude)
        focusOnMapRect(bounds.insetBy(dx: -max(padding, bounds.width * 0.1), dy: -max(padding, bounds.height * 0.1)))
        isLoadingRoute = true

        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: routeStart))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: routeEnd))
        request.requestsAlternateRoutes = false
        request.transportType = mode.transportType

        routeLoadTask = Task {
            do {
                let baseGeometry = try await calculateRouteGeometry(
                    start: routeStart,
                    end: routeEnd,
                    mode: mode,
                    pathKind: selectedPathKind,
                    fallbackRequest: request
                )
                guard !Task.isCancelled else { return }
                await self.deliverBaseRoute(
                    baseGeometry,
                    requestID: requestID,
                    mode: mode,
                    autoPresentPreview: autoPresentPreview
                )
            } catch is CancellationError {
                await MainActor.run {
                    guard routeRequestID == requestID else { return }
                    isLoadingRoute = false
                    isPrefetchingRouteSpeeds = false
                }
            } catch {
                await MainActor.run {
                    guard routeRequestID == requestID else { return }
                    isLoadingRoute = false
                    isPrefetchingRouteSpeeds = false
                    alertTitle = "Itinéraire impossible"
                    alertMessage = error.localizedDescription
                    showAlert = true
                }
            }
        }
    }

    // MARK: - Itinéraire : géométrie OSRM/MapKit, distance minimale

    /// Un tronçon d'itinéraire : OSRM en ligne, sinon le réseau routier
    /// téléchargé avec la carte (itinéraire hors ligne), sinon nil (MapKit).
    private func routeLeg(
        from start: CLLocationCoordinate2D,
        to end: CLLocationCoordinate2D,
        mode: RouteTravelMode,
        pathKind: RoutePathKind
    ) async -> RouteGeometryResult? {
        let footAllowed = mode != .driving && pathKind == .roadsAndPaths
        if let osrm = try? await RouteOSRMService.route(from: start, to: end, footAllowed: footAllowed, timeout: 10),
           osrm.coordinates.count > 1, osrm.distance > 0 {
            return adjustedRouteTime(osrm, mode: mode)
        }
        let regions = OfflineMapStore.shared.regions
        if let offline = await OfflineRouteEngine.shared.route(from: start, to: end, footAllowed: footAllowed, regions: regions),
           offline.coordinates.count > 1, offline.distance > 0 {
            let distanceText = RouteSpeedParser.formatDistanceKilometers(offline.distance)
            let modeText = footAllowed ? "à pied" : "voiture"
            await MainActor.run {
                LogManager.shared.addInfoLog("Itinéraire hors ligne · notes.gps.offlineRoute · \(distanceText) · mode \(modeText)")
            }
            return adjustedRouteTime(offline, mode: mode)
        }
        return nil
    }

    private func adjustedRouteTime(_ result: RouteGeometryResult, mode: RouteTravelMode) -> RouteGeometryResult {
        var adjusted = result
        if mode != .driving, let fixed = mode.fixedSpeed, fixed > 0 {
            adjusted.expectedTravelTime = result.distance / fixed
        }
        return adjusted
    }

    private func calculateRouteGeometry(
        start: CLLocationCoordinate2D,
        end: CLLocationCoordinate2D,
        mode: RouteTravelMode,
        pathKind: RoutePathKind,
        fallbackRequest: MKDirections.Request
    ) async throws -> RouteGeometryResult {
        if let leg = await routeLeg(from: start, to: end, mode: mode, pathKind: pathKind) {
            return leg
        }
        let response = try await MKDirections(request: fallbackRequest).calculate()
        guard let route = response.routes.first else {
            throw NSError(
                domain: "NotesItineraire",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Aucun itinéraire pour ce mode de déplacement."]
            )
        }
        let coordinates = route.polyline.coordinateArray
        let expectedTime: TimeInterval
        if mode != .driving, let fixed = mode.fixedSpeed, fixed > 0, route.distance > 0 {
            expectedTime = route.distance / fixed
        } else {
            expectedTime = route.expectedTravelTime
        }
        return RouteGeometryResult(
            coordinates: coordinates,
            distance: route.distance,
            expectedTravelTime: expectedTime
        )
    }

    private func extendRouteGeometryIfNeeded(
        _ geometry: RouteGeometryResult,
        start: CLLocationCoordinate2D,
        end: CLLocationCoordinate2D,
        minDistance: CLLocationDistance?,
        mode: RouteTravelMode
    ) async -> RouteGeometryResult {
        guard let minDistance, geometry.distance + 1 < minDistance,
              geometry.coordinates.count > 1 else {
            return geometry
        }
        let extra = minDistance - geometry.distance
        let baseBearing = bearingDegrees(from: end, to: start)
        let radii: [CLLocationDistance] = [
            max(extra * 0.6, 400),
            max(extra * 1.1, 800),
            max(extra * 1.8, 1500)
        ]
        let angleOffsets: [Double] = [0, 55, -55, 115, -115]
        var attempts = 0
        for radius in radii {
            for offset in angleOffsets {
                if Task.isCancelled { return geometry }
                if attempts >= 6 { break }
                attempts += 1
                let via = offsetCoordinate(from: start, bearingDegrees: baseBearing + offset, distanceMeters: radius)
                guard let legs = await routeViaWaypoint(start: start, via: via, end: end, mode: mode) else {
                    continue
                }
                let combined = combineRouteCoordinates(legs.first, legs.second)
                let combinedDistance = distanceAlong(combined)
                if combinedDistance + 1 >= minDistance {
                    return RouteGeometryResult(
                        coordinates: combined,
                        distance: combinedDistance,
                        expectedTravelTime: legs.travelTime,
                        extended: true
                    )
                }
            }
        }
        let pingPong = extendCoordinatesByPingPong(geometry.coordinates, minDistance: minDistance)
        let distance = distanceAlong(pingPong)
        let speedFactor = geometry.distance > 0 ? distance / geometry.distance : 1
        return RouteGeometryResult(
            coordinates: pingPong,
            distance: distance,
            expectedTravelTime: geometry.expectedTravelTime * speedFactor,
            extended: true
        )
    }

    private func routeViaWaypoint(
        start: CLLocationCoordinate2D,
        via: CLLocationCoordinate2D,
        end: CLLocationCoordinate2D,
        mode: RouteTravelMode
    ) async -> (first: [CLLocationCoordinate2D], second: [CLLocationCoordinate2D], travelTime: TimeInterval)? {
        // Détour par un point : même chaîne que l'itinéraire de base (OSRM,
        // réseau routier hors ligne, puis MapKit), pour que le prolongement
        // « distance minimale » marche aussi en mode avion.
        guard let firstLeg = await routeLeg(from: start, to: via, mode: mode, pathKind: pathKind),
              let secondLeg = await routeLeg(from: via, to: end, mode: mode, pathKind: pathKind),
              firstLeg.coordinates.count > 1, secondLeg.coordinates.count > 1 else {
            return nil
        }
        return (firstLeg.coordinates, secondLeg.coordinates, firstLeg.expectedTravelTime + secondLeg.expectedTravelTime)
    }

    private func combineRouteCoordinates(
        _ first: [CLLocationCoordinate2D],
        _ second: [CLLocationCoordinate2D]
    ) -> [CLLocationCoordinate2D] {
        guard !first.isEmpty else { return second }
        guard !second.isEmpty else { return first }
        return first + second.dropFirst()
    }

    /// Prolonge un tracé en aller-retour le long de lui-même jusqu'à atteindre
    /// la distance minimale (le trajet se termine toujours à destination).
    private func extendCoordinatesByPingPong(
        _ coordinates: [CLLocationCoordinate2D],
        minDistance: CLLocationDistance
    ) -> [CLLocationCoordinate2D] {
        guard coordinates.count > 1, minDistance > 0 else { return coordinates }
        var result = coordinates
        let reversed = Array(coordinates.reversed())
        var total = distanceAlong(result)
        var iterations = 0
        while total + 1 < minDistance && iterations < 60 {
            result.append(contentsOf: reversed.dropFirst())
            result.append(contentsOf: coordinates.dropFirst())
            total = distanceAlong(result)
            iterations += 1
        }
        return result
    }

    private func bearingDegrees(from start: CLLocationCoordinate2D, to end: CLLocationCoordinate2D) -> Double {
        let lat1 = start.latitude * .pi / 180
        let lat2 = end.latitude * .pi / 180
        let deltaLongitude = (end.longitude - start.longitude) * .pi / 180
        let y = sin(deltaLongitude) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(deltaLongitude)
        let degrees = atan2(y, x) * 180 / .pi
        return (degrees + 360).truncatingRemainder(dividingBy: 360)
    }

    private func offsetCoordinate(
        from start: CLLocationCoordinate2D,
        bearingDegrees: Double,
        distanceMeters: Double
    ) -> CLLocationCoordinate2D {
        let earthRadius = 6371000.0
        let angularDistance = distanceMeters / earthRadius
        let bearing = bearingDegrees * .pi / 180
        let lat1 = start.latitude * .pi / 180
        let lon1 = start.longitude * .pi / 180
        let lat2 = asin(sin(lat1) * cos(angularDistance) + cos(lat1) * sin(angularDistance) * cos(bearing))
        let lon2 = lon1 + atan2(
            sin(bearing) * sin(angularDistance) * cos(lat1),
            cos(angularDistance) - sin(lat1) * sin(lat2)
        )
        return CLLocationCoordinate2D(latitude: lat2 * 180 / .pi, longitude: lon2 * 180 / .pi)
    }

    // MARK: - Réglages de vitesse : configuration, persistance, favoris

    private func currentSpeedConfiguration() -> RouteSpeedConfiguration {
        let manualSpeed: CLLocationSpeed?
        switch speedEntryMode {
        case .auto:
            manualSpeed = nil
        case .kilometersPerHour:
            manualSpeed = RouteSpeedParser.speedMpsFromKilometersPerHourText(speedKmhText)
        case .pace:
            manualSpeed = RouteSpeedParser.speedMpsFromPaceText(paceText)
        }
        let minSpeed = RouteSpeedParser.speedMpsFromKilometersPerHourText(minSpeedKmhText)
        let maxSpeed = RouteSpeedParser.speedMpsFromKilometersPerHourText(maxSpeedKmhText)
        return RouteSpeedConfiguration(
            isDriving: travelMode == .driving,
            entryMode: speedEntryMode,
            enteredSpeedMps: manualSpeed,
            walkingStyle: walkingAutoStyle,
            userMinSpeedMps: minSpeed,
            userMaxSpeedMps: maxSpeed
        )
    }

    private func initialRouteFallbackSpeed() -> CLLocationSpeed {
        let configuration = currentSpeedConfiguration()
        if let estimated = RouteSpeedSimulator.estimatedAverageSpeed(for: configuration), estimated > 0.2 {
            return estimated
        }
        if let fixed = travelMode.fixedSpeed, fixed > 0.2 {
            return fixed
        }
        return RouteSimulationDefaults.importedRouteFallbackSpeedMetersPerSecond
    }

    private func currentBookmarkSpeedSettings() -> LocationBookmark.SpeedSettings {
        LocationBookmark.SpeedSettings(
            entryMode: speedEntryMode.rawValue,
            speedKmhText: speedKmhText,
            paceText: paceText,
            walkingStyle: walkingAutoStyle.rawValue,
            minDistanceKmText: minDistanceKmText,
            pathKind: pathKind.rawValue,
            minSpeedKmhText: minSpeedKmhText,
            maxSpeedKmhText: maxSpeedKmhText
        )
    }

    private func applySpeedSettings(_ settings: LocationBookmark.SpeedSettings) {
        speedEntryMode = RouteSpeedEntryMode(rawValue: settings.entryMode) ?? .auto
        speedKmhText = settings.speedKmhText
        paceText = settings.paceText
        walkingAutoStyle = WalkingAutoStyle(rawValue: settings.walkingStyle) ?? .normal
        minDistanceKmText = settings.minDistanceKmText
        pathKind = RoutePathKind(rawValue: settings.pathKind) ?? .roadsAndPaths
        minSpeedKmhText = settings.minSpeedKmhText
        maxSpeedKmhText = settings.maxSpeedKmhText
    }

    private func loadRouteSpeedSettings() {
        let defaults = UserDefaults.standard
        if let raw = defaults.string(forKey: RouteSpeedSettingsKeys.entryMode),
           let mode = RouteSpeedEntryMode(rawValue: raw) {
            speedEntryMode = mode
        }
        if let value = defaults.string(forKey: RouteSpeedSettingsKeys.speedKmh) {
            speedKmhText = value
        }
        if let value = defaults.string(forKey: RouteSpeedSettingsKeys.pace) {
            paceText = value
        }
        if let raw = defaults.string(forKey: RouteSpeedSettingsKeys.walkingStyle),
           let style = WalkingAutoStyle(rawValue: raw) {
            walkingAutoStyle = style
        }
        if let value = defaults.string(forKey: RouteSpeedSettingsKeys.minDistanceKm) {
            minDistanceKmText = value
        }
        if let raw = defaults.string(forKey: RouteSpeedSettingsKeys.pathKind),
           let kind = RoutePathKind(rawValue: raw) {
            pathKind = kind
        }
        if let value = defaults.string(forKey: RouteSpeedSettingsKeys.minSpeedKmh) {
            minSpeedKmhText = value
        }
        if let value = defaults.string(forKey: RouteSpeedSettingsKeys.maxSpeedKmh) {
            maxSpeedKmhText = value
        }
    }

    private func saveRouteSpeedSettings() {
        let defaults = UserDefaults.standard
        defaults.set(speedEntryMode.rawValue, forKey: RouteSpeedSettingsKeys.entryMode)
        defaults.set(speedKmhText, forKey: RouteSpeedSettingsKeys.speedKmh)
        defaults.set(paceText, forKey: RouteSpeedSettingsKeys.pace)
        defaults.set(walkingAutoStyle.rawValue, forKey: RouteSpeedSettingsKeys.walkingStyle)
        defaults.set(minDistanceKmText, forKey: RouteSpeedSettingsKeys.minDistanceKm)
        defaults.set(pathKind.rawValue, forKey: RouteSpeedSettingsKeys.pathKind)
        defaults.set(minSpeedKmhText, forKey: RouteSpeedSettingsKeys.minSpeedKmh)
        defaults.set(maxSpeedKmhText, forKey: RouteSpeedSettingsKeys.maxSpeedKmh)
    }

    private var routeSettingsSheet: some View {
        RouteSimulationSettingsView(
            travelMode: $travelMode,
            speedEntryMode: $speedEntryMode,
            speedKmhText: $speedKmhText,
            paceText: $paceText,
            walkingAutoStyle: $walkingAutoStyle,
            realDistance: routePlan?.realDistance,
            minimumDistanceOptions: routeMinimumOptions,
            selectedMinimumDistance: minimumDistanceBinding,
            pathKind: $pathKind,
            minSpeedKmhText: $minSpeedKmhText,
            maxSpeedKmhText: $maxSpeedKmhText
        ) {
            saveRouteSpeedSettings()
            // Laisse la feuille de réglages se fermer avant de présenter
            // l'aperçu du nouvel itinéraire.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                refreshRoute()
            }
        }
    }

    private var routePreviewSheet: some View {
        RoutePreviewSheet(
            routeStart: routeStartSelection,
            routeEnd: routeEndSelection,
            plan: routePlan,
            polyline: routePolyline,
            travelMode: travelMode,
            pathKind: pathKind,
            speedPlan: routeSpeedPlan,
            speedEntryMode: speedEntryMode,
            walkingAutoStyle: walkingAutoStyle,
            usesSavedDrivingRoute: savedDrivingRoute != nil,
            minimumDistanceOptions: routeMinimumOptions,
            selectedMinimumDistance: selectedMinimumDistance,
            isLoadingRoute: isLoadingRoute,
            isPrefetchingSpeeds: isPrefetchingRouteSpeeds,
            prefetchPercent: routeSpeedPrefetchPercent,
            extensionNotice: routeExtensionNotice,
            offlineTilesEnabled: offlineTilesEnabled,
            canStart: canStartRouteSimulation,
            onSelectMinimumDistance: { value in selectMinimumDistance(value) },
            onEditSettings: { editSettingsFromPreview() },
            onStart: {
                showRoutePreview = false
                simulateRoute()
            },
            onClose: { showRoutePreview = false }
        )
    }

    private func startRoutePlayback(routeID: UUID, speedPlan: RouteSpeedPlan?) {
        let samples = routePlaybackSamples
        guard samples.count > 1 else { return }
        let totalDistance = samples.last?.distanceAlongRoute ?? 0
        let plannedTotal = samples.reduce(0) { $0 + max(0, $1.delayFromPrevious) }
        let fallbackAverage = plannedTotal > 0 ? totalDistance / plannedTotal : 1.0
        let targetSpeed = max(speedPlan?.averageSpeed ?? fallbackAverage, 0.2)
        let targetTotalDuration = totalDistance / targetSpeed
        var plannedSuffix = [TimeInterval](repeating: 0, count: samples.count + 1)
        for index in stride(from: samples.count - 1, through: 0, by: -1) {
            plannedSuffix[index] = plannedSuffix[index + 1] + max(0, samples[index].delayFromPrevious)
        }
        routePlaybackTask = Task {
            var lastSuccessfulCoordinate = samples.first?.coordinate
            var simulatedElapsed: TimeInterval = 0
            var trimFactor = 1.0

            for (offset, sample) in samples.dropFirst().enumerated() {
                let index = offset + 1
                // Multiplicateur choisi par l'utilisateur PENDANT le trajet :
                // les délais sont divisés par ce facteur, la correction de
                // moyenne continue de travailler en temps simulé (baseDelay).
                let multiplier = max(0.1, playbackSpeed.current())
                let plannedRemaining = max(plannedSuffix[index], 0.001)
                let remainingTarget = max(0.05, targetTotalDuration - simulatedElapsed)
                let rawCorrection = remainingTarget / plannedRemaining
                let smoothed = 0.7 * trimFactor + 0.3 * rawCorrection
                trimFactor = min(1.22, max(0.78, smoothed))
                let baseDelay = max(0.02, sample.delayFromPrevious * trimFactor)
                let delay = max(0.02, baseDelay / multiplier)
                simulatedElapsed += baseDelay
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                guard !Task.isCancelled,
                      await LocationSimulationSession.shared.waitUntilPlaying(routeID),
                      !Task.isCancelled,
                      LocationSimulationSession.shared.isCurrentRoute(routeID) else {
                    return
                }

                let code = await sendLocationUpdateResilient(for: sample.coordinate, routeID: routeID)
                guard LocationSimulationSession.shared.isCurrentRoute(routeID) else { return }
                guard let code else { return }
                guard code == 0 else {
                    await MainActor.run {
                        routePlaybackTask = nil
                        routePlaybackCoordinate = lastSuccessfulCoordinate
                        LocationSimulationSession.shared.clearRoute()
                        if let lastSuccessfulCoordinate {
                            startResendLoop(with: lastSuccessfulCoordinate)
                        }
                        alertTitle = "Simulation d'itinéraire impossible"
                        alertMessage = "Impossible de continuer l'itinéraire : \(gpsErrorMessage(code: code)) (code \(code))"
                        connectionErrorMessage = "Code \(code): Could not continue route simulation."
                        locationConnectionNotice = nil
                        showAlert = true
                    }
                    return
                }

                lastSuccessfulCoordinate = sample.coordinate
                await MainActor.run {
                    routePlaybackCoordinate = sample.coordinate
                    if sample.distanceAlongRoute < totalDistance {
                        let progress = sample.distanceAlongRoute / totalDistance
                        LocationSimulationSession.shared.updateCoordinate(sample.coordinate, progress: progress)
                    }
                }
            }

            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard LocationSimulationSession.shared.isCurrentRoute(routeID) else { return }
                routePlaybackTask = nil
                if let lastSuccessfulCoordinate {
                    isShowingCompletedRoute = true
                    routePlaybackCoordinate = lastSuccessfulCoordinate
                    LocationSimulationSession.shared.holdRouteDestination(at: lastSuccessfulCoordinate) {
                        LocationSimulationCommandQueue.shared.async {
                            _ = locationUpdateCode(for: lastSuccessfulCoordinate)
                        }
                    }
                }
            }
        }
    }

    /// Envoie une position d'itinéraire. Si la liaison tombe (5G seule), attend
    /// qu'elle soit rétablie via l'assistant de liaison, puis renvoie la MÊME
    /// position : l'itinéraire reprend sans saut.
    /// Retourne nil si la tâche est annulée ou l'itinéraire remplacé.
    private func sendLocationUpdateResilient(for coordinate: CLLocationCoordinate2D, routeID: UUID) async -> Int32? {
        while !Task.isCancelled {
            let code = await sendLocationUpdate(for: coordinate)
            if code == 0 { return 0 }
            guard isLinkFailureCode(code) else { return code }
            await MainActor.run {
                guard LocationSimulationSession.shared.isCurrentRoute(routeID) else { return }
                ensureLinkGuideForLostLink()
            }
            while !Task.isCancelled {
                let current = await MainActor.run { LocationSimulationSession.shared.isCurrentRoute(routeID) }
                guard current else { return nil }
                let open = await MainActor.run { linkCenter.linkOpen }
                if open { break }
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
            guard !Task.isCancelled,
                  LocationSimulationSession.shared.isCurrentRoute(routeID) else { return nil }
        }
        return nil
    }

    private func sendLocationUpdate(for coordinate: CLLocationCoordinate2D) async -> Int32 {
        await withCheckedContinuation { continuation in
            LocationSimulationCommandQueue.shared.async {
                continuation.resume(returning: locationUpdateCode(for: coordinate))
            }
        }
    }

    private func locationUpdateCode(for coordinate: CLLocationCoordinate2D) -> Int32 {
        simulate_location(deviceIP, coordinate.latitude, coordinate.longitude, pairingFilePath)
    }
}


// MARK: - Réglages du trajet (vitesse, distance minimale, type d'itinéraire)

private struct RouteSimulationSettingsView: View {
    @Binding var travelMode: RouteTravelMode
    @Binding var speedEntryMode: RouteSpeedEntryMode
    @Binding var speedKmhText: String
    @Binding var paceText: String
    @Binding var walkingAutoStyle: WalkingAutoStyle
    let realDistance: CLLocationDistance?
    let minimumDistanceOptions: [CLLocationDistance]
    @Binding var selectedMinimumDistance: CLLocationDistance
    @Binding var pathKind: RoutePathKind
    @Binding var minSpeedKmhText: String
    @Binding var maxSpeedKmhText: String
    let onApply: () -> Void

    @Environment(\.presentationMode) private var presentationMode
    @State private var errorMessage: String?
    @State private var pendingMinDistance: CLLocationDistance = 0

    var body: some View {
        NavigationView {
            Form {
                travelSection
                speedSection
                boundsSection
                itinerarySection
                applySection
            }
            .onAppear { pendingMinDistance = selectedMinimumDistance }
            .navigationTitle("Réglages du trajet")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { presentationMode.wrappedValue.dismiss() }
                }
            }
            .alert("Réglage invalide", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .navigationViewStyle(.stack)
    }

    private var travelSection: some View {
        Section(header: Text("Déplacement"), footer: Text("À pied : la vitesse varie de façon naturelle entre les bornes. En voiture : la vitesse suit les limitations de vitesse des routes empruntées, avec de légères variations autour de chaque limitation.")) {
            Picker("Déplacement", selection: $travelMode) {
                ForEach(RouteTravelMode.selectableModes, id: \.self) { mode in
                    Label(mode.title, systemImage: mode.icon).tag(mode)
                }
            }
            .pickerStyle(.segmented)
        }
    }

    private var speedSection: some View {
        Section(header: Text("Vitesse moyenne"), footer: Text(speedFooter)) {
            Picker("Format", selection: $speedEntryMode) {
                ForEach(RouteSpeedEntryMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            if speedEntryMode == .kilometersPerHour {
                HStack {
                    TextField("Ex. 5", text: $speedKmhText)
                        .keyboardType(.decimalPad)
                    Text("km/h").foregroundColor(.secondary)
                }
            } else if speedEntryMode == .pace {
                HStack {
                    TextField("Ex. 5'30\"", text: $paceText)
                        .keyboardType(.numbersAndPunctuation)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Text("/km").foregroundColor(.secondary)
                }
            } else if travelMode != .driving {
                Picker("Style de marche", selection: $walkingAutoStyle) {
                    ForEach(WalkingAutoStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                Text(walkingAutoStyle.detail)
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else {
                Text("Auto voiture : la vitesse suit les limitations de vitesse de chaque portion, avec de légères variations autour de la limite. Aucune moyenne à saisir.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
    }

    private var boundsSection: some View {
        Section(header: Text("Bornes de vitesse"), footer: Text("Facultatif. Laisse vide pour utiliser les bornes automatiques. La vitesse varie entre ces deux limites pendant tout le trajet.")) {
            HStack {
                Text("Vitesse minimale")
                Spacer()
                TextField(minSpeedPlaceholder, text: $minSpeedKmhText)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 90)
                Text("km/h").foregroundColor(.secondary)
            }
            HStack {
                Text("Vitesse maximale")
                Spacer()
                TextField(maxSpeedPlaceholder, text: $maxSpeedKmhText)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 90)
                Text("km/h").foregroundColor(.secondary)
            }
        }
    }

    private var itinerarySection: some View {
        Section(header: Text("Itinéraire"), footer: Text(pathKind.detail)) {
            Picker("Type d'itinéraire", selection: $pathKind) {
                ForEach(RoutePathKind.allCases) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            if let realDistance, !minimumDistanceOptions.isEmpty {
                Picker("Distance minimale", selection: $pendingMinDistance) {
                    Text("Distance réelle (\(RouteSpeedParser.formatDistanceKilometers(realDistance)))").tag(0.0)
                    ForEach(minimumDistanceOptions, id: \.self) { option in
                        Text("\(RouteSpeedParser.formatDistanceKilometers(option)) (+\(RouteSpeedParser.formatDistanceDelta(option - realDistance)))").tag(option)
                    }
                }
                Text("Le choix part de la distance réelle : toute valeur proposée est strictement supérieure. Précision : 500 m à pied (1 km en voiture), puis 1, 2, 3, 4 et jusqu'à 5 km selon la longueur. L'itinéraire est prolongé par un détour pour parcourir au moins cette distance.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else {
                Text("La distance minimale se choisit dans l'aperçu de l'itinéraire, une fois le trajet réel calculé.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
    }

    private var applySection: some View {
        Section {
            Button {
                apply()
            } label: {
                Label("Appliquer et recalculer", systemImage: "checkmark.circle.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var speedFooter: String {
        switch speedEntryMode {
        case .auto:
            if travelMode == .driving {
                return "Auto : la vitesse s'adapte aux limitations de vitesse des routes, sans moyenne à saisir."
            }
            return "Auto : choisis un style de marche ; la moyenne et la plage de variation sont déterminées automatiquement."
        case .kilometersPerHour:
            return "La vitesse saisie est une moyenne cible sur l'ensemble du trajet : la vitesse réelle varie autour de cette moyenne."
        case .pace:
            return "Allure en minutes et secondes par kilomètre (ex. 5'30\"/km). C'est une moyenne cible sur tout le trajet."
        }
    }

    private var enteredSpeedMps: Double? {
        switch speedEntryMode {
        case .auto:
            return nil
        case .kilometersPerHour:
            return RouteSpeedParser.speedMpsFromKilometersPerHourText(speedKmhText)
        case .pace:
            return RouteSpeedParser.speedMpsFromPaceText(paceText)
        }
    }

    private var referenceTargetMps: Double? {
        if let entered = enteredSpeedMps { return entered }
        if travelMode != .driving { return walkingAutoStyle.meanSpeed }
        return nil
    }

    private var minSpeedPlaceholder: String {
        if let target = referenceTargetMps {
            let low = travelMode == .driving ? target * 0.88 : target * 0.72
            return RouteSpeedParser.formatKilometersPerHour(low)
        }
        return "Auto"
    }

    private var maxSpeedPlaceholder: String {
        if let target = referenceTargetMps {
            let high = travelMode == .driving ? target * 1.12 : target * 1.28
            return RouteSpeedParser.formatKilometersPerHour(high)
        }
        return "Auto"
    }

    private func apply() {
        if speedEntryMode == .kilometersPerHour, RouteSpeedParser.parseKilometersPerHour(speedKmhText) == nil {
            errorMessage = "Vitesse invalide. Exemples : 5 ou 5,5 (km/h)."
            return
        }
        if speedEntryMode == .pace, RouteSpeedParser.parsePaceSecondsPerKilometer(paceText) == nil {
            errorMessage = "Allure invalide. Exemple : 5'30\" (minutes et secondes par kilomètre)."
            return
        }
        let minSpeed: Double?
        if minSpeedKmhText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            minSpeed = nil
        } else if let value = RouteSpeedParser.parseKilometersPerHour(minSpeedKmhText) {
            minSpeed = value
        } else {
            errorMessage = "Vitesse minimale invalide (en km/h)."
            return
        }
        let maxSpeed: Double?
        if maxSpeedKmhText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            maxSpeed = nil
        } else if let value = RouteSpeedParser.parseKilometersPerHour(maxSpeedKmhText) {
            maxSpeed = value
        } else {
            errorMessage = "Vitesse maximale invalide (en km/h)."
            return
        }
        if let minSpeed, let maxSpeed, minSpeed >= maxSpeed {
            errorMessage = "La vitesse minimale doit être inférieure à la vitesse maximale."
            return
        }
        errorMessage = nil
        if pendingMinDistance != selectedMinimumDistance {
            selectedMinimumDistance = pendingMinDistance
        }
        onApply()
        presentationMode.wrappedValue.dismiss()
    }
}

// MARK: - Aperçu de l'itinéraire (trajet réel, distance minimale, simulation)

private struct RoutePreviewRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
            Spacer(minLength: 12)
            Text(value)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }
}

/// Aperçu affiché après le calcul du trajet : carte du tracé, distance et
/// durée RÉELLES, choix de la distance minimale (strictement supérieure à la
/// distance réelle, échelle 500 m / 1 km puis 1 à 5 km), résumé de la vitesse
/// simulée (limitations recherchées uniquement en mode voiture) et bouton de
/// démarrage. Marqueur : notes.gps.preview.
private struct RoutePreviewSheet: View {
    let routeStart: RouteSearchSelection?
    let routeEnd: RouteSearchSelection?
    let plan: RouteSimulationPlan?
    let polyline: MKPolyline?
    let travelMode: RouteTravelMode
    let pathKind: RoutePathKind
    let speedPlan: RouteSpeedPlan?
    let speedEntryMode: RouteSpeedEntryMode
    let walkingAutoStyle: WalkingAutoStyle
    let usesSavedDrivingRoute: Bool
    let minimumDistanceOptions: [CLLocationDistance]
    let selectedMinimumDistance: CLLocationDistance
    let isLoadingRoute: Bool
    let isPrefetchingSpeeds: Bool
    let prefetchPercent: Int?
    let extensionNotice: String?
    let offlineTilesEnabled: Bool
    let canStart: Bool
    let onSelectMinimumDistance: (CLLocationDistance) -> Void
    let onEditSettings: () -> Void
    let onStart: () -> Void
    let onClose: () -> Void

    @State private var focusRegion: MKCoordinateRegion?
    @State private var focusToken = 0

    var body: some View {
        NavigationView {
            Form {
                mapSection
                realSection
                minimumSection
                simulatedSection
                actionSection
            }
            .navigationTitle("Aperçu de l'itinéraire")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fermer") { onClose() }
                }
            }
            .onAppear { focusRoute() }
            .onChange(of: polyline?.pointCount) { _ in focusRoute() }
        }
        .navigationViewStyle(.stack)
    }

    private var mapSection: some View {
        Section {
            NoteMapView(
                pinCoordinate: routeStart?.coordinate,
                activeCoordinate: nil,
                routePolyline: polyline,
                routeStart: routeStart?.coordinate,
                routeEnd: routeEnd?.coordinate,
                routeCurrent: nil,
                showsOfflineTiles: offlineTilesEnabled,
                focusRegion: focusRegion,
                focusToken: focusToken,
                onTap: nil
            )
            .frame(height: 250)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .listRowInsets(EdgeInsets())
        }
    }

    private var realSection: some View {
        Section(header: Text("Trajet réel"),
                footer: Text("Distance et durée réelles du trajet, telles que le service d'itinéraire les calcule : sans détour et sans vitesse simulée.")) {
            if let plan {
                RoutePreviewRow(title: "Distance réelle", value: RouteSpeedParser.formatDistanceKilometers(plan.realDistance))
                RoutePreviewRow(title: "Durée réelle", value: RouteSpeedParser.formatDuration(plan.realDuration))
                RoutePreviewRow(title: "Déplacement", value: travelMode == .driving ? "En voiture" : "À pied")
                RoutePreviewRow(title: "Itinéraire", value: pathKind.title)
            } else if isLoadingRoute {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Calcul de l'itinéraire réel…").foregroundColor(.secondary)
                }
            } else {
                Text("Choisis un départ et une arrivée pour voir le trajet réel.")
                    .foregroundColor(.secondary)
            }
        }
    }

    @ViewBuilder
    private var minimumSection: some View {
        if let plan {
            Section(header: Text("Distance minimale"),
                    footer: Text("Toute valeur proposée est strictement supérieure à la distance réelle (\(RouteSpeedParser.formatDistanceKilometers(plan.realDistance))). Précision : 500 m à pied (1 km en voiture), puis 1, 2, 3, 4 et jusqu'à 5 km selon la longueur. L'itinéraire est prolongé par un détour avant d'arriver à destination.")) {
                Picker("Distance minimale", selection: Binding(
                    get: { selectedMinimumDistance },
                    set: { onSelectMinimumDistance($0) }
                )) {
                    Text("Distance réelle seule — \(RouteSpeedParser.formatDistanceKilometers(plan.realDistance))").tag(0.0)
                    ForEach(minimumDistanceOptions, id: \.self) { option in
                        Text("\(RouteSpeedParser.formatDistanceKilometers(option)) (+\(RouteSpeedParser.formatDistanceDelta(option - plan.realDistance)))").tag(option)
                    }
                }
                .pickerStyle(.menu)
                if isLoadingRoute {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Prolongation de l'itinéraire…")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                } else if let extensionNotice {
                    Label(extensionNotice, systemImage: "arrow.triangle.turn.up.right.diamond")
                        .font(.caption)
                        .foregroundColor(.orange)
                } else if selectedMinimumDistance > 0 {
                    Text("Distance minimale choisie : \(RouteSpeedParser.formatDistanceKilometers(selectedMinimumDistance)).")
                        .font(.caption)
                        .foregroundColor(.secondary)
                } else {
                    Text("Aucun détour : la simulation suit exactement le trajet réel.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var simulatedSection: some View {
        if let plan {
            Section(header: Text("Itinéraire simulé"),
                    footer: Text("La vitesse de simulation peut être augmentée ou réduite (×0,5 à ×5) avec les boutons − / + pendant tout le trajet.")) {
                RoutePreviewRow(title: "Distance simulée", value: RouteSpeedParser.formatDistanceKilometers(plan.distance))
                RoutePreviewRow(title: "Durée simulée", value: RouteSpeedParser.formatDuration(speedPlan?.totalDuration ?? plan.expectedTravelTime))
                if let speedPlan {
                    RoutePreviewRow(title: "Vitesse moyenne", value: "\(RouteSpeedParser.formatKilometersPerHour(speedPlan.averageSpeed)) km/h")
                    switch speedEntryMode {
                    case .auto:
                        if travelMode == .driving {
                            RoutePreviewRow(title: "Réglage vitesse", value: "Auto — limitations de vitesse")
                        } else {
                            RoutePreviewRow(title: "Réglage vitesse", value: "Auto — \(walkingAutoStyle.title) (\(RouteSpeedParser.formatKilometersPerHour(speedPlan.targetAverageSpeed)) km/h)")
                        }
                    case .kilometersPerHour, .pace:
                        RoutePreviewRow(title: "Vitesse cible", value: "\(RouteSpeedParser.formatKilometersPerHour(speedPlan.targetAverageSpeed)) km/h")
                    }
                }
                if isPrefetchingSpeeds {
                    HStack(spacing: 8) {
                        if let percent = prefetchPercent {
                            ProgressView(value: Double(percent), total: 100).controlSize(.small)
                        } else {
                            ProgressView().controlSize(.small)
                        }
                        Text(travelMode == .driving ? "Recherche des limitations de vitesse…" : "Préparation de l'itinéraire…")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                } else if travelMode == .driving {
                    Text(usesSavedDrivingRoute
                         ? "Limitations de vitesse : vitesses enregistrées du favori reprises."
                         : "Limitations de vitesse : recherchées uniquement en mode voiture (données OpenStreetMap), prises en compte.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                } else {
                    Text("Limitations de vitesse : non recherchées (mode à pied).")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    private var actionSection: some View {
        Section {
            Button {
                onEditSettings()
            } label: {
                Label("Modifier les réglages du trajet", systemImage: "slider.horizontal.3")
            }
            .disabled(isLoadingRoute)

            Button {
                onStart()
            } label: {
                Label("Démarrer l'itinéraire", systemImage: "play.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!canStart)
        } footer: {
            if !canStart {
                Text(isLoadingRoute || isPrefetchingSpeeds ? "Préparation de l'itinéraire en cours…" : "Vérifie le fichier d'appairage et attends que l'itinéraire soit prêt.")
            }
        }
    }

    private func focusRoute() {
        guard let polyline else { return }
        let rect = polyline.boundingMapRect
        guard !rect.isNull, !rect.isEmpty, rect.size.width.isFinite, rect.size.height.isFinite else { return }
        focusRegion = MKCoordinateRegion(rect)
        focusToken += 1
    }
}

// MARK: - Gestion des cartes hors ligne

/// Télécharge les tuiles de la zone actuellement affichée pour l'utiliser hors ligne.
/// L'estimation et la zone suivent le déplacement/zoom de la mini-carte en direct.
struct OfflineMapsManagerView: View {
    @StateObject private var store = OfflineMapStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var regionName = ""
    @State private var minZoom = 10
    @State private var maxZoom = 15
    @State private var visibleRegion = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 48.8566, longitude: 2.3522),
        latitudinalMeters: 20000,
        longitudinalMeters: 20000
    )
    @State private var didReceiveRegion = false

    private let zoomRange = Array(5...17)

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("Zone à télécharger"), footer: Text("Déplace et zoome la carte sur la zone voulue : l'estimation suit en direct. Le téléchargement inclut TOUTES les tuiles de la zone (zoom min à max) et le réseau routier OpenStreetMap complet (rues, chemins, sens uniques, limitations de vitesse) : l'itinéraire et la simulation de position fonctionnent ensuite en mode avion. Zone max : \(Int(OfflineMapStore.maxRoutingAreaSquareKilometers)) km².")) {
                    NoteMapView(
                        pinCoordinate: nil,
                        routePolyline: nil,
                        routeStart: nil,
                        routeEnd: nil,
                        routeCurrent: nil,
                        showsOfflineTiles: false,
                        focusRegion: nil,
                        focusToken: 0,
                        onRegionChange: { region in
                            visibleRegion = region
                            didReceiveRegion = true
                        }
                    )
                    .frame(height: 240)
                    .cornerRadius(10)

                    TextField("Nom de la zone (ex. Toulouse)", text: $regionName)

                    Picker("Zoom min", selection: $minZoom) {
                        ForEach(zoomRange, id: \.self) { Text("\($0)") }
                    }
                    Picker("Zoom max", selection: $maxZoom) {
                        ForEach(zoomRange, id: \.self) { Text("\($0)") }
                    }

                    let zoom = OfflineMapStore.normalizedZoomRange(minZoom: minZoom, maxZoom: maxZoom)
                    let count = OfflineMapStore.tileCount(for: visibleRegion, minZoom: zoom.min, maxZoom: zoom.max)
                    let tooManyTiles = count > OfflineMapStore.maxTilesPerRegion
                    let area = OfflineMapStore.areaSquareKilometers(for: visibleRegion)
                    let tooBigArea = area > OfflineMapStore.maxRoutingAreaSquareKilometers
                    let blocked = tooManyTiles || tooBigArea || count == 0
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("\(count) tuiles · \(String(format: "%.1f", area)) km²")
                                .font(.footnote)
                                .foregroundColor(blocked ? .red : .secondary)
                            Spacer()
                            if store.isDownloading {
                                ProgressView(value: store.downloadProgress)
                                    .frame(width: 90)
                            }
                        }
                        if tooManyTiles {
                            Text("réduis la zone ou le zoom max (max \(OfflineMapStore.maxTilesPerRegion) tuiles)")
                                .font(.caption2)
                                .foregroundColor(.red)
                        }
                        if tooBigArea {
                            Text("zone trop grande pour le réseau routier hors ligne (max \(Int(OfflineMapStore.maxRoutingAreaSquareKilometers)) km²)")
                                .font(.caption2)
                                .foregroundColor(.red)
                        }
                    }

                    Button {
                        store.downloadRegion(
                            name: regionName.isEmpty ? suggestedName : regionName,
                            region: visibleRegion,
                            minZoom: zoom.min,
                            maxZoom: zoom.max
                        )
                    } label: {
                        Label("Télécharger la zone (tuiles + itinéraires)", systemImage: "arrow.down.circle.fill")
                    }
                    .disabled(store.isDownloading || blocked)

                    if store.isDownloading {
                        Text(store.downloadStatusText)
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Button(role: .cancel) {
                            store.cancelDownload()
                        } label: {
                            Label("Annuler le téléchargement", systemImage: "xmark.circle")
                        }
                    } else if !store.downloadStatusText.isEmpty {
                        Text(store.downloadStatusText)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                Section(header: Text("Zones enregistrées"), footer: Text("Chaque zone contient toutes ses tuiles et son réseau routier OpenStreetMap : itinéraires et simulation GPS fonctionnent sans réseau. Données © OpenStreetMap contributors (ODbL).")) {
                    if store.regions.isEmpty {
                        Text("Aucune zone téléchargée pour l'instant.")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(store.regions) { region in
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(region.name).font(.body)
                                    Text("\(region.tileCount) tuiles · \(region.routingWayCount ?? 0) routes · \(ByteCountFormatter.string(fromByteCount: region.bytesOnDisk + (region.routingBytes ?? 0), countStyle: .file))")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                    if store.hasRoutingData(region) {
                                        Label("Itinéraires hors ligne prêts", systemImage: "checkmark.circle.fill")
                                            .font(.caption2)
                                            .foregroundColor(.green)
                                    } else {
                                        Label("Réseau routier manquant — « Compléter »", systemImage: "exclamationmark.triangle.fill")
                                            .font(.caption2)
                                            .foregroundColor(.orange)
                                    }
                                    if store.isDownloading && store.completingRegionID == region.id {
                                        ProgressView(value: store.downloadProgress)
                                            .frame(width: 120)
                                    }
                                }
                                Spacer()
                                if !store.hasRoutingData(region) && !store.isDownloading {
                                    Button {
                                        store.completeRegion(region)
                                    } label: {
                                        Image(systemName: "arrow.down.circle")
                                    }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel("Compléter les données hors ligne")
                                }
                                Button(role: .destructive) {
                                    store.deleteRegion(region)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.plain)
                                .disabled(store.isDownloading && store.completingRegionID == region.id)
                            }
                        }
                        Text("Total : \(ByteCountFormatter.string(fromByteCount: store.totalBytesOnDisk(), countStyle: .file))")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .navigationTitle("Cartes hors ligne")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("OK") { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private var estimatedTileCount: Int {
        OfflineMapStore.tileCount(
            for: visibleRegion,
            minZoom: min(minZoom, maxZoom),
            maxZoom: max(minZoom, maxZoom)
        )
    }

    private var suggestedName: String {
        String(format: "Zone %.2f, %.2f", visibleRegion.center.latitude, visibleRegion.center.longitude)
    }
}
