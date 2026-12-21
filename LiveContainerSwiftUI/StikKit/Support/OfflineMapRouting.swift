//
//  OfflineMapRouting.swift
//  Note's (StikKit)
//
//  Réseau routier hors ligne : téléchargé avec la carte (Overpass/OSM), stocké
//  en binaire compact à côté des tuiles (routing.bin), puis utilisé pour
//  calculer les itinéraires SANS réseau (A* sur le graphe routier : rues,
//  chemins, sens uniques, accès, limitations de vitesse) et pour retrouver les
//  limitations de vitesse quand Overpass est injoignable.
//

import Foundation
import CoreLocation
import MapKit

// MARK: - Classes de routes OSM

enum OfflineRoadClass: UInt8, CaseIterable {
    case motorway
    case motorwayLink
    case trunk
    case trunkLink
    case primary
    case primaryLink
    case secondary
    case secondaryLink
    case tertiary
    case tertiaryLink
    case unclassified
    case residential
    case livingStreet
    case service
    case track
    case road
    case pedestrian
    case footway
    case path
    case cycleway
    case steps
    case bridleway

    init?(osmTag: String) {
        switch osmTag {
        case "motorway": self = .motorway
        case "motorway_link": self = .motorwayLink
        case "trunk": self = .trunk
        case "trunk_link": self = .trunkLink
        case "primary": self = .primary
        case "primary_link": self = .primaryLink
        case "secondary": self = .secondary
        case "secondary_link": self = .secondaryLink
        case "tertiary": self = .tertiary
        case "tertiary_link": self = .tertiaryLink
        case "unclassified": self = .unclassified
        case "residential": self = .residential
        case "living_street": self = .livingStreet
        case "service": self = .service
        case "track": self = .track
        case "road": self = .road
        case "pedestrian": self = .pedestrian
        case "footway": self = .footway
        case "path": self = .path
        case "cycleway": self = .cycleway
        case "steps": self = .steps
        case "bridleway": self = .bridleway
        default: return nil
        }
    }

    /// Routes carrossables (voiture autorisée par défaut).
    var allowsCarByDefault: Bool {
        switch self {
        case .pedestrian, .footway, .path, .cycleway, .steps, .bridleway:
            return false
        default:
            return true
        }
    }

    /// Vitesse par défaut (m/s) quand OSM ne donne pas de limitation.
    var defaultCarSpeed: Float {
        switch self {
        case .motorway: return Float(110.0 / 3.6)
        case .motorwayLink: return Float(70.0 / 3.6)
        case .trunk: return Float(90.0 / 3.6)
        case .trunkLink: return Float(60.0 / 3.6)
        case .primary: return Float(70.0 / 3.6)
        case .primaryLink: return Float(50.0 / 3.6)
        case .secondary: return Float(60.0 / 3.6)
        case .secondaryLink: return Float(45.0 / 3.6)
        case .tertiary: return Float(50.0 / 3.6)
        case .tertiaryLink: return Float(40.0 / 3.6)
        case .unclassified: return Float(50.0 / 3.6)
        case .residential: return Float(30.0 / 3.6)
        case .livingStreet: return Float(15.0 / 3.6)
        case .service: return Float(15.0 / 3.6)
        case .track: return Float(20.0 / 3.6)
        case .road: return Float(40.0 / 3.6)
        case .pedestrian: return Float(10.0 / 3.6)
        case .footway, .path, .cycleway, .steps, .bridleway: return Float(5.0 / 3.6)
        }
    }
}

// MARK: - Route hors ligne (format binaire compact)

struct OfflineRoutingWay {
    static let carForward: UInt8 = 1
    static let carBackward: UInt8 = 2
    static let footForward: UInt8 = 4
    static let footBackward: UInt8 = 8

    var roadClass: UInt8
    var flags: UInt8
    /// Limitation de vitesse en m/s (0 = inconnue, vitesse par défaut de la classe).
    var speed: Float
    /// Points intercalés : latitude E7, longitude E7.
    var points: [Int32]
}

private struct OfflineRoutingByteCursor {
    let bytes: [UInt8]
    var offset: Int

    init(bytes: [UInt8], offset: Int = 0) {
        self.bytes = bytes
        self.offset = offset
    }

    var remaining: Int { bytes.count - offset }

    mutating func u8() -> UInt8? {
        guard offset < bytes.count else { return nil }
        let value = bytes[offset]
        offset += 1
        return value
    }

    mutating func u32() -> UInt32? {
        guard offset + 4 <= bytes.count else { return nil }
        let value = UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
        offset += 4
        return value
    }

    mutating func i32() -> Int32? {
        u32().map { Int32(bitPattern: $0) }
    }

    mutating func f32() -> Float? {
        u32().map { Float(bitPattern: $0) }
    }
}

enum OfflineRoutingFile {
    static let magic: [UInt8] = [0x4E, 0x53, 0x52, 0x54] // "NSRT"
    static let version: UInt8 = 1

    static func header(wayCount: UInt32) -> Data {
        var data = Data(magic)
        data.append(version)
        appendU32(wayCount, to: &data)
        return data
    }

    static func append(way: OfflineRoutingWay, to data: inout Data) {
        data.append(way.roadClass)
        data.append(way.flags)
        appendF32(way.speed, to: &data)
        appendU32(UInt32(way.points.count / 2), to: &data)
        for point in way.points {
            appendI32(point, to: &data)
        }
    }

    static func appendU32(_ value: UInt32, to data: inout Data) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 24) & 0xFF))
    }

    static func appendI32(_ value: Int32, to data: inout Data) {
        appendU32(UInt32(bitPattern: value), to: &data)
    }

    static func appendF32(_ value: Float, to data: inout Data) {
        appendU32(value.bitPattern, to: &data)
    }
}

// MARK: - Analyse des tags OSM

enum OfflineRoutingParser {
    static func parse(tags: [String: String], coordinates: [[Double]]) -> OfflineRoutingWay? {
        guard let highway = value(tags, "highway"), let roadClass = OfflineRoadClass(osmTag: highway) else {
            return nil
        }
        guard coordinates.count >= 2 else { return nil }

        var points: [Int32] = []
        points.reserveCapacity(coordinates.count * 2)
        var lastLat = Int32.min
        var lastLon = Int32.min
        for coordinate in coordinates {
            // Géométrie GeoJSON d'Overpass : [longitude, latitude].
            guard coordinate.count >= 2, coordinate[0].isFinite, coordinate[1].isFinite else { continue }
            let lon = coordinate[0]
            let lat = coordinate[1]
            guard lat >= -90, lat <= 90, lon >= -180, lon <= 180 else { continue }
            let latE7 = Int32((lat * 10_000_000).rounded())
            let lonE7 = Int32((lon * 10_000_000).rounded())
            if points.count >= 2 && latE7 == lastLat && lonE7 == lastLon { continue }
            points.append(latE7)
            points.append(lonE7)
            lastLat = latE7
            lastLon = lonE7
        }
        guard points.count >= 4 else { return nil }

        let access = value(tags, "access")
        let vehicle = value(tags, "vehicle")
        let motorVehicle = value(tags, "motor_vehicle")
        let motorcar = value(tags, "motorcar")
        let foot = value(tags, "foot")
        let junction = value(tags, "junction")
        let oneway = value(tags, "oneway")
        let onewayFoot = value(tags, "oneway_foot")

        // Voiture : routes carrossables, accès OSM respecté.
        var car = roadClass.allowsCarByDefault
        if denies(access) && !allows(motorVehicle) && !allows(motorcar) && !allows(vehicle) { car = false }
        if denies(vehicle) && !allows(motorcar) { car = false }
        if denies(motorVehicle) && !allows(motorcar) { car = false }
        if denies(motorcar) { car = false }
        if !roadClass.allowsCarByDefault && (allows(motorcar) || allows(motorVehicle)) && !denies(access) { car = true }

        // À pied : toutes les voies sauf autoroutes et pistes cyclables (sauf foot=yes).
        var footAllowed = true
        if roadClass == .motorway || roadClass == .motorwayLink || roadClass == .cycleway { footAllowed = false }
        if denies(foot) { footAllowed = false }
        if denies(access) && !allows(foot) { footAllowed = false }
        if !footAllowed && allows(foot) && !denies(access) { footAllowed = true }

        // Sens de circulation (voiture) ; les piétons ignorent le sens sauf oneway:foot.
        var direction = 0
        if ["yes", "true", "1"].contains(oneway) {
            direction = 1
        } else if ["-1", "reverse"].contains(oneway) {
            direction = -1
        } else if ["no", "false", "0"].contains(oneway) {
            direction = 0
        } else if junction == "roundabout" || junction == "circular" {
            direction = 1
        }

        let carForward = car && direction >= 0
        let carBackward = car && direction <= 0
        var footForward = footAllowed
        var footBackward = footAllowed
        if ["yes", "true", "1"].contains(onewayFoot) {
            footBackward = false
        } else if ["-1", "reverse"].contains(onewayFoot) {
            footForward = false
        }

        var flags: UInt8 = 0
        if carForward { flags |= OfflineRoutingWay.carForward }
        if carBackward { flags |= OfflineRoutingWay.carBackward }
        if footForward { flags |= OfflineRoutingWay.footForward }
        if footBackward { flags |= OfflineRoutingWay.footBackward }
        guard flags != 0 else { return nil }

        var speed = parseSpeedLimit(tags["maxspeed"])
        if speed == nil {
            let forward = parseSpeedLimit(tags["maxspeed_forward"])
            let backward = parseSpeedLimit(tags["maxspeed_backward"])
            switch (forward, backward) {
            case let (f?, b?): speed = min(f, b)
            case let (f?, nil): speed = f
            case let (nil, b?): speed = b
            default: speed = nil
            }
        }

        return OfflineRoutingWay(roadClass: roadClass.rawValue, flags: flags, speed: speed ?? 0, points: points)
    }

    static func parseSpeedLimit(_ raw: String?) -> Float? {
        guard let raw else { return nil }
        let normalized = raw
            .lowercased()
            .split(separator: ";")
            .first
            .map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !normalized.isEmpty else { return nil }
        guard !["none", "signals", "implicit", "walk", "variable"].contains(normalized) else { return nil }
        let scanner = Scanner(string: normalized)
        guard let value = scanner.scanDouble(), value.isFinite, value > 0 else { return nil }
        var metersPerSecond: Double
        if normalized.contains("mph") {
            metersPerSecond = value * 0.44704
        } else if normalized.contains("knot") {
            metersPerSecond = value * 0.514444
        } else {
            metersPerSecond = value / 3.6
        }
        guard metersPerSecond.isFinite, metersPerSecond >= 3, metersPerSecond <= 55 else { return nil }
        return Float(metersPerSecond)
    }

    private static func value(_ tags: [String: String], _ key: String) -> String {
        (tags[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func denies(_ value: String) -> Bool {
        ["no", "private", "agricultural", "forestry"].contains(value)
    }

    private static func allows(_ value: String) -> Bool {
        ["yes", "permissive", "designated", "destination", "official", "true", "1"].contains(value)
    }
}

// MARK: - Géométrie

func offlineDistanceMeters(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
    let radius = 6_371_008.8
    let phi1 = lat1 * .pi / 180
    let phi2 = lat2 * .pi / 180
    let dPhi = (lat2 - lat1) * .pi / 180
    let dLambda = (lon2 - lon1) * .pi / 180
    let a = sin(dPhi / 2) * sin(dPhi / 2) + cos(phi1) * cos(phi2) * sin(dLambda / 2) * sin(dLambda / 2)
    return 2 * radius * atan2(sqrt(a), sqrt(max(0, 1 - a)))
}

@inline(__always)
func offlineCoordKey(latE7: Int32, lonE7: Int32) -> Int64 {
    let lat = UInt64(UInt32(bitPattern: latE7 &+ 900_000_000))
    let lon = UInt64(UInt32(bitPattern: lonE7 &+ 1_800_000_000))
    return Int64(bitPattern: (lat << 32) | lon)
}

// MARK: - Tas binaire (A*)

private struct OfflineMinHeap {
    struct Item {
        var node: Int32
        var f: Double
        var g: Double
        var dist: Double
    }

    private var items: [Item] = []

    var isEmpty: Bool { items.isEmpty }

    mutating func push(node: Int32, f: Double, g: Double, dist: Double) {
        items.append(Item(node: node, f: f, g: g, dist: dist))
        var index = items.count - 1
        while index > 0 {
            let parent = (index - 1) / 2
            if items[index].f >= items[parent].f { break }
            items.swapAt(index, parent)
            index = parent
        }
    }

    mutating func pop() -> Item? {
        guard !items.isEmpty else { return nil }
        if items.count == 1 { return items.removeLast() }
        let top = items[0]
        items[0] = items.removeLast()
        var index = 0
        while true {
            let left = index * 2 + 1
            let right = left + 1
            var smallest = index
            if left < items.count && items[left].f < items[smallest].f { smallest = left }
            if right < items.count && items[right].f < items[smallest].f { smallest = right }
            if smallest == index { break }
            items.swapAt(index, smallest)
            index = smallest
        }
        return top
    }
}

// MARK: - Graphe routier hors ligne + A*

final class OfflineRoutingGraph {
    private struct Edge {
        var to: Int32
        var geomStart: Int32
        var geomCount: Int32
        var distance: Float
        var speed: Float
        /// bit 0 = voiture, bit 1 = à pied.
        var modes: UInt8
        /// Géométrie stockée dans le sens de la voie d'origine ; true = parcourue à l'envers.
        var reversed: Bool
    }

    private struct RawEdge {
        var from: Int32
        var to: Int32
        var geomStart: Int32
        var geomCount: Int32
        var distance: Float
        var speed: Float
        var modes: UInt8
        var reversed: Bool
    }

    private struct SnapCandidate {
        var u: Int32
        var v: Int32
        var index: Int
        var snapDistance: Double
        var along: Double
        var total: Double
        var lat: Double
        var lon: Double
    }

    private let nodeLat: [Float]
    private let nodeLon: [Float]
    private let head: [Int32]
    private let edges: [Edge]
    private let geomLat: [Float]
    private let geomLon: [Float]
    private let footSpeed: Float = 1.4
    private let maxCarSpeed: Float = 50

    init?(bytes: [UInt8]) {
        var header = OfflineRoutingByteCursor(bytes: bytes)
        guard header.bytes.count >= 9,
              header.u8() == OfflineRoutingFile.magic[0],
              header.u8() == OfflineRoutingFile.magic[1],
              header.u8() == OfflineRoutingFile.magic[2],
              header.u8() == OfflineRoutingFile.magic[3],
              header.u8() == OfflineRoutingFile.version,
              let wayCountU32 = header.u32() else { return nil }
        let wayCount = Int(wayCountU32)
        let dataStart = header.offset
        guard wayCount > 0 else { return nil }

        // Passage 1 : toutes les clés de points (triées) pour repérer les carrefours.
        var allKeys: [Int64] = []
        var pass1 = OfflineRoutingByteCursor(bytes: bytes, offset: dataStart)
        for _ in 0..<wayCount {
            guard pass1.u8() != nil, pass1.u8() != nil, pass1.f32() != nil, let pointCountU = pass1.u32() else { return nil }
            let pointCount = Int(pointCountU)
            guard pointCount >= 2, pass1.remaining >= pointCount * 8 else { return nil }
            for _ in 0..<pointCount {
                guard let latE7 = pass1.i32(), let lonE7 = pass1.i32() else { return nil }
                allKeys.append(offlineCoordKey(latE7: latE7, lonE7: lonE7))
            }
        }
        allKeys.sort()
        var shared = Set<Int64>()
        var keyIndex = 0
        while keyIndex + 1 < allKeys.count {
            if allKeys[keyIndex] == allKeys[keyIndex + 1] {
                let key = allKeys[keyIndex]
                shared.insert(key)
                while keyIndex < allKeys.count && allKeys[keyIndex] == key { keyIndex += 1 }
            } else {
                keyIndex += 1
            }
        }
        allKeys = []

        // Passage 2 : nœuds (extrémités + carrefours), géométrie des segments, arêtes orientées.
        var nodeMap = [Int64: Int32]()
        var nodeLatLocal: [Float] = []
        var nodeLonLocal: [Float] = []
        var geomLatLocal: [Float] = []
        var geomLonLocal: [Float] = []
        var rawEdges: [RawEdge] = []
        var wayPoints: [Int32] = []

        func nodeIndex(for key: Int64, latE7: Int32, lonE7: Int32) -> Int32 {
            if let existing = nodeMap[key] { return existing }
            let id = Int32(nodeLatLocal.count)
            nodeMap[key] = id
            nodeLatLocal.append(Float(Double(latE7) / 10_000_000))
            nodeLonLocal.append(Float(Double(lonE7) / 10_000_000))
            return id
        }

        var pass2 = OfflineRoutingByteCursor(bytes: bytes, offset: dataStart)
        for _ in 0..<wayCount {
            guard let clsRaw = pass2.u8(), let flags = pass2.u8(), let speedRaw = pass2.f32(), let pointCountU = pass2.u32() else { return nil }
            let pointCount = Int(pointCountU)
            guard pointCount >= 2, pass2.remaining >= pointCount * 8 else { return nil }
            wayPoints.removeAll(keepingCapacity: true)
            wayPoints.reserveCapacity(pointCount * 2)
            for _ in 0..<pointCount {
                guard let latE7 = pass2.i32(), let lonE7 = pass2.i32() else { return nil }
                wayPoints.append(latE7)
                wayPoints.append(lonE7)
            }

            let carF = flags & OfflineRoutingWay.carForward != 0
            let carB = flags & OfflineRoutingWay.carBackward != 0
            let footF = flags & OfflineRoutingWay.footForward != 0
            let footB = flags & OfflineRoutingWay.footBackward != 0
            guard carF || carB || footF || footB else { continue }
            let roadClass = OfflineRoadClass(rawValue: clsRaw) ?? .road
            let carSpeed = min(maxCarSpeed, max(1.5, speedRaw > 0.1 ? speedRaw : roadClass.defaultCarSpeed))

            var segStart = 0
            for pointIndex in 1..<pointCount {
                let isEnd = pointIndex == pointCount - 1
                let pointKey = offlineCoordKey(latE7: wayPoints[pointIndex * 2], lonE7: wayPoints[pointIndex * 2 + 1])
                if !isEnd && !shared.contains(pointKey) { continue }

                let a = segStart * 2
                let b = pointIndex * 2
                let startKey = offlineCoordKey(latE7: wayPoints[a], lonE7: wayPoints[a + 1])
                let endKey = offlineCoordKey(latE7: wayPoints[b], lonE7: wayPoints[b + 1])
                let u = nodeIndex(for: startKey, latE7: wayPoints[a], lonE7: wayPoints[a + 1])
                let v = nodeIndex(for: endKey, latE7: wayPoints[b], lonE7: wayPoints[b + 1])
                if u != v {
                    let geomStart = Int32(geomLatLocal.count)
                    var distance = 0.0
                    var prevLat = Double(wayPoints[a]) / 10_000_000
                    var prevLon = Double(wayPoints[a + 1]) / 10_000_000
                    geomLatLocal.append(Float(prevLat))
                    geomLonLocal.append(Float(prevLon))
                    var k = segStart + 1
                    while k <= pointIndex {
                        let lat = Double(wayPoints[k * 2]) / 10_000_000
                        let lon = Double(wayPoints[k * 2 + 1]) / 10_000_000
                        distance += offlineDistanceMeters(lat1: prevLat, lon1: prevLon, lat2: lat, lon2: lon)
                        geomLatLocal.append(Float(lat))
                        geomLonLocal.append(Float(lon))
                        prevLat = lat
                        prevLon = lon
                        k += 1
                    }
                    let geomCount = Int32(pointIndex - segStart + 1)
                    let segmentDistance = Float(distance)
                    if segmentDistance > 0.01 {
                        let forwardModes: UInt8 = (carF ? 1 : 0) | (footF ? 2 : 0)
                        let backwardModes: UInt8 = (carB ? 1 : 0) | (footB ? 2 : 0)
                        if forwardModes != 0 {
                            rawEdges.append(RawEdge(from: u, to: v, geomStart: geomStart, geomCount: geomCount,
                                                    distance: segmentDistance, speed: carSpeed, modes: forwardModes, reversed: false))
                        }
                        if backwardModes != 0 {
                            rawEdges.append(RawEdge(from: v, to: u, geomStart: geomStart, geomCount: geomCount,
                                                    distance: segmentDistance, speed: carSpeed, modes: backwardModes, reversed: true))
                        }
                    }
                }
                segStart = pointIndex
            }
        }
        guard !nodeLatLocal.isEmpty, !rawEdges.isEmpty else { return nil }

        // Listes d'adjacence compactes (CSR).
        var degree = [Int32](repeating: 0, count: nodeLatLocal.count)
        for edge in rawEdges { degree[Int(edge.from)] += 1 }
        var headLocal = [Int32](repeating: 0, count: nodeLatLocal.count + 1)
        var running: Int32 = 0
        for index in 0..<nodeLatLocal.count {
            headLocal[index] = running
            running += degree[index]
        }
        headLocal[nodeLatLocal.count] = running
        var edgesLocal = [Edge](repeating: Edge(to: 0, geomStart: 0, geomCount: 0, distance: 0, speed: 0, modes: 0, reversed: false), count: rawEdges.count)
        var positions = headLocal
        for edge in rawEdges {
            let position = Int(positions[Int(edge.from)])
            edgesLocal[position] = Edge(to: edge.to, geomStart: edge.geomStart, geomCount: edge.geomCount,
                                        distance: edge.distance, speed: edge.speed, modes: edge.modes, reversed: edge.reversed)
            positions[Int(edge.from)] = Int32(position + 1)
        }

        self.nodeLat = nodeLatLocal
        self.nodeLon = nodeLonLocal
        self.head = headLocal
        self.edges = edgesLocal
        self.geomLat = geomLatLocal
        self.geomLon = geomLonLocal
    }

    // MARK: Projection et accrochage au réseau

    private func project(point: CLLocationCoordinate2D, onEdge edge: Edge) -> (distance: Double, along: Double, total: Double, lat: Double, lon: Double)? {
        let count = Int(edge.geomCount)
        guard count >= 2 else { return nil }
        let startIndex = Int(edge.geomStart)
        let step = edge.reversed ? -1 : 1
        var previousIndex = edge.reversed ? startIndex + count - 1 : startIndex
        let metersPerDegreeLat = 111_194.9
        let metersPerDegreeLon = 111_194.9 * max(0.05, cos(point.latitude * .pi / 180))
        var along = 0.0
        var bestDistance = Double.greatestFiniteMagnitude
        var bestAlong = 0.0
        var bestLat = point.latitude
        var bestLon = point.longitude
        for _ in 1..<count {
            let nextIndex = previousIndex + step
            let aLat = Double(geomLat[previousIndex])
            let aLon = Double(geomLon[previousIndex])
            let bLat = Double(geomLat[nextIndex])
            let bLon = Double(geomLon[nextIndex])
            let ax = (aLon - point.longitude) * metersPerDegreeLon
            let ay = (aLat - point.latitude) * metersPerDegreeLat
            let bx = (bLon - point.longitude) * metersPerDegreeLon
            let by = (bLat - point.latitude) * metersPerDegreeLat
            let dx = bx - ax
            let dy = by - ay
            let lengthSquared = dx * dx + dy * dy
            var t = 0.0
            if lengthSquared > 0 {
                t = max(0, min(1, -(ax * dx + ay * dy) / lengthSquared))
            }
            let px = ax + dx * t
            let py = ay + dy * t
            let distance = (px * px + py * py).squareRoot()
            let segmentLength = lengthSquared.squareRoot()
            if distance < bestDistance {
                bestDistance = distance
                bestAlong = along + segmentLength * t
                bestLat = aLat + (bLat - aLat) * t
                bestLon = aLon + (bLon - aLon) * t
            }
            along += segmentLength
            previousIndex = nextIndex
        }
        return (bestDistance, bestAlong, along, bestLat, bestLon)
    }

    /// Les 36 arêtes les plus proches (toutes directions) dans un rayon de 1,5 km :
    /// si la rue la plus proche est un cul-de-sac piéton ou non relié, l'itinéraire
    /// peut partir d'une autre rue proche (le raccord est compté dans le temps).
    private func snapCandidates(to point: CLLocationCoordinate2D, modeBit: UInt8, maxDistance: Double, maxCandidates: Int = 36) -> [SnapCandidate] {
        var best: [SnapCandidate] = []
        best.reserveCapacity(maxCandidates + 1)
        var worstDistance = Double.greatestFiniteMagnitude
        var worstIndex = 0
        let nodeCount = nodeLat.count
        for u in 0..<nodeCount {
            let first = Int(head[u])
            let last = Int(head[u + 1])
            if first >= last { continue }
            for edgeIndex in first..<last {
                let edge = edges[edgeIndex]
                guard edge.modes & modeBit != 0 else { continue }
                guard let projection = project(point: point, onEdge: edge) else { continue }
                let distance = projection.distance
                if distance > maxDistance { continue }
                let candidate = SnapCandidate(u: Int32(u), v: edge.to, index: edgeIndex, snapDistance: distance,
                                              along: projection.along, total: projection.total,
                                              lat: projection.lat, lon: projection.lon)
                if best.count < maxCandidates {
                    best.append(candidate)
                    if best.count == maxCandidates {
                        worstDistance = -1
                        for index in 0..<best.count where best[index].snapDistance > worstDistance {
                            worstDistance = best[index].snapDistance
                            worstIndex = index
                        }
                    }
                } else if distance < worstDistance {
                    best[worstIndex] = candidate
                    worstDistance = -1
                    for index in 0..<best.count where best[index].snapDistance > worstDistance {
                        worstDistance = best[index].snapDistance
                        worstIndex = index
                    }
                }
            }
        }
        best.sort { $0.snapDistance < $1.snapDistance }
        return best
    }

    // MARK: Itinéraire (A*)

    /// Calcule un itinéraire entre deux points en suivant le réseau routier
    /// téléchargé. Retourne nil si aucun chemin n'est trouvé.
    func route(from start: CLLocationCoordinate2D, to end: CLLocationCoordinate2D, footAllowed: Bool, maxSnapDistance: Double = 1500) -> RouteGeometryResult? {
        let modeBit: UInt8 = footAllowed ? 2 : 1
        let footSpeedD = Double(footSpeed)
        let maxSpeed = footAllowed ? footSpeedD : Double(maxCarSpeed)
        let gapSpeed = footAllowed ? footSpeedD : 8.0

        let startCandidates = snapCandidates(to: start, modeBit: modeBit, maxDistance: maxSnapDistance)
        guard !startCandidates.isEmpty else { return nil }
        let endCandidates = snapCandidates(to: end, modeBit: modeBit, maxDistance: maxSnapDistance)
        guard !endCandidates.isEmpty else { return nil }

        struct Goal {
            var extraTime: Double
            var extraDist: Double
            var coordinate: CLLocationCoordinate2D
        }

        func edgeSpeed(_ edge: Edge) -> Double {
            if footAllowed { return footSpeedD }
            let speed = Double(edge.speed)
            return speed > 0.5 ? speed : footSpeedD
        }

        let nodeCount = nodeLat.count
        var gTime = [Double](repeating: .infinity, count: nodeCount)
        var cameFrom = [Int32](repeating: -1, count: nodeCount)
        var cameEdge = [Int32](repeating: -1, count: nodeCount)
        var seedPoint: [Int32: CLLocationCoordinate2D] = [:]
        var heap = OfflineMinHeap()

        // Départs : avancer le long de l'arête, du point projeté vers son extrémité (v).
        for candidate in startCandidates {
            let edge = edges[candidate.index]
            let fraction = candidate.total > 0 ? min(1, max(0, candidate.along / candidate.total)) : 0
            let remaining = Double(edge.distance) * (1 - fraction)
            let time = candidate.snapDistance / gapSpeed + remaining / edgeSpeed(edge)
            let distance = candidate.snapDistance + remaining
            let node = candidate.v
            if time < gTime[Int(node)] - 1e-9 {
                gTime[Int(node)] = time
                cameFrom[Int(node)] = -1
                cameEdge[Int(node)] = -1
                seedPoint[node] = CLLocationCoordinate2D(latitude: candidate.lat, longitude: candidate.lon)
                let heuristic = offlineDistanceMeters(lat1: Double(nodeLat[Int(node)]), lon1: Double(nodeLon[Int(node)]),
                                                      lat2: end.latitude, lon2: end.longitude) / maxSpeed
                heap.push(node: node, f: time + heuristic, g: time, dist: distance)
            }
        }

        // Arrivées : rejoindre le point projeté depuis le début de l'arête (u).
        var goals: [Int32: Goal] = [:]
        for candidate in endCandidates {
            let edge = edges[candidate.index]
            let fraction = candidate.total > 0 ? min(1, max(0, candidate.along / candidate.total)) : 0
            let traveled = Double(edge.distance) * fraction
            let time = traveled / edgeSpeed(edge) + candidate.snapDistance / gapSpeed
            let distance = traveled + candidate.snapDistance
            let node = candidate.u
            let coordinate = CLLocationCoordinate2D(latitude: candidate.lat, longitude: candidate.lon)
            if let existing = goals[node], existing.extraTime <= time { continue }
            goals[node] = Goal(extraTime: time, extraDist: distance, coordinate: coordinate)
        }

        var bestTime = Double.greatestFiniteMagnitude
        var bestDistance = Double.greatestFiniteMagnitude
        var bestNode: Int32 = -1
        while let item = heap.pop() {
            if item.f >= bestTime - 1e-9 { break }
            let u = item.node
            if item.g > gTime[Int(u)] + 1e-9 { continue }
            if let goal = goals[u] {
                let totalTime = item.g + goal.extraTime
                if totalTime < bestTime {
                    bestTime = totalTime
                    bestDistance = item.dist + goal.extraDist
                    bestNode = u
                }
            }
            let first = Int(head[Int(u)])
            let last = Int(head[Int(u) + 1])
            if first >= last { continue }
            for edgeIndex in first..<last {
                let edge = edges[edgeIndex]
                guard edge.modes & modeBit != 0 else { continue }
                let v = edge.to
                let newTime = item.g + Double(edge.distance) / edgeSpeed(edge)
                if newTime < gTime[Int(v)] - 1e-9 {
                    gTime[Int(v)] = newTime
                    cameFrom[Int(v)] = u
                    cameEdge[Int(v)] = Int32(edgeIndex)
                    let heuristic = offlineDistanceMeters(lat1: Double(nodeLat[Int(v)]), lon1: Double(nodeLon[Int(v)]),
                                                          lat2: end.latitude, lon2: end.longitude) / maxSpeed
                    heap.push(node: v, f: newTime + heuristic, g: newTime, dist: item.dist + Double(edge.distance))
                }
            }
        }
        guard bestNode >= 0, bestTime.isFinite else { return nil }

        // Reconstruction du tracé.
        var nodePath: [Int32] = []
        var current = bestNode
        var safety = 0
        while current >= 0 && safety < 2_000_000 {
            nodePath.append(current)
            current = cameFrom[Int(current)]
            safety += 1
        }
        nodePath.reverse()
        guard let firstNode = nodePath.first, let lastNode = nodePath.last else { return nil }

        var coordinates: [CLLocationCoordinate2D] = []
        func appendCoordinate(_ coordinate: CLLocationCoordinate2D) {
            if let last = coordinates.last {
                let gap = offlineDistanceMeters(lat1: last.latitude, lon1: last.longitude,
                                                lat2: coordinate.latitude, lon2: coordinate.longitude)
                if gap < 0.05 { return }
            }
            coordinates.append(coordinate)
        }
        let seedCoordinate = seedPoint[firstNode] ?? CLLocationCoordinate2D(latitude: Double(nodeLat[Int(firstNode)]), longitude: Double(nodeLon[Int(firstNode)]))
        appendCoordinate(start)
        appendCoordinate(seedCoordinate)
        if nodePath.count > 1 {
            for index in 0..<(nodePath.count - 1) {
                let v = nodePath[index + 1]
                let edgeIndex = Int(cameEdge[Int(v)])
                guard edgeIndex >= 0, edgeIndex < edges.count else { continue }
                let edge = edges[edgeIndex]
                let count = Int(edge.geomCount)
                let startIndex = Int(edge.geomStart)
                if edge.reversed {
                    var k = count - 2
                    while k >= 0 {
                        appendCoordinate(CLLocationCoordinate2D(latitude: Double(geomLat[startIndex + k]), longitude: Double(geomLon[startIndex + k])))
                        k -= 1
                    }
                } else {
                    var k = 1
                    while k < count {
                        appendCoordinate(CLLocationCoordinate2D(latitude: Double(geomLat[startIndex + k]), longitude: Double(geomLon[startIndex + k])))
                        k += 1
                    }
                }
            }
        }
        if let goal = goals[lastNode] {
            appendCoordinate(goal.coordinate)
        }
        appendCoordinate(end)
        guard coordinates.count >= 2 else { return nil }

        // Distance et durée incluent déjà les raccords hors réseau (départ/arrivée).
        return RouteGeometryResult(
            coordinates: coordinates,
            distance: bestDistance,
            expectedTravelTime: bestTime,
            extended: false
        )
    }
}

// MARK: - Téléchargement du réseau routier (Overpass, par secteurs)

struct OfflineRoutingDownloadResult {
    let wayCount: Int
    let bytes: Int64
}

enum OfflineRoutingDownloadError: LocalizedError {
    case areaTooLarge
    case storage
    case empty
    case network(String)

    var errorDescription: String? {
        switch self {
        case .areaTooLarge:
            return "zone trop grande pour le réseau routier hors ligne (max \(Int(OfflineRoutingDownloader.maxAreaSquareKilometers)) km²)"
        case .storage:
            return "stockage indisponible"
        case .empty:
            return "aucune route reçue pour cette zone"
        case .network(let message):
            return message
        }
    }
}

private struct OverpassConvertResponse: Decodable {
    struct Element: Decodable {
        struct Geometry: Decodable {
            let coordinates: [[Double]]
        }
        let id: Int64
        let geometry: Geometry?
        let tags: [String: String]?
    }
    let elements: [Element]
}

enum OfflineRoutingDownloader {
    static let maxAreaSquareKilometers: Double = 500
    static let cellTargetSideKilometers: Double = 5.0
    static let maxCells = 36
    static let userAgent = "Notes-iOS/3.5.6 (simulation GPS; usage personnel)"
    static let endpoints: [URL] = [
        URL(string: "https://overpass.openstreetmap.fr/api/interpreter")!,
        URL(string: "https://overpass-api.de/api/interpreter")!,
        URL(string: "https://maps.mail.ru/osm/tools/overpass/api/interpreter")!
    ]
    static let motorHighwayRegex = "^(motorway|trunk|primary|secondary|tertiary|unclassified|residential|living_street|service|track|road|motorway_link|trunk_link|primary_link|secondary_link|tertiary_link)$"
    static let footHighwayRegex = "^(pedestrian|footway|path|cycleway|steps|bridleway)$"
    private static let unreservedCharacters = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    static func areaSquareKilometers(centerLatitude: Double, spanLatitude: Double, spanLongitude: Double) -> Double {
        let latKm = max(0, spanLatitude) * 111.32
        let lonKm = max(0, spanLongitude) * 111.32 * max(0.05, cos(centerLatitude * .pi / 180))
        return latKm * lonKm
    }

    /// Télécharge TOUTES les routes de la zone (rues, chemins, sens uniques, accès,
    /// limitations de vitesse) et les écrit dans `fileURL` (binaire routing.bin).
    static func download(
        region: OfflineMapRegion,
        to fileURL: URL,
        progress: @escaping @Sendable (Double, String) async -> Void
    ) async throws -> OfflineRoutingDownloadResult {
        let minLat = region.centerLatitude - region.spanLatitude / 2
        let maxLat = region.centerLatitude + region.spanLatitude / 2
        let minLon = region.centerLongitude - region.spanLongitude / 2
        let maxLon = region.centerLongitude + region.spanLongitude / 2
        let latSpanKm = max(0, maxLat - minLat) * 111.32
        let lonSpanKm = max(0, maxLon - minLon) * 111.32 * max(0.05, cos(region.centerLatitude * .pi / 180))
        let area = latSpanKm * lonSpanKm
        guard area <= maxAreaSquareKilometers else { throw OfflineRoutingDownloadError.areaTooLarge }
        let rows = max(1, Int(ceil(latSpanKm / cellTargetSideKilometers)))
        let cols = max(1, Int(ceil(lonSpanKm / cellTargetSideKilometers)))
        let totalCells = rows * cols
        guard totalCells <= maxCells else { throw OfflineRoutingDownloadError.areaTooLarge }

        let fileManager = FileManager.default
        try? fileManager.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let tempURL = fileURL.appendingPathExtension("tmp")
        try? fileManager.removeItem(at: tempURL)
        guard fileManager.createFile(atPath: tempURL.path, contents: OfflineRoutingFile.header(wayCount: 0)) else {
            throw OfflineRoutingDownloadError.storage
        }
        let handle: FileHandle
        do {
            handle = try FileHandle(forWritingTo: tempURL)
            try handle.seekToEnd()
        } catch {
            try? fileManager.removeItem(at: tempURL)
            throw OfflineRoutingDownloadError.storage
        }

        var totalWays = 0
        var seenIDs = Set<Int64>()
        var cellIndex = 0
        do {
            for row in 0..<rows {
                let south = minLat + (maxLat - minLat) * Double(row) / Double(rows)
                let north = minLat + (maxLat - minLat) * Double(row + 1) / Double(rows)
                for col in 0..<cols {
                    if Task.isCancelled { throw CancellationError() }
                    let west = minLon + (maxLon - minLon) * Double(col) / Double(cols)
                    let east = minLon + (maxLon - minLon) * Double(col + 1) / Double(cols)
                    let fraction = 0.05 + 0.9 * Double(cellIndex) / Double(max(1, totalCells))
                    await progress(fraction, "Réseau routier \(cellIndex + 1)/\(totalCells)…")
                    let data = try await fetchCell(south: south, west: west, north: north, east: east, cellIndex: cellIndex)
                    if Task.isCancelled { throw CancellationError() }
                    let elements: [OverpassConvertResponse.Element]
                    do {
                        elements = try JSONDecoder().decode(OverpassConvertResponse.self, from: data).elements
                    } catch {
                        throw OfflineRoutingDownloadError.network("réponse Overpass illisible")
                    }
                    var buffer = Data()
                    buffer.reserveCapacity(min(data.count / 2 + 1024, 12_000_000))
                    for element in elements {
                        if !seenIDs.insert(element.id).inserted { continue }
                        guard let tags = element.tags,
                              let coordinates = element.geometry?.coordinates,
                              let way = OfflineRoutingParser.parse(tags: tags, coordinates: coordinates) else { continue }
                        OfflineRoutingFile.append(way: way, to: &buffer)
                        totalWays += 1
                    }
                    if !buffer.isEmpty {
                        try handle.write(contentsOf: buffer)
                    }
                    cellIndex += 1
                }
            }
            guard totalWays > 0 else { throw OfflineRoutingDownloadError.empty }
            var countData = Data()
            OfflineRoutingFile.appendU32(UInt32(totalWays), to: &countData)
            try handle.seek(toOffset: UInt64(OfflineRoutingFile.magic.count + 1))
            try handle.write(contentsOf: countData)
            try handle.close()
            let attributes = try fileManager.attributesOfItem(atPath: tempURL.path)
            let bytes = (attributes[.size] as? NSNumber)?.int64Value ?? 0
            try? fileManager.removeItem(at: fileURL)
            try fileManager.moveItem(at: tempURL, to: fileURL)
            await progress(1.0, "Réseau routier enregistré (\(totalWays) routes)")
            return OfflineRoutingDownloadResult(wayCount: totalWays, bytes: bytes)
        } catch {
            try? handle.close()
            try? fileManager.removeItem(at: tempURL)
            throw error
        }
    }

    static func overpassQuery(south: Double, west: Double, north: Double, east: Double) -> String {
        let bbox = String(format: "%.6f,%.6f,%.6f,%.6f", south, west, north, east)
        return """
        [out:json][timeout:60];
        way["highway"~"\(motorHighwayRegex)"](\(bbox));
        convert way ::id=id(), ::geom=geom(), highway=t["highway"], oneway=t["oneway"], maxspeed=t["maxspeed"], maxspeed_forward=t["maxspeed:forward"], maxspeed_backward=t["maxspeed:backward"], access=t["access"], motor_vehicle=t["motor_vehicle"], motorcar=t["motorcar"], vehicle=t["vehicle"], foot=t["foot"], junction=t["junction"], oneway_foot=t["oneway:foot"];
        out geom;
        way["highway"~"\(footHighwayRegex)"](\(bbox));
        convert way ::id=id(), ::geom=geom(), highway=t["highway"], foot=t["foot"], access=t["access"], oneway_foot=t["oneway:foot"];
        out geom;
        """
    }

    private static func fetchCell(south: Double, west: Double, north: Double, east: Double, cellIndex: Int) async throws -> Data {
        let query = overpassQuery(south: south, west: west, north: north, east: east)
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: unreservedCharacters) else {
            throw OfflineRoutingDownloadError.network("requête Overpass invalide")
        }
        let body = Data(("data=" + encoded).utf8)
        var lastError: Error = OfflineRoutingDownloadError.network("Overpass indisponible")
        let attempts = 4
        for attempt in 0..<attempts {
            if Task.isCancelled { throw CancellationError() }
            let endpoint = endpoints[(cellIndex + attempt) % endpoints.count]
            var request = URLRequest(url: endpoint, timeoutInterval: 120)
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                if Task.isCancelled { throw CancellationError() }
                let code = (response as? HTTPURLResponse)?.statusCode ?? -1
                if code == 200, data.first == 0x7B {
                    return data
                }
                lastError = OfflineRoutingDownloadError.network("Overpass a répondu \(code)")
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if Task.isCancelled { throw CancellationError() }
                lastError = error
            }
            if attempt + 1 < attempts {
                try? await Task.sleep(nanoseconds: UInt64(attempt + 1) * 1_500_000_000)
            }
        }
        throw lastError
    }
}

// MARK: - Moteur hors ligne (cache du graphe + limitations)

actor OfflineRouteEngine {
    static let shared = OfflineRouteEngine()

    private var cachedRegionID: UUID?
    private var cachedGraph: OfflineRoutingGraph?
    private let maxSpeedLimitWays = 3500

    /// Itinéraire hors ligne si une zone téléchargée couvre le départ ET l'arrivée.
    func route(
        from start: CLLocationCoordinate2D,
        to end: CLLocationCoordinate2D,
        footAllowed: Bool,
        regions: [OfflineMapRegion]
    ) async -> RouteGeometryResult? {
        let margin = 0.02
        let candidates = regions.filter { region in
            guard (region.routingWayCount ?? 0) > 0 else { return false }
            return region.contains(latitude: start.latitude, longitude: start.longitude, margin: margin)
                && region.contains(latitude: end.latitude, longitude: end.longitude, margin: margin)
        }.sorted { $0.areaSquareKilometers < $1.areaSquareKilometers }
        for region in candidates {
            if Task.isCancelled { return nil }
            guard let graph = graph(for: region) else { continue }
            if let result = graph.route(from: start, to: end, footAllowed: footAllowed) {
                return result
            }
        }
        return nil
    }

    private func graph(for region: OfflineMapRegion) -> OfflineRoutingGraph? {
        if cachedRegionID == region.id, let cachedGraph { return cachedGraph }
        let url = OfflineMapStore.routingFileURL(for: region)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let bytes = [UInt8](data)
        guard let graph = OfflineRoutingGraph(bytes: bytes) else { return nil }
        cachedRegionID = region.id
        cachedGraph = graph
        return graph
    }

    /// Limitations de vitesse des voies téléchargées, autour de l'itinéraire.
    func speedLimitWays(covering coordinates: [CLLocationCoordinate2D], regions: [OfflineMapRegion]) async -> [OpenStreetMapWay] {
        guard let first = coordinates.first else { return [] }
        var minLat = first.latitude
        var maxLat = first.latitude
        var minLon = first.longitude
        var maxLon = first.longitude
        for coordinate in coordinates.dropFirst() {
            minLat = min(minLat, coordinate.latitude)
            maxLat = max(maxLat, coordinate.latitude)
            minLon = min(minLon, coordinate.longitude)
            maxLon = max(maxLon, coordinate.longitude)
        }
        let padding = 0.0015
        let boxMinLat = minLat - padding
        let boxMaxLat = maxLat + padding
        let boxMinLon = minLon - padding
        let boxMaxLon = maxLon + padding
        let sampleStep = max(1, coordinates.count / 400)
        var samples: [CLLocationCoordinate2D] = []
        var sampleIndex = 0
        while sampleIndex < coordinates.count {
            samples.append(coordinates[sampleIndex])
            sampleIndex += sampleStep
        }
        let cosLat = cos(first.latitude * .pi / 180)
        var candidates: [(score: Double, way: OpenStreetMapWay)] = []
        for region in regions where (region.routingWayCount ?? 0) > 0 {
            if Task.isCancelled { break }
            guard region.maxLatitude >= boxMinLat, region.minLatitude <= boxMaxLat,
                  region.maxLongitude >= boxMinLon, region.minLongitude <= boxMaxLon else { continue }
            let url = OfflineMapStore.routingFileURL(for: region)
            guard let data = try? Data(contentsOf: url) else { continue }
            let bytes = [UInt8](data)
            var cursor = OfflineRoutingByteCursor(bytes: bytes)
            guard cursor.bytes.count >= 9,
                  cursor.u8() == OfflineRoutingFile.magic[0],
                  cursor.u8() == OfflineRoutingFile.magic[1],
                  cursor.u8() == OfflineRoutingFile.magic[2],
                  cursor.u8() == OfflineRoutingFile.magic[3],
                  cursor.u8() == OfflineRoutingFile.version,
                  let wayCountU32 = cursor.u32() else { continue }
            let wayCount = Int(wayCountU32)
            for _ in 0..<wayCount {
                guard cursor.u8() != nil, let flags = cursor.u8(), let speed = cursor.f32(), let countU = cursor.u32() else { break }
                let count = Int(countU)
                guard count >= 2, cursor.remaining >= count * 8 else { break }
                let hasSpeed = speed > 1.0 && flags != 0
                var inBox = false
                var wayCoordinates: [CLLocationCoordinate2D] = []
                if hasSpeed { wayCoordinates.reserveCapacity(count) }
                for _ in 0..<count {
                    guard let latE7 = cursor.i32(), let lonE7 = cursor.i32() else { break }
                    if hasSpeed {
                        let lat = Double(latE7) / 10_000_000
                        let lon = Double(lonE7) / 10_000_000
                        wayCoordinates.append(CLLocationCoordinate2D(latitude: lat, longitude: lon))
                        if lat >= boxMinLat && lat <= boxMaxLat && lon >= boxMinLon && lon <= boxMaxLon { inBox = true }
                    }
                }
                if hasSpeed && inBox && wayCoordinates.count >= 2 {
                    let score = Self.proximityScore(wayCoordinates, samples: samples, cosLat: cosLat)
                    candidates.append((score, OpenStreetMapWay(geometry: wayCoordinates, speedLimitMetersPerSecond: CLLocationSpeed(speed))))
                    if candidates.count >= 7000 {
                        candidates.sort { $0.score < $1.score }
                        candidates.removeLast(candidates.count - 3500)
                    }
                }
            }
        }
        candidates.sort { $0.score < $1.score }
        return candidates.prefix(maxSpeedLimitWays).map { $0.way }
    }

    private static func proximityScore(_ wayCoordinates: [CLLocationCoordinate2D], samples: [CLLocationCoordinate2D], cosLat: Double) -> Double {
        var best = Double.greatestFiniteMagnitude
        let step = max(1, wayCoordinates.count / 4)
        var index = 0
        while index < wayCoordinates.count {
            let coordinate = wayCoordinates[index]
            for sample in samples {
                let dLat = coordinate.latitude - sample.latitude
                let dLon = (coordinate.longitude - sample.longitude) * cosLat
                let squared = dLat * dLat + dLon * dLon
                if squared < best { best = squared }
            }
            index += step
        }
        return best
    }
}

// MARK: - Zone téléchargée

extension OfflineMapRegion {
    func contains(latitude: Double, longitude: Double, margin: Double) -> Bool {
        latitude >= minLatitude - margin
            && latitude <= maxLatitude + margin
            && longitude >= minLongitude - margin
            && longitude <= maxLongitude + margin
    }
}


