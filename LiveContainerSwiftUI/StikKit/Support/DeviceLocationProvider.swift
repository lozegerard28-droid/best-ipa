//
//  DeviceLocationProvider.swift
//  Note's (StikKit)
//
//  Position réelle de l'appareil (GPS) : une seule demande ponctuelle, pour
//  centrer la carte de simulation GPS sur la position actuelle à l'ouverture.
//  Renvoie nil si l'autorisation est refusée ou si la position est indisponible.
//

import Foundation
import CoreLocation

final class DeviceLocationProvider: NSObject, CLLocationManagerDelegate {
    static let shared = DeviceLocationProvider()

    private let manager = CLLocationManager()
    private var completion: ((CLLocationCoordinate2D?) -> Void)?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    /// Demande la position ponctuelle de l'appareil. Le callback est toujours
    /// appelé sur le thread principal, avec nil en cas de refus/échec.
    func requestCurrentLocation(_ completion: @escaping (CLLocationCoordinate2D?) -> Void) {
        self.completion = completion
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            manager.requestLocation()
        case .denied, .restricted:
            finish(nil)
        @unknown default:
            finish(nil)
        }
    }

    private func finish(_ coordinate: CLLocationCoordinate2D?) {
        let callback = completion
        completion = nil
        manager.stopUpdatingLocation()
        DispatchQueue.main.async {
            callback?(coordinate)
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard completion != nil else { return }
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            manager.requestLocation()
        case .denied, .restricted:
            finish(nil)
        case .notDetermined:
            break
        @unknown default:
            finish(nil)
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard completion != nil else { return }
        finish(locations.last?.coordinate)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard completion != nil else { return }
        finish(nil)
    }
}
