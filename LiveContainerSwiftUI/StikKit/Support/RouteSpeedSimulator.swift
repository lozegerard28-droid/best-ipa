//
//  RouteSpeedSimulator.swift
//  Note's (StikKit)
//
//  Simulateur GPS — moteur de vitesse variable pour un itinéraire complet.
//  La vitesse moyenne demandée est un objectif sur tout le trajet (moyenne
//  harmonique pondérée par la distance = distance totale / temps total), pas
//  une vitesse constante :
//  - à pied : variation aléatoire lisse entre la vitesse minimale et la
//    vitesse maximale, ajustée pour approcher la moyenne demandée ;
//  - en voiture : vitesses construites autour des limitations de vitesse des
//    portions (OpenStreetMap maxspeed), avec de légères variations au-dessus
//    et en dessous, puis ajustement pour approcher la moyenne demandée ;
//  - Auto : en voiture, la vitesse suit les limitations ; à pied, un style
//    (marche lente / normale / rapide / course) fixe la moyenne et la plage.
//
//  researched: yes — sources : Prism (moteur de téléchargement, pour le volet
//  téléchargements), MapKit MKDirections, FOSSGIS OSRM (routing.openstreetmap.de,
//  profils routed-car / routed-foot), Overpass API (maxspeed).
//  2.8.1 : échelle de distance minimale strictement supérieure à la distance
//  réelle (pas de 500 m à pied / 1 km en voiture, puis 1 à 5 km), contrôle de
//  vitesse en cours de trajet (multiplicateur appliqué aux délais de lecture).
//  Husk 3.4 QemuRunner.swift (référence moteur, lu pour le volet chargement) :
//  -d retiré (flux continu d'erreurs invité), QoS .userInteractive, panneau 360 px.
//

import Foundation
import CoreLocation
import Combine

// MARK: - Réglages du trajet

enum RouteSpeedEntryMode: String, CaseIterable, Identifiable, Sendable {
    case auto
    case kilometersPerHour
    case pace

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "Auto"
        case .kilometersPerHour: return "km/h"
        case .pace: return "Allure"
        }
    }
}

enum WalkingAutoStyle: String, CaseIterable, Identifiable, Sendable {
    case slow
    case normal
    case fast
    case run

    var id: String { rawValue }

    var title: String {
        switch self {
        case .slow: return "Marche lente"
        case .normal: return "Marche normale"
        case .fast: return "Marche rapide"
        case .run: return "Course"
        }
    }

    /// Vitesse moyenne automatique (m/s).
    var meanSpeed: CLLocationSpeed {
        switch self {
        case .slow: return 3.5 / 3.6
        case .normal: return 5.0 / 3.6
        case .fast: return 6.5 / 3.6
        case .run: return 10.0 / 3.6
        }
    }

    /// Plage de variation automatique (m/s).
    var speedRange: ClosedRange<CLLocationSpeed> {
        switch self {
        case .slow: return (2.8 / 3.6)...(4.2 / 3.6)
        case .normal: return (4.0 / 3.6)...(6.0 / 3.6)
        case .fast: return (5.2 / 3.6)...(7.8 / 3.6)
        case .run: return (8.0 / 3.6)...(12.0 / 3.6)
        }
    }

    var detail: String {
        switch self {
        case .slow: return "Environ 3,5 km/h, variation de 2,8 à 4,2 km/h."
        case .normal: return "Environ 5,0 km/h, variation de 4,0 à 6,0 km/h."
        case .fast: return "Environ 6,5 km/h, variation de 5,2 à 7,8 km/h."
        case .run: return "Environ 10,0 km/h, variation de 8,0 à 12,0 km/h."
        }
    }
}

enum RoutePathKind: String, CaseIterable, Identifiable, Sendable {
    case roadsOnly
    case roadsAndPaths

    var id: String { rawValue }

    var title: String {
        switch self {
        case .roadsOnly: return "Routes uniquement"
        case .roadsAndPaths: return "Routes et chemins"
        }
    }

    var detail: String {
        switch self {
        case .roadsOnly: return "L'itinéraire reste sur les routes carrossables."
        case .roadsAndPaths: return "L'itinéraire peut aussi emprunter les chemins et sentiers accessibles au mode de déplacement."
        }
    }
}

struct RouteSpeedConfiguration: Sendable {
    var isDriving: Bool
    var entryMode: RouteSpeedEntryMode
    /// Vitesse saisie par l'utilisateur en m/s (km/h ou allure convertie).
    var enteredSpeedMps: CLLocationSpeed?
    var walkingStyle: WalkingAutoStyle
    var userMinSpeedMps: CLLocationSpeed?
    var userMaxSpeedMps: CLLocationSpeed?

    var isAuto: Bool { entryMode == .auto }
}

struct RouteSpeedPlan: Sendable {
    /// Vitesse retenue pour chaque segment de l'itinéraire (m/s).
    let segmentSpeeds: [CLLocationSpeed]
    let totalDuration: TimeInterval
    let totalDistance: CLLocationDistance
    /// Moyenne réellement obtenue sur tout le trajet (m/s).
    let averageSpeed: CLLocationSpeed
    /// Objectif de moyenne (m/s) : vitesse demandée, style auto, ou moyenne des limitations.
    let targetAverageSpeed: CLLocationSpeed
    let minimumSpeed: CLLocationSpeed
    let maximumSpeed: CLLocationSpeed

    var averageKilometersPerHour: Double { averageSpeed * 3.6 }
    var targetKilometersPerHour: Double { targetAverageSpeed * 3.6 }
}

// MARK: - Analyse des saisies (km/h, allure, distance)

enum RouteSpeedParser {
    static let logMarker = "notes.gps.routespeed"

    static func parseKilometersPerHour(_ text: String) -> Double? {
        var value = text.lowercased().replacingOccurrences(of: ",", with: ".")
        value = value.replacingOccurrences(of: "km/h", with: "")
        value = value.replacingOccurrences(of: "kmh", with: "")
        value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, let speed = Double(value), speed.isFinite, speed > 0, speed <= 300 else {
            return nil
        }
        return speed
    }

    /// Allure en secondes par kilomètre. Formats acceptés : 5'30", 5'30, 5:30, 5’30”, 5.5 (minutes décimales).
    static func parsePaceSecondsPerKilometer(_ text: String) -> Double? {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        value = value.replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "′", with: "'")
            .replacingOccurrences(of: "”", with: "\"")
            .replacingOccurrences(of: "″", with: "\"")
            .replacingOccurrences(of: "/km", with: "")
            .replacingOccurrences(of: " ", with: "")

        if let colon = value.firstIndex(of: ":") {
            let minutes = Double(String(value[..<colon])) ?? -1
            let secondsText = String(value[value.index(after: colon)...]).replacingOccurrences(of: "\"", with: "")
            let seconds = Double(secondsText) ?? -1
            guard minutes >= 0, seconds >= 0, seconds < 60 else { return nil }
            let total = minutes * 60 + seconds
            return total > 0 ? total : nil
        }
        if let apostrophe = value.firstIndex(of: "'") {
            let minutes = Double(String(value[..<apostrophe])) ?? -1
            let secondsText = String(value[value.index(after: apostrophe)...]).replacingOccurrences(of: "\"", with: "")
            let seconds = secondsText.isEmpty ? 0 : (Double(secondsText) ?? -1)
            guard minutes >= 0, seconds >= 0, seconds < 60 else { return nil }
            let total = minutes * 60 + seconds
            return total > 0 ? total : nil
        }
        if let minutes = Double(value), minutes.isFinite, minutes > 0, minutes < 180 {
            return minutes * 60
        }
        return nil
    }

    static func parseDistanceKilometers(_ text: String) -> Double? {
        var value = text.lowercased().replacingOccurrences(of: ",", with: ".")
        value = value.replacingOccurrences(of: "km", with: "")
        value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, let distance = Double(value), distance.isFinite, distance > 0, distance <= 500 else {
            return nil
        }
        return distance
    }

    static func speedMps(kilometersPerHour: Double) -> CLLocationSpeed {
        kilometersPerHour / 3.6
    }

    static func speedMps(secondsPerKilometer: Double) -> CLLocationSpeed {
        guard secondsPerKilometer > 0 else { return 0 }
        return 1000 / secondsPerKilometer
    }

    static func speedMpsFromKilometersPerHourText(_ text: String) -> CLLocationSpeed? {
        guard let kmh = parseKilometersPerHour(text) else { return nil }
        return speedMps(kilometersPerHour: kmh)
    }

    static func speedMpsFromPaceText(_ text: String) -> CLLocationSpeed? {
        guard let seconds = parsePaceSecondsPerKilometer(text) else { return nil }
        return speedMps(secondsPerKilometer: seconds)
    }

    static func formatKilometersPerHour(_ mps: Double) -> String {
        String(format: "%.1f", mps * 3.6).replacingOccurrences(of: ".", with: ",")
    }

    static func formatPace(_ mps: Double) -> String {
        guard mps > 0.05 else { return "—" }
        let seconds = max(1, Int((1000 / mps).rounded()))
        let remainder = String(format: "%02d", seconds % 60)
        return "\(seconds / 60)'\(remainder)\"/km"
    }

    static func formatDistanceKilometers(_ meters: Double) -> String {
        let kilometers = meters / 1000
        if kilometers >= 100 {
            return String(format: "%.0f km", kilometers)
        }
        return String(format: "%.1f km", kilometers).replacingOccurrences(of: ".", with: ",")
    }

    /// Écart de distance lisible : « 500 m », « 1,5 km ».
    static func formatDistanceDelta(_ meters: Double) -> String {
        if meters < 999.5 {
            return "\(Int(meters.rounded())) m"
        }
        return String(format: "%.1f km", meters / 1000).replacingOccurrences(of: ".", with: ",")
    }

    /// Durée lisible : « 45 s », « 9 min », « 1 h 05 min ».
    static func formatDuration(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds).rounded())
        if total < 60 { return "\(total) s" }
        let minutes = total / 60
        if minutes < 60 { return "\(minutes) min" }
        return String(format: "%d h %02d min", minutes / 60, minutes % 60)
    }

    /// Multiplicateur de vitesse en cours de trajet : « ×1 », « ×1,25 ».
    static func formatMultiplier(_ multiplier: Double) -> String {
        String(format: "%g", multiplier).replacingOccurrences(of: ".", with: ",")
    }

    /// Valeur en kilomètres à enregistrer (réglages, favoris).
    static func formatKilometersForStorage(_ meters: Double) -> String {
        String(format: "%.2f", meters / 1000).replacingOccurrences(of: ".", with: ",")
    }
}

// MARK: - Échelle de la distance minimale

/// La distance minimale se choisit APRÈS le trajet réel et doit être
/// strictement supérieure à sa distance. Précision : 500 m à pied (un détour
/// de 500 m est faisable), 1 km en voiture (sorties et détours plus grands),
/// puis le pas grandit avec la longueur : 1, 2, 3, 4 et jusqu'à 5 km.
enum RouteMinimumDistanceScale {
    static let logMarker = "notes.gps.minDistanceScale"
    static let maximumDistanceMeters: CLLocationDistance = 500_000
    static let largestStep: CLLocationDistance = 5_000
    static let walkingStep: CLLocationDistance = 500
    static let drivingStep: CLLocationDistance = 1_000

    /// Pas le plus fin réalisable : 500 m à pied, 1 km en voiture.
    static func baseStep(isDriving: Bool, roadsAndPaths: Bool) -> CLLocationDistance {
        isDriving ? drivingStep : walkingStep
    }

    /// Pas de l'échelle à utiliser pour une distance donnée (≤ 5 km).
    static func step(forDistance distance: CLLocationDistance, isDriving: Bool) -> CLLocationDistance {
        if distance < 5_000 { return isDriving ? drivingStep : walkingStep }
        if distance < 10_000 { return 1_000 }
        if distance < 20_000 { return 2_000 }
        if distance < 30_000 { return 3_000 }
        if distance < 40_000 { return 4_000 }
        return largestStep
    }

    /// Première valeur strictement supérieure à la distance réelle.
    static func firstStrictlyGreater(than realDistance: CLLocationDistance, isDriving: Bool) -> CLLocationDistance {
        let step = baseStep(isDriving: isDriving, roadsAndPaths: true)
        let safeReal = realDistance.isFinite ? max(0, realDistance) : 0
        let next = (floor(safeReal / step) + 1) * step
        return min(maximumDistanceMeters, max(step, next))
    }

    /// Valeurs proposées, toutes strictement supérieures à la distance réelle,
    /// sur une échelle dont le pas va de 500 m / 1 km jusqu'à 5 km.
    static func options(
        above realDistance: CLLocationDistance,
        isDriving: Bool,
        roadsAndPaths: Bool,
        limit: Int = 24
    ) -> [CLLocationDistance] {
        let safeReal = realDistance.isFinite ? max(0, realDistance) : 0
        var result: [CLLocationDistance] = []
        var value = firstStrictlyGreater(than: safeReal, isDriving: isDriving)
        while result.count < limit, value <= maximumDistanceMeters, value > safeReal + 0.5 {
            result.append(value)
            value += step(forDistance: value, isDriving: isDriving)
        }
        return result
    }
}

// MARK: - Vitesse en cours de trajet

/// Multiplicateur de vitesse modifiable PENDANT la simulation d'itinéraire :
/// les délais entre points sont divisés par le multiplicateur (1,25× = 25 %
/// plus rapide), sans recalculer l'itinéraire ni les limitations.
final class RoutePlaybackSpeedControl: ObservableObject {
    static let logMarker = "notes.gps.liveSpeed"
    static let minimumMultiplier = 0.5
    static let maximumMultiplier = 5.0
    static let step = 0.25

    @Published private(set) var multiplier: Double = 1.0
    private let lock = NSLock()
    private var stored: Double = 1.0

    func current() -> Double {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func increase() { set(current() + Self.step) }
    func decrease() { set(current() - Self.step) }
    func reset() { set(1.0) }

    func set(_ value: Double) {
        let clamped = min(Self.maximumMultiplier, max(Self.minimumMultiplier, (value * 4).rounded() / 4))
        lock.lock()
        stored = clamped
        lock.unlock()
        DispatchQueue.main.async { [weak self] in self?.multiplier = clamped }
    }
}

// MARK: - Service d'itinéraire OSRM (routes / chemins)

struct RouteGeometryResult {
    var coordinates: [CLLocationCoordinate2D]
    var distance: CLLocationDistance
    var expectedTravelTime: TimeInterval
    var extended: Bool = false
}

enum RouteOSRMService {
    static let baseURLString = "https://routing.openstreetmap.de"
    static let carProfile = "routed-car"
    static let footProfile = "routed-foot"
    static let logMarker = "notes.gps.osrm"

    private struct OSRMResponse: Decodable {
        struct Route: Decodable {
            struct Geometry: Decodable {
                let coordinates: [[Double]]
            }
            let geometry: Geometry
            let distance: Double
            let duration: Double
        }
        let routes: [Route]
    }

    static func profileName(footAllowed: Bool) -> String {
        footAllowed ? footProfile : carProfile
    }

    /// Itinéraire OSM. `footAllowed == false` → routes carrossables uniquement
    /// (profil voiture) ; `footAllowed == true` → chemins et sentiers autorisés
    /// pour la marche (profil piéton). L'appelant retombe sur MKDirections si
    /// le service échoue.
    static func route(
        from start: CLLocationCoordinate2D,
        to end: CLLocationCoordinate2D,
        footAllowed: Bool,
        timeout: TimeInterval = 15
    ) async throws -> RouteGeometryResult {
        let profile = profileName(footAllowed: footAllowed)
        let coordinates = String(
            format: "%.6f,%.6f;%.6f,%.6f",
            start.longitude, start.latitude, end.longitude, end.latitude
        )
        var components = URLComponents(
            string: "\(baseURLString)/\(profile)/route/v1/driving/\(coordinates)"
        )
        components?.queryItems = [
            URLQueryItem(name: "overview", value: "full"),
            URLQueryItem(name: "geometries", value: "geojson"),
            URLQueryItem(name: "steps", value: "false"),
            URLQueryItem(name: "alternatives", value: "false")
        ]
        guard let url = components?.url else {
            throw NSError(domain: "NotesItineraire", code: -10, userInfo: [
                NSLocalizedDescriptionKey: "Adresse d'itinéraire invalide."
            ])
        }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("Notes-iOS/2.8 (simulation GPS)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw NSError(domain: "NotesItineraire", code: code, userInfo: [
                NSLocalizedDescriptionKey: "Le service d'itinéraire a répondu \(code)."
            ])
        }
        let decoded = try JSONDecoder().decode(OSRMResponse.self, from: data)
        guard let first = decoded.routes.first else {
            throw NSError(domain: "NotesItineraire", code: -11, userInfo: [
                NSLocalizedDescriptionKey: "Aucun itinéraire pour ce mode de déplacement."
            ])
        }
        let path: [CLLocationCoordinate2D] = first.geometry.coordinates.compactMap { pair in
            guard pair.count >= 2, pair[0].isFinite, pair[1].isFinite else { return nil }
            return CLLocationCoordinate2D(latitude: pair[1], longitude: pair[0])
        }
        guard path.count >= 2, first.distance > 0 else {
            throw NSError(domain: "NotesItineraire", code: -12, userInfo: [
                NSLocalizedDescriptionKey: "Itinéraire vide."
            ])
        }
        return RouteGeometryResult(
            coordinates: path,
            distance: first.distance,
            expectedTravelTime: first.duration
        )
    }
}

// MARK: - Simulateur de vitesse

enum RouteSpeedSimulator {
    static let logMarker = "notes.gps.routespeed"
    static let minimumSpeed: CLLocationSpeed = 0.15
    /// Marge autorisée autour d'une limitation de vitesse (±12 %).
    static let drivingLimitVariation = 0.12
    /// Amplitude de la variation naturelle autour de la limitation (±9 %).
    static let drivingNoiseAmplitude = 0.09
    /// Amplitude maximale de la variation à pied (fraction de la moyenne).
    static let walkingNoiseAmplitude = 0.26
    static let defaultDrivingLimit: CLLocationSpeed = 50.0 / 3.6

    private struct SplitMix64 {
        private var state: UInt64

        init(seed: UInt64) {
            state = seed == 0 ? 0x9E3779B97F4A7C15 : seed
        }

        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var value = state
            value = (value ^ (value >> 30)) &* 0xBF58476D1CE4E5B9
            value = (value ^ (value >> 27)) &* 0x94D049BB133111EB
            return value ^ (value >> 31)
        }

        mutating func signedUnit() -> Double {
            let unit = Double(next() >> 11) / Double(UInt64(1) << 53)
            return unit * 2 - 1
        }
    }

    static func defaultTargetSpeed(for configuration: RouteSpeedConfiguration) -> CLLocationSpeed {
        if let entered = configuration.enteredSpeedMps, entered.isFinite, entered > 0.1 {
            return entered
        }
        if configuration.isDriving {
            return defaultDrivingLimit
        }
        return configuration.walkingStyle.meanSpeed
    }

    /// Estimation rapide de la moyenne pour l'ETA initiale (nil = inconnue, Auto voiture).
    static func estimatedAverageSpeed(for configuration: RouteSpeedConfiguration) -> CLLocationSpeed? {
        if let entered = configuration.enteredSpeedMps, entered.isFinite, entered > 0.1 {
            return entered
        }
        if configuration.isDriving {
            return configuration.entryMode == .auto ? nil : defaultDrivingLimit
        }
        return configuration.walkingStyle.meanSpeed
    }

    static func makePlan(
        segmentDistances: [CLLocationDistance],
        speedLimits: [CLLocationSpeed?],
        configuration: RouteSpeedConfiguration,
        seed: UInt64 = 0x4E6F746573475053
    ) -> RouteSpeedPlan {
        let count = segmentDistances.count
        guard count > 0 else {
            return RouteSpeedPlan(segmentSpeeds: [], totalDuration: 0, totalDistance: 0,
                                  averageSpeed: 0, targetAverageSpeed: 0,
                                  minimumSpeed: 0, maximumSpeed: 0)
        }
        let distances = segmentDistances.map { max($0, 0.01) }
        let totalDistance = distances.reduce(0, +)

        // Limitations connues (conduite) et moyenne des limitations.
        var limits = [CLLocationSpeed?](repeating: nil, count: count)
        var knownLimitDistance = 0.0
        var knownLimitWeightedSum = 0.0
        if configuration.isDriving {
            for index in 0..<count {
                let raw: CLLocationSpeed? = index < speedLimits.count ? speedLimits[index] : nil
                if let raw, raw.isFinite, raw > 1.0 {
                    limits[index] = raw
                    knownLimitDistance += distances[index]
                    knownLimitWeightedSum += raw * distances[index]
                }
            }
        }
        let meanLimit = knownLimitDistance > 0
            ? knownLimitWeightedSum / knownLimitDistance
            : defaultDrivingLimit

        // Bornes globales demandées par l'utilisateur.
        var globalLow: Double? = configuration.userMinSpeedMps.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        var globalHigh: Double? = configuration.userMaxSpeedMps.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        if let low = globalLow, let high = globalHigh, low > high {
            swap(&globalLow, &globalHigh)
        }

        // Objectif de moyenne.
        let target: Double
        if configuration.entryMode == .auto {
            target = configuration.isDriving
                ? (knownLimitDistance > 0 ? knownLimitWeightedSum / knownLimitDistance : defaultDrivingLimit)
                : configuration.walkingStyle.meanSpeed
        } else if let entered = configuration.enteredSpeedMps, entered.isFinite, entered > 0.1 {
            target = entered
        } else {
            target = configuration.isDriving ? meanLimit : configuration.walkingStyle.meanSpeed
        }

        // Bornes et vitesse de base par segment.
        var lows = [Double](repeating: minimumSpeed, count: count)
        var highs = [Double](repeating: minimumSpeed, count: count)
        var bases = [Double](repeating: target, count: count)
        for index in 0..<count {
            let base: Double
            var low: Double
            var high: Double
            if configuration.isDriving {
                if let limit = limits[index] {
                    base = limit
                    low = limit * (1 - drivingLimitVariation)
                    high = limit * (1 + drivingLimitVariation)
                } else if configuration.entryMode == .auto {
                    base = meanLimit
                    low = meanLimit * 0.65
                    high = meanLimit * 1.35
                } else {
                    base = target
                    low = target * 0.65
                    high = target * 1.35
                }
            } else {
                base = target
                if configuration.entryMode == .auto {
                    let range = configuration.walkingStyle.speedRange
                    low = range.lowerBound
                    high = range.upperBound
                } else {
                    low = target * 0.72
                    high = target * 1.28
                }
            }
            // Les bornes saisies par l'utilisateur remplacent les bornes automatiques.
            if let lowBound = globalLow { low = lowBound }
            if let highBound = globalHigh { high = highBound }
            low = max(low, minimumSpeed)
            high = max(high, minimumSpeed)
            if low > high {
                if globalHigh == nil { high = low * 1.08 }
                if globalLow == nil { low = high * 0.92 }
                if low > high { low = high }
            }
            lows[index] = low
            highs[index] = high
            bases[index] = min(max(base, low), high)
        }

        // Bruit lisse (AR(1) + petit jitter) : des variations naturelles, pas
        // une vitesse constante ni un bruit blanc.
        var rng = SplitMix64(seed: seed &+ UInt64(count) &* 0x9E3779B97F4A7C15)
        var rawSpeeds = [Double](repeating: target, count: count)
        var smooth = 0.0
        for index in 0..<count {
            let uniform = rng.signedUnit()
            smooth = 0.78 * smooth + 0.22 * uniform
            let jitter = rng.signedUnit()
            let noise = min(1, max(-1, 0.72 * smooth + 0.28 * jitter))
            if configuration.isDriving {
                rawSpeeds[index] = bases[index] * (1 + drivingNoiseAmplitude * noise)
            } else {
                let span = max(0, (highs[index] - lows[index]) / 2)
                let budget: Double
                if globalLow != nil && globalHigh != nil {
                    budget = span * 0.9
                } else {
                    budget = min(walkingNoiseAmplitude * target, span)
                }
                rawSpeeds[index] = bases[index] + budget * noise
            }
        }

        // Ajustement global pour approcher la moyenne demandée (Auto voiture =
        // pas d'ajustement : la vitesse suit les limitations).
        let speedScale: Double
        if configuration.isDriving && configuration.entryMode == .auto {
            speedScale = 1.0
        } else {
            speedScale = solveScale(
                rawSpeeds: rawSpeeds,
                distances: distances,
                lows: lows,
                highs: highs,
                target: target
            )
        }

        var speeds = [CLLocationSpeed](repeating: minimumSpeed, count: count)
        var totalDuration = 0.0
        for index in 0..<count {
            let scaled = rawSpeeds[index] * speedScale
            let speed = max(minimumSpeed, min(highs[index], max(lows[index], scaled)))
            speeds[index] = speed
            totalDuration += distances[index] / speed
        }
        var averageSpeed = totalDuration > 0 ? totalDistance / totalDuration : 0

        // Si l'ajustement a écrasé la variation (cible impossible à atteindre
        // dans les bornes), on garde une petite modulation naturelle pour ne
        // jamais produire une vitesse parfaitement constante.
        let span = (speeds.max() ?? 0) - (speeds.min() ?? 0)
        if span < 0.02 * max(averageSpeed, minimumSpeed) {
            var modulated = speeds
            for index in 0..<count where highs[index] > lows[index] {
                let direction = (index % 2 == 0) ? 1.015 : 0.985
                modulated[index] = max(minimumSpeed, min(highs[index], max(lows[index], speeds[index] * direction)))
            }
            if let newMin = modulated.min(), let newMax = modulated.max(), newMax - newMin > span + 0.0001 {
                speeds = modulated
                totalDuration = 0
                for index in 0..<count {
                    totalDuration += distances[index] / speeds[index]
                }
                averageSpeed = totalDuration > 0 ? totalDistance / totalDuration : 0
            }
        }
        return RouteSpeedPlan(
            segmentSpeeds: speeds,
            totalDuration: totalDuration,
            totalDistance: totalDistance,
            averageSpeed: averageSpeed,
            targetAverageSpeed: target,
            minimumSpeed: speeds.min() ?? 0,
            maximumSpeed: speeds.max() ?? 0
        )
    }

    private static func harmonicAverage(
        scale: Double,
        rawSpeeds: [Double],
        distances: [Double],
        lows: [Double],
        highs: [Double]
    ) -> Double {
        var totalDistance = 0.0
        var totalTime = 0.0
        for index in 0..<rawSpeeds.count {
            let scaled = rawSpeeds[index] * scale
            let speed = max(minimumSpeed, min(highs[index], max(lows[index], scaled)))
            totalDistance += distances[index]
            totalTime += distances[index] / speed
        }
        return totalTime > 0 ? totalDistance / totalTime : 0
    }

    /// Recherche par dichotomie du facteur d'échelle qui rapproche le plus la
    /// moyenne harmonique de la cible, en respectant les bornes par segment.
    private static func solveScale(
        rawSpeeds: [Double],
        distances: [Double],
        lows: [Double],
        highs: [Double],
        target: Double
    ) -> Double {
        let lowScale = 0.02
        let highScale = 50.0
        let slowest = harmonicAverage(scale: lowScale, rawSpeeds: rawSpeeds, distances: distances, lows: lows, highs: highs)
        let fastest = harmonicAverage(scale: highScale, rawSpeeds: rawSpeeds, distances: distances, lows: lows, highs: highs)
        if target <= slowest { return lowScale }
        if target >= fastest { return highScale }
        var low = lowScale
        var high = highScale
        for _ in 0..<44 {
            let mid = (low + high) / 2
            let average = harmonicAverage(scale: mid, rawSpeeds: rawSpeeds, distances: distances, lows: lows, highs: highs)
            if average < target {
                low = mid
            } else {
                high = mid
            }
        }
        return (low + high) / 2
    }
}
