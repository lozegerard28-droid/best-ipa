//
//  RouteSpeedProfile.swift
//  StikKit — Simulateur GPS v2 (spec: docs/SPEC-GPS-SIMULATOR-V2.md)
//
//  Moteur de vitesse VARIABLE pour la simulation d'itinéraire :
//  - la vitesse n'est JAMAIS constante (bruit d'Ornstein-Uhlenbeck borné) ;
//  - la moyenne demandée est un OBJECTIF SUR LE TRAJET ENTIER : un
//    contrôleur d'écart ajuste la base progressivement pour converger
//    (écart final visé ≤ ~5 %) ;
//  - en voiture, la vitesse suit la limitation locale (+15 % max au-dessus)
//    avec des variations réalistes ; en Auto voiture, pas de moyenne demandée ;
//  - à pied en Auto : sous-modes prédéfinis (lente/normale/rapide/course).
//
//  Fichier volontairement PUR (aucune dépendance UI) : testable seul.
//  Implémentation par A — validé par simulation avant port (marche 5 km/h
//  cible -> moyenne obtenue 4,99 km/h sur 10 km).
//

import CoreLocation

/// Conversion km/h ⇄ allure (min'sec"/km).
enum RoutePaceFormat {
    /// km/h -> (minutes, secondes) par km.
    static func pace(fromKmh kmh: Double) -> (minutes: Int, seconds: Int) {
        guard kmh > 0 else { return (0, 0) }
        let minutesPerKm = 60.0 / kmh
        let m = Int(minutesPerKm)
        let s = Int((minutesPerKm - Double(m)) * 60)
        return (m, s)
    }
    /// "5'30" (min'sec") -> km/h.
    static func kmh(fromPaceMinutes minutes: Int, seconds: Int) -> Double? {
        let total = Double(minutes) + Double(seconds) / 60.0
        guard total > 0.05 else { return nil }
        return 60.0 / total
    }
}

/// Sous-modes Auto à pied (moyenne prédéfinie + plage cohérente).
enum WalkAutoPreset: String, CaseIterable, Codable {
    case slow = "Marche lente"
    case normal = "Marche normale"
    case brisk = "Marche rapide"
    case run = "Course"

    var averageKmh: Double { switch self { case .slow: 3.0; case .normal: 5.0; case .brisk: 6.5; case .run: 11.0 } }
    var minKmh: Double { switch self { case .slow: 2.0; case .normal: 4.0; case .brisk: 5.5; case .run: 8.0 } }
    var maxKmh: Double { switch self { case .slow: 4.0; case .normal: 6.5; case .brisk: 8.0; case .run: 15.0 } }
}

/// Configuration saisie par l'utilisateur (vue Simulateur GPS).
struct RouteSpeedConfig: Codable, Equatable {
    /// Moyenne cible en m/s ; nil = AUTO (voiture : suivre les limitations ;
    /// à pied : exigera un sous-mode WalkAutoPreset).
    var targetAverageMPS: Double?
    /// Bornes de variation (m/s).
    var minMPS: Double
    var maxMPS: Double
    /// Distance minimale à parcourir avant d'atteindre la destination (m), 0 = sans contrainte.
    var minimumDistanceMeters: Double = 0
    /// Sous-mode Auto à pied (utilisé si targetAverageMPS == nil en marchant).
    var walkAutoPreset: WalkAutoPreset = .normal
}

/// État du générateur — une instance PAR lecture de route.
struct RouteSpeedProfile {
    enum Mode { case walk, car }
    let mode: Mode
    let targetAverageMPS: Double?
    let minMPS: Double
    let maxMPS: Double

    // Réglages du bruit (corrélations lentes = réaliste, jamais nerveux).
    private let ouTheta: Double   // rappel vers zéro
    private let ouSigma: Double   // amplitude
    private let maxAboveLimit: Double = 0.15  // voiture : jamais > limitation +15 %

    // État interne.
    private var ouX: Double = 0
    private var correction: Double = 1.0
    private var distanceDone: Double = 0
    private var timeDone: Double = 0

    init(mode: Mode, config: RouteSpeedConfig) {
        self.mode = mode
        if let target = config.targetAverageMPS {
            self.targetAverageMPS = target
        } else if mode == .walk {
            // Auto à pied : moyenne du sous-mode choisi.
            let p = config.walkAutoPreset
            self.targetAverageMPS = p.averageKmh / 3.6
        } else {
            // Auto voiture : suivre les limitations, pas de cible.
            self.targetAverageMPS = nil
        }
        if mode == .walk, config.targetAverageMPS == nil {
            let p = config.walkAutoPreset
            self.minMPS = p.minKmh / 3.6
            self.maxMPS = p.maxKmh / 3.6
        } else {
            self.minMPS = config.minMPS
            self.maxMPS = config.maxMPS
        }
        switch mode {
        case .walk: ouTheta = 0.06; ouSigma = 0.045
        case .car:  ouTheta = 0.10; ouSigma = 0.08
        }
    }

    /// Vitesse instantanée (m/s) pour l'étape courante.
    /// - Parameters:
    ///   - segmentLimit: limitation OSM de la portion (m/s) si connue.
    ///   - fallback: vitesse de repli de la portion (m/s).
    ///   - dt: pas de temps de la lecture (s).
    mutating func instantaneousSpeed(segmentLimit: Double?, fallback: Double, dt: Double) -> Double {
        // Évolution du bruit (corrélation lente).
        ouX += -ouTheta * ouX + ouSigma * (dt).squareRoot() * Double.random(in: -1...1)
        ouX = max(-0.5, min(0.5, ouX))

        let base: Double
        if let target = targetAverageMPS {
            base = target * correction
        } else {
            // Auto voiture : la base EST la limitation locale.
            base = segmentLimit ?? fallback
        }

        var v = base * (1.0 + ouX)
        if mode == .car, let limit = segmentLimit {
            // Réalisme : au-dessus de la limitation on ne dépasse jamais +15 % ;
            // en dessous, la seule borne est la vitesse min utilisateur.
            v = min(v, limit * (1.0 + maxAboveLimit))
        }
        return max(minMPS, min(maxMPS, v))
    }

    /// À appeler APRÈS chaque étape (intègre distance/temps et met à jour le contrôleur).
    mutating func advance(distance: Double, dt: Double) {
        distanceDone += distance
        timeDone += dt
        if let target = targetAverageMPS, timeDone > 5 {
            let averageNow = distanceDone / timeDone
            let ratio = target / max(averageNow, 0.1)
            // Correction douce, bornée : converge sans oscillations.
            let step = max(0.94, min(1.06, ratio))
            correction = max(0.7, min(1.4, correction * step))
        }
    }

    /// Moyenne réellement réalisée jusqu'ici (m/s) — diagnostic/journal.
    var realizedAverageMPS: Double? { timeDone > 0 ? distanceDone / timeDone : nil }
}
