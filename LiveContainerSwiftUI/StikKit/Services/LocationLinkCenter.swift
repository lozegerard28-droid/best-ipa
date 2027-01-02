//
//  LocationLinkCenter.swift
//  Note's (StikKit)
//
//  Surveille le chemin réseau (Wi-Fi / données cellulaires) et le VPN de
//  boucle locale, puis tente d'ouvrir la liaison DVT de localisation dès que
//  les conditions le permettent : Wi-Fi associé (même sans Internet), ou
//  aucun chemin cellulaire (données cellulaires coupées, mode avion).
//
//  Pourquoi : avec la 5G seule et sans mode avion, iOS refuse de CRÉER une
//  nouvelle liaison (le service d'appairage refuse les chemins cellulaires).
//  Une liaison déjà ouverte continue de fonctionner quand la 5G revient : il
//  suffit donc de l'ouvrir une fois dans de bonnes conditions au début.
//

import Combine
import Foundation
import Network

final class LocationLinkCenter: ObservableObject {
    static let shared = LocationLinkCenter()

    /// Le Wi-Fi est associé (même sans Internet).
    @Published private(set) var wifi = false
    /// Les données cellulaires sont actives.
    @Published private(set) var cellular = false
    /// Le VPN de boucle locale (utun) est monté.
    @Published private(set) var vpnActive = false
    /// La liaison DVT de localisation est ouverte.
    @Published private(set) var linkOpen = false
    /// Les tentatives automatiques d'ouverture sont actives.
    @Published private(set) var trying = false
    /// Une tentative d'ouverture est en cours en ce moment.
    @Published private(set) var isAttempting = false
    /// Dernier code d'erreur d'ouverture (voir LocationSimulationErrorText).
    @Published private(set) var lastFailureCode: Int32?

    private let monitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "com.notes.locationLink.monitor")
    private var monitorStarted = false
    private var retryTimer: DispatchSourceTimer?
    private var lastAttemptEnd = Date.distantPast
    private var attemptInFlight = false

    private init() {}

    /// Vrai si le téléphone n'a que les données cellulaires comme chemin.
    var isCellularOnly: Bool { cellular && !wifi }

    /// Vrai si iOS n'a pas de raison de refuser une nouvelle liaison.
    var canOpenNow: Bool { wifi || !cellular }

    /// Vrai si le VPN de boucle locale manque.
    var needsVPN: Bool { !vpnActive }

    /// Démarre la surveillance réseau (une seule fois par processus).
    func start() {
        guard !monitorStarted else {
            refreshVPN()
            return
        }
        monitorStarted = true
        monitor.pathUpdateHandler = { [weak self] path in
            let wifi = path.usesInterfaceType(.wifi)
            let cellular = path.usesInterfaceType(.cellular)
            DispatchQueue.main.async {
                guard let self else { return }
                if self.wifi != wifi { self.wifi = wifi }
                if self.cellular != cellular { self.cellular = cellular }
                self.refreshVPN()
                self.attemptIfPossible()
            }
        }
        monitor.start(queue: monitorQueue)
    }

    /// Relit l'état du VPN de boucle locale (interface utun active).
    func refreshVPN() {
        let active = ConnectionDiagnostics.loopbackVPNActive()
        if vpnActive != active {
            vpnActive = active
        }
        if active {
            attemptIfPossible()
        }
    }

    // MARK: État de la liaison (appelé par la couche FFI)

    func setLinkOpen(_ open: Bool) {
        runOnMain {
            if self.linkOpen != open {
                self.linkOpen = open
            }
            if open {
                self.lastFailureCode = nil
                self.stopTimer()
            } else if self.trying {
                self.startTimer()
            }
        }
    }

    // MARK: Tentatives automatiques

    /// Active les tentatives automatiques (assistant de liaison ouvert ou
    /// simulation active en attente de la liaison).
    func beginTrying() {
        runOnMain {
            self.trying = true
            self.refreshVPN()
            if !self.linkOpen {
                self.startTimer()
                self.attemptIfPossible()
            }
        }
    }

    func endTrying() {
        runOnMain {
            self.trying = false
            self.lastFailureCode = nil
            self.stopTimer()
        }
    }

    /// Bouton « Réessayer maintenant » de l'assistant.
    func retryNow() {
        runOnMain {
            self.refreshVPN()
            self.attempt()
        }
    }

    private func startTimer() {
        guard retryTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: monitorQueue)
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                self.refreshVPN()
                self.attemptIfPossible()
            }
        }
        timer.resume()
        retryTimer = timer
    }

    private func stopTimer() {
        retryTimer?.cancel()
        retryTimer = nil
    }

    private func attemptIfPossible() {
        guard trying, !linkOpen, !attemptInFlight else { return }
        guard canOpenNow, vpnActive else { return }
        // Laisse respirer entre deux échecs (VPN instable, service pas prêt).
        guard Date().timeIntervalSince(lastAttemptEnd) >= 1.5 else { return }
        attempt()
    }

    private func attempt() {
        guard !linkOpen, !attemptInFlight else { return }
        attemptInFlight = true
        isAttempting = true
        let deviceIP = DeviceConnectionContext.targetIPAddress
        let pairingFile = PairingFileStore.prepareURL().path
        LocationSimulationCommandQueue.shared.async { [weak self] in
            let code = prepare_location_link(deviceIP, pairingFile)
            DispatchQueue.main.async {
                guard let self else { return }
                self.attemptInFlight = false
                self.isAttempting = false
                self.lastAttemptEnd = Date()
                if code == 0 {
                    self.lastFailureCode = nil
                } else if !self.linkOpen {
                    self.lastFailureCode = code
                }
                self.refreshVPN()
            }
        }
    }

    private func runOnMain(_ block: @escaping () -> Void) {
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.async(execute: block)
        }
    }
}

/// Textes d'erreur des codes renvoyés par la couche FFI de localisation.
enum LocationSimulationErrorText {
    static func message(for code: Int32) -> String {
        switch code {
        case 1:
            return "L'adresse IP cible est invalide. Vérifie Réglages › Outils (adresse par défaut : 10.7.0.1)."
        case 2:
            return "Le fichier d'appairage est introuvable ou illisible. Réimporte-le dans Réglages › Outils."
        case 3:
            return "Impossible de créer la liaison avec l'appareil. En 5G seule, ouvre l'assistant de liaison (Wi-Fi, coupure des données 2 à 3 s ou mode avion bref). Sinon, vérifie que le VPN de boucle locale est actif."
        case 9:
            return "Impossible de joindre le service d'appairage de l'appareil. Vérifie le VPN de boucle locale, puis rouvre la liaison (Wi-Fi, coupure des données ou mode avion bref)."
        case 10:
            return "Le service de localisation simulée n'est pas disponible. Vérifie que l'image du développeur (DDI) est montée."
        case 11:
            return "L'appareil a refusé la position demandée."
        case 12:
            return "Impossible d'effacer la position simulée."
        case 13:
            return "La liaison a été interrompue et n'a pas pu être recréée. En 5G seule, rouvre-la avec l'assistant (Wi-Fi, coupure des données 2 à 3 s ou mode avion bref)."
        default:
            return "Erreur inconnue."
        }
    }
}
