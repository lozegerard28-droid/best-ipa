//
//  DeviceLocationProvider.swift
//  Note's (StikKit)
//
//  Position réelle de l'appareil (GPS) : une seule demande ponctuelle, pour
//  centrer la carte de simulation GPS sur la position actuelle à l'ouverture.
//  La position est demandée en précision exacte (l'app ne force plus la
//  précision réduite) et une mesure fraîche et suffisamment précise est
//  attendue : une position en cache, ancienne ou approximative, est ignorée.
//  Renvoie nil si l'autorisation est refusée ou si la position est indisponible.
//

import Foundation
import CoreLocation

final class DeviceLocationProvider: NSObject, CLLocationManagerDelegate {
    static let shared = DeviceLocationProvider()

    /// Clé du dictionnaire NSLocationTemporaryUsageDescriptionDictionary.
    private static let fullAccuracyPurposeKey = "GPSMapCentering"
    private static let requestTimeout: TimeInterval = 12
    private static let freshThreshold: TimeInterval = 10
    private static let goodAccuracy: CLLocationAccuracy = 50

    private let manager = CLLocationManager()
    private var completion: ((CLLocationCoordinate2D?) -> Void)?
    private var bestLocation: CLLocation?
    private var timeoutTimer: Timer?
    private var requestToken = 0
    private var didStartUpdates = false
    private var didRequestFullAccuracy = false

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = kCLDistanceFilterNone
    }

    /// État d'autorisation courant (à lire sur le thread principal).
    var authorizationStatus: CLAuthorizationStatus {
        manager.authorizationStatus
    }

    /// Demande la position ponctuelle de l'appareil. Le callback est toujours
    /// appelé sur le thread principal, avec nil en cas de refus/échec.
    /// `preferAlways` : demande « Toujours autoriser » (iOS 13+ accorde alors
    /// un accès Toujours provisoire, puis propose « Toujours autoriser » au
    /// premier usage en arrière-plan) au lieu de « quand l'app est active ».
    func requestCurrentLocation(preferAlways: Bool = false, _ completion: @escaping (CLLocationCoordinate2D?) -> Void) {
        let start: () -> Void = { [weak self] in
            guard let self else { return }
            self.resetRequest()
            self.completion = completion
            switch self.manager.authorizationStatus {
            case .notDetermined:
                if preferAlways {
                    self.manager.requestAlwaysAuthorization()
                } else {
                    self.manager.requestWhenInUseAuthorization()
                }
            case .authorizedAlways, .authorizedWhenInUse:
                self.requestFullAccuracyIfNeededAndStart()
            case .denied, .restricted:
                self.finish(nil)
            @unknown default:
                self.finish(nil)
            }
        }
        if Thread.isMainThread {
            start()
        } else {
            DispatchQueue.main.async(execute: start)
        }
    }

    private func resetRequest() {
        timeoutTimer?.invalidate()
        timeoutTimer = nil
        manager.stopUpdatingLocation()
        completion = nil
        bestLocation = nil
        didStartUpdates = false
        didRequestFullAccuracy = false
        requestToken += 1
    }

    /// Si l'utilisateur a accordé une position approximative (réglage « Position
    /// exacte » désactivé), demande une précision exacte temporaire (iOS 14+)
    /// puis démarre la mesure. En cas de refus, la mesure démarre quand même.
    private func requestFullAccuracyIfNeededAndStart() {
        guard completion != nil, !didStartUpdates else { return }
        if manager.accuracyAuthorization == .reducedAccuracy {
            guard !didRequestFullAccuracy else { return }
            didRequestFullAccuracy = true
            manager.requestTemporaryFullAccuracyAuthorization(withPurposeKey: Self.fullAccuracyPurposeKey) { [weak self] _ in
                DispatchQueue.main.async {
                    self?.startUpdates()
                }
            }
        } else {
            startUpdates()
        }
    }

    private func startUpdates() {
        guard completion != nil, !didStartUpdates else { return }
        didStartUpdates = true
        manager.startUpdatingLocation()
        let token = requestToken
        let timer = Timer(timeInterval: Self.requestTimeout, repeats: false) { [weak self] _ in
            guard let self, self.requestToken == token else { return }
            self.finish(self.bestLocation?.coordinate)
        }
        RunLoop.main.add(timer, forMode: .common)
        timeoutTimer = timer
    }

    private func finish(_ coordinate: CLLocationCoordinate2D?) {
        let callback = completion
        resetRequest()
        DispatchQueue.main.async {
            callback?(coordinate)
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard completion != nil else { return }
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            requestFullAccuracyIfNeededAndStart()
        case .denied, .restricted:
            finish(nil)
        case .notDetermined:
            break
        @unknown default:
            finish(nil)
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard completion != nil, didStartUpdates else { return }
        var best = bestLocation
        for location in locations {
            // Ignore les mesures invalides, en cache depuis trop longtemps
            // (déplacement précédent, position simulée) ou sans précision.
            guard location.horizontalAccuracy >= 0,
                  location.horizontalAccuracy.isFinite,
                  location.timestamp.timeIntervalSinceNow > -Self.freshThreshold else { continue }
            if best == nil || location.horizontalAccuracy < best!.horizontalAccuracy {
                best = location
            }
        }
        bestLocation = best
        if let best, best.horizontalAccuracy <= Self.goodAccuracy {
            finish(best.coordinate)
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard completion != nil else { return }
        if let clError = error as? CLError, clError.code == .locationUnknown {
            // Mesure pas encore disponible : CoreLocation continue d'essayer
            // jusqu'au délai maximal.
            return
        }
        finish(bestLocation?.coordinate)
    }
}
