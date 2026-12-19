//
//  LocationSimulationView.swift
//  Note's (StikKit)
//
//  Simulation GPS complète : épingle sur carte, recherche, itinéraires
//  (conduite/marche/course/vélo), favoris, import GPX/CSV et cartes hors ligne.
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

enum RouteTravelMode: String, Codable, CaseIterable {
    case driving, walking, running, cycling

    var title: LocalizedStringKey {
        switch self {
        case .driving: return "Conduite"
        case .walking: return "Marche"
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
    let distance: CLLocationDistance
    let expectedTravelTime: TimeInterval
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

private struct OpenStreetMapWay {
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

private func fetchOpenStreetMapWays(for coordinates: [CLLocationCoordinate2D]) async throws -> [OpenStreetMapWay] {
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
    fallbackSpeedMetersPerSecond: CLLocationSpeed,
    savedSegmentSpeeds: [CLLocationSpeed]?,
    speedConfig: RouteSpeedConfig?,
    travelMode: RouteTravelMode = .driving,
    onProgress: @Sendable (Int) async -> Void
) async -> (samples: [RoutePlaybackSample], segmentSpeeds: [CLLocationSpeed]?) {
    guard let firstCoordinate = displayCoordinates.first else { return ([], nil) }

    // Simulateur GPS v2 : profil de vitesse variable (docs/SPEC-GPS-SIMULATOR-V2.md).
    // nil = comportement historique (délais constants par portion).
    var profile: RouteSpeedProfile?
    if let speedConfig {
        profile = RouteSpeedProfile(
            mode: travelMode == .driving ? .car : .walk,
            config: speedConfig
        )
    }

    var samples = [RoutePlaybackSample(coordinate: firstCoordinate, delayFromPrevious: 0, distanceAlongRoute: 0)]
    let segmentCount = displayCoordinates.count - 1
    var lastReportedPercent = -1
    var distanceBeforeSegment = 0.0
    var segmentSpeeds: [CLLocationSpeed] = []
    var matchedRoadSpeed = savedSegmentSpeeds != nil

    for (index, (start, end)) in zip(displayCoordinates, displayCoordinates.dropFirst()).enumerated() {
        guard !Task.isCancelled else { return ([], nil) }
        let percent = index * 100 / segmentCount
        if percent != lastReportedPercent {
            lastReportedPercent = percent
            await onProgress(percent)
        }
        let segmentDistance = CLLocation(latitude: start.latitude, longitude: start.longitude)
            .distance(from: CLLocation(latitude: end.latitude, longitude: end.longitude))
        let roadSpeed = savedSegmentSpeeds?[index] ?? nearestSpeedLimit(forSegmentFrom: start, to: end, using: speedWays)
        matchedRoadSpeed = matchedRoadSpeed || roadSpeed != nil
        let clampedSpeed = max(roadSpeed ?? fallbackSpeedMetersPerSecond, RouteSimulationDefaults.minimumSpeedMetersPerSecond)
        segmentSpeeds.append(clampedSpeed)
        guard segmentDistance > 0 else { continue }

        // Estimation du nombre d'étapes : vitesse de base (cible, limitation ou repli).
        let estimate = profile?.targetAverageMPS ?? clampedSpeed
        let segmentStepCount = max(1, Int(ceil(segmentDistance / max(estimate, RouteSimulationDefaults.minimumSpeedMetersPerSecond) / RouteSimulationDefaults.playbackTickInterval)))
        let subDistance = segmentDistance / Double(segmentStepCount)

        for index in 1...segmentStepCount {
            let fraction = Double(index) / Double(segmentStepCount)
            let coordinate = interpolateCoordinate(
                from: start,
                to: end,
                fraction: fraction
            )
            // v2 : la vitesse varie à CHAQUE étape (bruit borné + contrôleur de moyenne).
            let delayFromPrevious: TimeInterval
            if var speedProfile = profile {
                let v = speedProfile.instantaneousSpeed(
                    segmentLimit: roadSpeed,
                    fallback: fallbackSpeedMetersPerSecond,
                    dt: RouteSimulationDefaults.playbackTickInterval
                )
                delayFromPrevious = subDistance / max(v, RouteSimulationDefaults.minimumSpeedMetersPerSecond)
                speedProfile.advance(distance: subDistance, dt: delayFromPrevious)
                profile = speedProfile
            } else {
                delayFromPrevious = subDistance / clampedSpeed
            }
            if samples.last.map({ CoordinateSnapshot($0.coordinate) }) != CoordinateSnapshot(coordinate) {
                samples.append(RoutePlaybackSample(
                    coordinate: coordinate,
                    delayFromPrevious: delayFromPrevious,
                    distanceAlongRoute: distanceBeforeSegment + segmentDistance * fraction
                ))
            }
        }
        distanceBeforeSegment += segmentDistance
    }

    await onProgress(100)
    return (samples, matchedRoadSpeed ? segmentSpeeds : nil)
}

private func prefetchRoutePlaybackSamples(
    displayCoordinates: [CLLocationCoordinate2D],
    fallbackSpeedMetersPerSecond: CLLocationSpeed,
    fetchRoadSpeeds: Bool,
    savedSegmentSpeeds: [CLLocationSpeed]?,
    speedConfig: RouteSpeedConfig?,
    travelMode: RouteTravelMode,
    onProgress: @Sendable (Int) async -> Void
) async -> (samples: [RoutePlaybackSample], segmentSpeeds: [CLLocationSpeed]?) {
    let speedWays = fetchRoadSpeeds && savedSegmentSpeeds == nil
        ? (try? await fetchOpenStreetMapWays(for: displayCoordinates)) ?? [] : []
    guard !Task.isCancelled else { return ([], nil) }
    return await buildPlaybackSamples(
        from: displayCoordinates,
        speedWays: speedWays,
        fallbackSpeedMetersPerSecond: fallbackSpeedMetersPerSecond,
        savedSegmentSpeeds: savedSegmentSpeeds,
        speedConfig: speedConfig,
        travelMode: travelMode,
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

    struct Route: Codable {
        let startTitle: String
        let destinationTitle: String
        let destination: Point
        let travelMode: RouteTravelMode
        let importedTrack: [Point]?
        var drivingRoute: DrivingRoute? = nil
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

struct LocationSimulationView: View {
    @ObservedObject private var tunnel = TunnelManager.shared
    @State private var showConnectedStatus = false
    @State private var locationConnectionNotice: String?
    @State private var connectionErrorMessage: String?
    private var isDeviceConnected: Bool {
        tunnel.isConnected && !tunnel.isStarting && tunnel.lastError == nil && connectionErrorMessage == nil
    }
    private var needsConnectionStatus: Bool {
        if tunnel.isStarting {
            return !tunnel.hasConnectedThisSession || connectionErrorMessage != nil
        }
        return !isDeviceConnected
    }
    @ObservedObject private var simulationSession = LocationSimulationSession.shared
    @State private var coordinate: CLLocationCoordinate2D?
    @State private var previousNeedsConnectionStatus = false
    @State private var focusRegionRequest: MKCoordinateRegion?
    @State private var focusRegionToken = 0
    @State private var offlineTilesEnabled = true
    @State private var showOfflineManager = false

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
    @State private var travelMode: RouteTravelMode = .driving
    // Simulateur GPS v2 — vitesse variable (docs/SPEC-GPS-SIMULATOR-V2.md)
    @State private var speedV2Enabled = true
    @State private var speedFormat = 2 // 0 = km/h, 1 = allure, 2 = Auto
    @State private var speedAverageText = ""
    @State private var paceMinutesText = ""
    @State private var paceSecondsText = ""
    @State private var speedMinText = ""
    @State private var speedMaxText = ""
    @State private var walkAutoPreset: WalkAutoPreset = .normal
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

    private var isRouteRunning: Bool {
        routePlaybackTask != nil || (simulationSession.routeCoordinates != nil && !simulationSession.hasReachedRouteDestination)
    }

    private var displayedRouteCoordinate: CLLocationCoordinate2D? {
        simulationSession.routeCoordinates == nil ? routePlaybackCoordinate : simulationSession.coordinate
    }

    private var routeSummaryText: String? {
        guard let routePlan else { return nil }
        let distanceText = Measurement(
            value: routePlan.distance / 1000,
            unit: UnitLength.kilometers
        ).formatted(.measurement(width: .abbreviated, usage: .road))
        let durationText = Self.routeDurationFormatter.string(from: routePlan.expectedTravelTime)
        if let durationText, !durationText.isEmpty {
            return "\(distanceText) • ETA \(durationText)"
        }
        return distanceText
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
                return isFetchingRoadSpeeds ? "Matching road speeds… \(progress)" : "Preparing route… \(progress)"
            }
            return isFetchingRoadSpeeds ? "Vitesses routières…" : "Préparation de l'itinéraire…"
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
                            refreshRoute()
                        })) {
                            ForEach(RouteTravelMode.allCases, id: \.self) { mode in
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

            DisclosureGroup("Vitesse variable") {
                Toggle("Activer (v2)", isOn: $speedV2Enabled)
                if speedV2Enabled {
                    Picker("Format", selection: $speedFormat) {
                        Text("km/h").tag(0)
                        Text("Allure").tag(1)
                        Text("Auto").tag(2)
                    }
                    .pickerStyle(.segmented)
                    if speedFormat == 0 {
                        TextField("Vitesse moyenne (km/h)", text: $speedAverageText)
                            .keyboardType(.decimalPad)
                    } else if speedFormat == 1 {
                        HStack(spacing: 4) {
                            TextField("min", text: $paceMinutesText).keyboardType(.numberPad).frame(width: 44)
                            Text("'")
                            TextField("sec", text: $paceSecondsText).keyboardType(.numberPad).frame(width: 44)
                            Text("\"/km")
                        }
                    } else if travelMode == .walking {
                        Picker("Allure", selection: $walkAutoPreset) {
                            ForEach(WalkAutoPreset.allCases, id: \.self) { preset in
                                Text(preset.rawValue).tag(preset)
                            }
                        }
                    }
                    HStack(spacing: 4) {
                        TextField("min km/h", text: $speedMinText).keyboardType(.decimalPad)
                        Text("—")
                        TextField("max km/h", text: $speedMaxText).keyboardType(.decimalPad)
                    }
                    Text(travelMode == .driving
                         ? "Voiture : suit les limitations de la route, jamais plus de +15 % au-dessus."
                         : "À pied : variations lentes et naturelles dans la plage choisie.")
                        .font(.footnote).foregroundColor(.secondary)
                    Text("La moyenne demandée est un objectif sur tout le trajet : les variations s'ajustent pour l'atteindre.")
                        .font(.footnote).foregroundColor(.secondary)
                }
            } .font(.subheadline)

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
                pinCoordinate: simulatedCoordinate ?? coordinate,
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

                VStack(spacing: 12) {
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
                .padding(12)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
        }
        .safeAreaInset(edge: .top) {
            VStack(spacing: 8) {
                if tunnel.isRetrying || locationConnectionNotice != nil || needsConnectionStatus ||
                    (showConnectedStatus && isDeviceConnected) || tunnel.connectionNotice != nil {
                    Group {
                        if let notice = locationConnectionNotice, !tunnel.isRetrying {
                            Label(notice, systemImage: "airplane")
                                .font(.subheadline)
                                .foregroundStyle(.green)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            DeviceConnectionStatusView(errorMessage: connectionErrorMessage)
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
        .onChange(of: needsConnectionStatus) { isVisible in
            showConnectedStatus = previousNeedsConnectionStatus && !isVisible && isDeviceConnected
            previousNeedsConnectionStatus = isVisible
        }
        .task(id: showConnectedStatus) {
            guard showConnectedStatus else { return }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            showConnectedStatus = false
        }
        .onReceive(NotificationCenter.default.publisher(for: .locationTunnelConnected).receive(on: DispatchQueue.main)) { notification in
            locationConnectionNotice = notification.object as? String
        }
        .onChange(of: simulationSession.isActive) { isActive in
            guard !isActive else { return }
            simulatedCoordinate = nil
            isShowingCompletedRoute = false
            cancelRoutePlayback(resetMarker: true)
            endBackgroundTask()
            locationConnectionNotice = nil
        }
        .task(id: locationConnectionNotice) {
            guard locationConnectionNotice != nil else { return }
            try? await Task.sleep(nanoseconds: 8_000_000_000)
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
            loadBookmarks()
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
                    refreshRoute(savedDrivingRoute: savedDrivingRoute)
                }
            }
            hasRestoredSimulation = true
        }
        .onDisappear {
            showConnectedStatus = false
            locationConnectionNotice = nil
            searchRequests.removeAll()
            dismissLocationSearch()
            if isLoadingRoute || isPrefetchingRouteSpeeds {
                resetRoutePlan()
            }
            endBackgroundTask()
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
                             importedTrack: track?.map(LocationBookmark.Point.init), drivingRoute: drivingRoute)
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

    private func prepareImportedRoute(_ coordinates: [CLLocationCoordinate2D], requestID: UUID) {
        let displayCoordinates = sampledRouteCoordinates(
            from: coordinates,
            targetDistance: RouteSimulationDefaults.pathSamplingDistance
        )
        prepareRoute(displayCoordinates, requestID: requestID)
    }

    /// Construit la configuration de vitesse v2 depuis l'état de la vue.
    /// - Format km/h ou allure -> moyenne cible explicite.
    /// - Auto -> nil (voiture : suivre les limitations ; à pied : sous-mode prédéfini).
    private func resolvedRouteSpeedConfig() -> RouteSpeedConfig? {
        guard speedV2Enabled else { return nil }
        let isWalk = travelMode != .driving
        let defaultMin = isWalk ? 4.0 : 30.0
        let defaultMax = isWalk ? 6.5 : 140.0
        func kmh(_ raw: String, _ fallback: Double) -> Double {
            guard let v = Double(raw.replacingOccurrences(of: ",", with: ".")), v > 0 else { return fallback }
            return v
        }
        var minKmh = kmh(speedMinText, defaultMin)
        var maxKmh = kmh(speedMaxText, defaultMax)
        if minKmh > maxKmh { swap(&minKmh, &maxKmh) }
        var targetKmh: Double?
        switch speedFormat {
        case 0:
            targetKmh = kmh(speedAverageText, isWalk ? 5.0 : 80.0)
        case 1:
            let minutes = Double(paceMinutesText) ?? 0
            let seconds = Double(paceSecondsText) ?? 0
            targetKmh = RoutePaceFormat.kmh(fromPaceMinutes: Int(minutes), seconds: Int(seconds))
        default:
            targetKmh = nil // Auto
        }
        if let t = targetKmh {
            targetKmh = max(minKmh, min(maxKmh, t))
        }
        return RouteSpeedConfig(
            targetAverageMPS: targetKmh.map { $0 / 3.6 },
            minMPS: minKmh / 3.6,
            maxMPS: maxKmh / 3.6,
            minimumDistanceMeters: 0,
            walkAutoPreset: walkAutoPreset
        )
    }

    private func prepareRoute(_ displayCoordinates: [CLLocationCoordinate2D], requestID: UUID,
                              savedSegmentSpeeds: [CLLocationSpeed]? = nil) {
        guard displayCoordinates.count > 1 else { return }
        let distance = distanceAlong(displayCoordinates)
        let fallbackSpeed = travelMode.fixedSpeed ?? RouteSimulationDefaults.importedRouteFallbackSpeedMetersPerSecond
        setRoutePlan(RouteSimulationPlan(
            displayCoordinates: displayCoordinates,
            distance: distance,
            expectedTravelTime: distance / fallbackSpeed
        ))

        if let routePolyline {
            focusOnMapRect(routePolyline.boundingMapRect)
        }

        prefetchRouteSpeeds(for: displayCoordinates, fallbackSpeed: fallbackSpeed, requestID: requestID,
                           savedSegmentSpeeds: savedSegmentSpeeds,
                           speedConfig: resolvedRouteSpeedConfig())
    }

    private func prefetchRouteSpeeds(
        for displayCoordinates: [CLLocationCoordinate2D],
        fallbackSpeed: CLLocationSpeed,
        requestID: UUID,
        savedSegmentSpeeds: [CLLocationSpeed]? = nil,
        speedConfig: RouteSpeedConfig? = nil
    ) {
        routeSpeedPrefetchTask?.cancel()
        routeSpeedPrefetchPercent = nil
        isPrefetchingRouteSpeeds = true
        let fetchRoadSpeeds = travelMode == .driving && savedSegmentSpeeds == nil
        routeSpeedPrefetchTask = Task.detached(priority: .utility) {
            let playback = await prefetchRoutePlaybackSamples(
                displayCoordinates: displayCoordinates,
                fallbackSpeedMetersPerSecond: fallbackSpeed,
                fetchRoadSpeeds: fetchRoadSpeeds,
                savedSegmentSpeeds: savedSegmentSpeeds,
                speedConfig: speedConfig,
                travelMode: travelMode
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
                if savedSegmentSpeeds != nil, let plan = routePlan {
                    routePlan = .init(displayCoordinates: plan.displayCoordinates, distance: plan.distance,
                                      expectedTravelTime: playback.samples.reduce(0) { $0 + $1.delayFromPrevious })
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

    @ViewBuilder
    private var pinControls: some View {
        if let coord = coordinate {
            Text(String(format: "%.6f, %.6f", coord.latitude, coord.longitude))
                .font(.footnote.monospaced())
                .foregroundStyle(.secondary)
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

    private var routeControls: some View {
        VStack(spacing: 10) {
            Text(routeStatusText)
                .font(.footnote)
                .foregroundStyle(.secondary)

            if isPrefetchingRouteSpeeds, let percent = routeSpeedPrefetchPercent {
                ProgressView(value: Double(percent), total: 100)
                    .controlSize(.small)
            } else if isLoadingRoute || isPrefetchingRouteSpeeds {
                ProgressView()
                    .controlSize(.small)
            } else if let routeSummaryText {
                Text(routeSummaryText)
                    .font(.footnote.monospaced())
                    .foregroundStyle(.secondary)
            }

            if travelMode == .driving, routePlan != nil {
                routeAttributionLink
            }

            HStack(spacing: 12) {
                Button("Arrêter", action: clear)
                    .buttonStyle(.bordered)
                    .tint(.red)
                    .disabled(!pairingExists || isBusy || !hasActiveSimulation)

                Button("Démarrer l'itinéraire", action: simulateRoute)
                    .buttonStyle(.borderedProminent)
                    .disabled(
                        !pairingExists ||
                        isBusy ||
                        isRouteRunning ||
                        isLoadingRoute ||
                        isPrefetchingRouteSpeeds ||
                        routePlan == nil ||
                        routePlaybackSamples.isEmpty
                    )

                resetSelectionButton

                Button {
                    showSaveBookmark = true
                } label: {
                    Image(systemName: "bookmark")
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Ajouter l'itinéraire aux favoris")
                .disabled(routeStartSelection == nil || routeEndSelection == nil)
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
        replaceSimulation(at: coord,
            errorTitle: "Simulation impossible",
            errorMessage: { code in
                "Could not simulate location (error \(code)). Make sure the device is connected and the DDI is mounted."
            }
        ) {
            routePlaybackCoordinate = nil
            beginBackgroundTask()
            LocationSimulationSession.shared.clearRoute()
            startResendLoop(with: coord)
        }
    }

    private func simulateRoute() {
        guard pairingExists,
              let routePlan,
              let firstCoordinate = routePlaybackSamples.first?.coordinate,
              !isBusy, !isRouteRunning else {
            return
        }
        replaceSimulation(at: firstCoordinate,
            errorTitle: "Simulation d'itinéraire impossible",
            errorMessage: { code in
                "Could not start route simulation (error \(code)). Make sure the device is connected and the DDI is mounted."
            }
        ) {
            beginBackgroundTask()
            isShowingCompletedRoute = false
            let routeID = LocationSimulationSession.shared.startRoute(
                at: firstCoordinate,
                coordinates: routePlan.displayCoordinates,
                travelMode: travelMode,
                segmentSpeeds: routeSegmentSpeeds,
                distance: routePlaybackSamples.last?.distanceAlongRoute ?? routePlan.distance,
                duration: routePlaybackSamples.reduce(0) { $0 + $1.delayFromPrevious }
            )
            simulatedCoordinate = nil
            routePlaybackCoordinate = firstCoordinate
            startRoutePlayback(routeID: routeID)
        }
    }

    private func replaceSimulation(
        at coordinate: CLLocationCoordinate2D,
        errorTitle: String,
        errorMessage: @escaping (Int32) -> String,
        onSuccess: @escaping () -> Void
    ) {
        // Keep a resend of the old position from landing after the replacement.
        simulationSession.pauseResending()
        runLocationCommand(
            errorTitle: errorTitle,
            errorMessage: errorMessage,
            operation: { locationUpdateCode(for: coordinate) },
            onFailure: { simulationSession.resumeResending() },
            onSuccess: onSuccess
        )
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
                    alertMessage = errorMessage(code)
                    connectionErrorMessage = "Code \(code): \(alertMessage)"
                    locationConnectionNotice = nil
                    showAlert = true
                }
            }
        }
    }

    private func clear() {
        guard pairingExists, !isBusy else { return }
        cancelRoutePlayback(resetMarker: true)
        stopResendLoop()
        LocationSimulationSession.shared.clearRoute()
        runLocationCommand(
            errorTitle: "Échec de l'arrêt",
            errorMessage: { code in "Impossible d'arrêter la simulation (erreur \(code))." },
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
            LocationSimulationCommandQueue.shared.async {
                _ = locationUpdateCode(for: coordinate)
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
        routePlaybackCoordinate = nil
        routeSpeedPrefetchPercent = nil
        isLoadingRoute = false
        isPrefetchingRouteSpeeds = false
    }

    private func refreshRoute(savedDrivingRoute: LocationBookmark.DrivingRoute? = nil) {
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
        if travelMode == .driving, let savedDrivingRoute,
           savedDrivingRoute.track.count > 1,
           savedDrivingRoute.segmentSpeeds.count == savedDrivingRoute.track.count - 1,
           savedDrivingRoute.segmentSpeeds.allSatisfy({ $0.isFinite && $0 > 0 }) {
            self.savedDrivingRoute = savedDrivingRoute
            prepareRoute(savedDrivingRoute.track.map(\.coordinate), requestID: requestID,
                         savedSegmentSpeeds: savedDrivingRoute.segmentSpeeds)
            return
        }
        if let importedTrack {
            prepareImportedRoute(importedTrack, requestID: requestID)
            return
        }
        let startPoint = MKMapPoint(routeStart)
        let endPoint = MKMapPoint(routeEnd)
        let bounds = MKMapRect(x: min(startPoint.x, endPoint.x), y: min(startPoint.y, endPoint.y),
                               width: abs(startPoint.x - endPoint.x), height: abs(startPoint.y - endPoint.y))
        let padding = 500 * MKMapPointsPerMeterAtLatitude(routeEnd.latitude)
        focusOnMapRect(bounds.insetBy(dx: -max(padding, bounds.width * 0.1), dy: -max(padding, bounds.height * 0.1)))
        isLoadingRoute = true
        let mode = travelMode

        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: routeStart))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: routeEnd))
        request.requestsAlternateRoutes = false
        request.transportType = mode.transportType

        routeLoadTask = Task {
            do {
                let response = try await MKDirections(request: request).calculate()
                guard !Task.isCancelled else { return }
                guard let route = response.routes.first else {
                    throw NSError(
                        domain: "NotesItineraire",
                        code: -1,
                        userInfo: [NSLocalizedDescriptionKey: "Aucun itinéraire pour ce mode de déplacement."]
                    )
                }

                let displayCoordinates = sampledRouteCoordinates(
                    from: route.polyline.coordinateArray,
                    targetDistance: RouteSimulationDefaults.pathSamplingDistance
                )
                let estimatedSpeed = route.expectedTravelTime > 0 ? route.distance / route.expectedTravelTime
                    : RouteSimulationDefaults.importedRouteFallbackSpeedMetersPerSecond
                let fallbackSpeed = mode.fixedSpeed ?? estimatedSpeed
                let routePlan = RouteSimulationPlan(
                    displayCoordinates: displayCoordinates,
                    distance: route.distance,
                    expectedTravelTime: mode.fixedSpeed == nil ? route.expectedTravelTime : route.distance / fallbackSpeed
                )

                await MainActor.run {
                    guard !Task.isCancelled, routeRequestID == requestID else { return }
                    self.setRoutePlan(routePlan)
                    isLoadingRoute = false
                    if let routePolyline {
                        focusOnMapRect(routePolyline.boundingMapRect)
                    }
                    prefetchRouteSpeeds(for: displayCoordinates, fallbackSpeed: fallbackSpeed, requestID: requestID)
                }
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

    private func startRoutePlayback(routeID: UUID) {
        routePlaybackTask = Task {
            var lastSuccessfulCoordinate = routePlaybackSamples.first?.coordinate

            let totalDistance = routePlaybackSamples.last?.distanceAlongRoute ?? 0
            for sample in routePlaybackSamples.dropFirst() {
                try? await Task.sleep(nanoseconds: UInt64(sample.delayFromPrevious * 1_000_000_000))
                guard !Task.isCancelled,
                      await LocationSimulationSession.shared.waitUntilPlaying(routeID),
                      !Task.isCancelled,
                      LocationSimulationSession.shared.isCurrentRoute(routeID) else {
                    return
                }

                let code = await sendLocationUpdate(for: sample.coordinate)
                guard LocationSimulationSession.shared.isCurrentRoute(routeID) else { return }
                guard code == 0 else {
                    await MainActor.run {
                        routePlaybackTask = nil
                        routePlaybackCoordinate = lastSuccessfulCoordinate
                        LocationSimulationSession.shared.clearRoute()
                        if let lastSuccessfulCoordinate {
                            startResendLoop(with: lastSuccessfulCoordinate)
                        }
                        alertTitle = "Simulation d'itinéraire impossible"
                        alertMessage = "Impossible de continuer l'itinéraire (erreur \(code))."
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

    private let zoomRange = Array(5...16)

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("Zone à télécharger"), footer: Text("Déplace et zoome la carte sur la zone voulue : l'estimation suit en direct. Les tuiles resteront disponibles en mode avion.")) {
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

                    let count = estimatedTileCount
                    let tooBig = count > OfflineMapStore.maxTilesPerRegion
                    HStack {
                        Text("\(count) tuiles estimées")
                            .font(.footnote)
                            .foregroundColor(tooBig ? .red : .secondary)
                        Spacer()
                        if tooBig {
                            Text("réduis la zone ou le zoom max")
                                .font(.caption2)
                                .foregroundColor(.red)
                        }
                        if store.isDownloading {
                            ProgressView(value: store.downloadProgress)
                                .frame(width: 90)
                        }
                    }

                    Button {
                        store.downloadRegion(
                            name: regionName.isEmpty ? suggestedName : regionName,
                            region: visibleRegion,
                            minZoom: minZoom,
                            maxZoom: maxZoom
                        )
                    } label: {
                        Label("Télécharger la zone", systemImage: "arrow.down.circle.fill")
                    }
                    .disabled(store.isDownloading || tooBig || count == 0)

                    if store.isDownloading {
                        Text(store.downloadStatusText)
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Button(role: .cancel) {
                            store.cancelDownload()
                        } label: {
                            Label("Annuler le téléchargement", systemImage: "xmark.circle")
                        }
                    }
                }

                Section(header: Text("Zones enregistrées"), footer: Text("Données de carte © OpenStreetMap contributors (ODbL).")) {
                    if store.regions.isEmpty {
                        Text("Aucune zone téléchargée pour l'instant.")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(store.regions) { region in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(region.name).font(.body)
                                    Text("\(region.tileCount) tuiles · \(ByteCountFormatter.string(fromByteCount: region.bytesOnDisk, countStyle: .file))")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                Button(role: .destructive) {
                                    store.deleteRegion(region)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.plain)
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
