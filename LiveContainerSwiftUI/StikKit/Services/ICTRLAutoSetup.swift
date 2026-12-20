//
//  ICTRLAutoSetup.swift
//  Note's (StikKit)
//
//  Installation et démarrage automatiques du moteur iCTRL (3.4.0).
//
//  Après l'installation de Note's, il ne reste qu'un geste imposé par iOS :
//  l'appui sur « Install » dans SideStore (le moteur est un runner XCUITest
//  qui doit être signé et installé comme une app à part ; Note's ne peut ni
//  le signer ni l'installer lui-même). Tout le reste est enchaîné ici :
//  1) au premier lancement, si le runner n'est pas installé, Note's ouvre
//     SideStore tout seul sur l'IPA embarquée (GET /ictrl/runner.ipa) ;
//  2) au retour dans Note's, quand le runner est installé : Note's prépare la
//     DDI par le tunnel StikKit (LocalDevVPN + fichier d'appairage), démarre
//     le moteur (ictrl://start) dès que la DDI est montée, puis lance
//     l'association (POST /pair — « Autoriser » dans la notification iCTRL).
//  Les boutons de « Contrôle à distance » restent disponibles pour agir à la
//  main (SideStore refusé ou plein, DDI non montée, moteur à relancer…).
//

import Combine
import Foundation
import UIKit

final class ICTRLAutoSetup {
    static let shared = ICTRLAutoSetup()

    /// 3.5.0 (SP-1) : le moteur iCTRL est dans Note's lui-même (ICTRLRunnerMode).
    /// L'installation automatique d'un runner séparé (SideStore) n'est plus
    /// lancée ; le code historique reste compilé (gardes CI) mais inactif.
    static let engineLivesInNotes = true

    /// Mémorisé : Note's a déjà ouvert SideStore tout seul pour installer le moteur.
    private static let offeredInstallKey = "notes.ictrl.autoSetup.offeredInstall"

    private let workQueue = DispatchQueue(label: "com.notes.ictrl.autosetup", qos: .userInitiated)
    private var observers: [NSObjectProtocol] = []
    private var cancellables = Set<AnyCancellable>()
    private var activated = false
    private var autoInstallPending = false
    private var probing = false
    /// Moteur lancé automatiquement pendant cette exécution de Note's (pas de
    /// boucle si le runner se referme tout de suite : .xctest non signé, DDI…).
    private var autoStartedRunner = false
    /// Association demandée automatiquement pendant cette exécution.
    private var autoPaired = false
    /// Montage de la DDI demandé automatiquement pendant cette exécution.
    private var autoMountRequested = false
    private var autoPairingInFlight = false
    private var probeRetries = 0
    private var startFailureNoted = false
    private var tunnelErrorNoted = false
    private var autoMessage = ""

    private init() {}

    /// Appelé au lancement de Note's (AppDelegate), comme SurvieCoordinator.activate().
    func activate() {
        if Thread.isMainThread {
            activateOnMain()
        } else {
            DispatchQueue.main.async { [weak self] in self?.activateOnMain() }
        }
    }

    private func activateOnMain() {
        guard !activated else { return }
        activated = true
        if Self.engineLivesInNotes {
            // SP-1 (3.5.0) : plus d'ouverture de SideStore ni de runner séparé.
            return
        }

        // Chaque activation (lancement, retour de SideStore, retour du runner
        // par notes://ictrl…) relance l'aiguillage.
        observers.append(NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.tick()
        })

        // La DDI vient d'être montée : le moteur peut démarrer. On lit l'état
        // après la notification (objectWillChange précède la mise à jour).
        MountingProgress.shared.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.ddiMayHaveMounted() }
            }
            .store(in: &cancellables)

        // Tunnel en échec : message clair au lieu d'une alerte surgissante.
        TunnelManager.shared.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.tunnelStateChanged() }
            }
            .store(in: &cancellables)

        // Association terminée (réussie ou en erreur) : on efface notre message
        // temporaire s'il est encore affiché.
        ICTRLEngine.shared.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.pairingStateChanged() }
            }
            .store(in: &cancellables)

        tick()
    }

    // MARK: - Aiguillage

    /// Appelé à chaque activation de Note's (lancement, retour de SideStore,
    /// retour du runner par notes://ictrl…).
    private func tick() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.tick() }
            return
        }
        let engine = ICTRLEngine.shared
        guard engine.runnerInstalled() else {
            offerAutoInstallIfNeeded()
            return
        }
        probeInBackground()
    }

    // MARK: - 1) Installation automatique du moteur (SideStore)

    private func offerAutoInstallIfNeeded() {
        guard !autoInstallPending else { return }
        guard !UserDefaults.standard.bool(forKey: Self.offeredInstallKey) else { return }
        let engine = ICTRLEngine.shared
        guard engine.runnerIPAURL() != nil, engine.installerScheme() != nil else { return }
        // On n'ouvre SideStore que quand Note's est réellement au premier plan.
        guard UIApplication.shared.applicationState == .active else { return }

        autoInstallPending = true
        setAutoMessage("Installation automatique du moteur iCTRL (inclus dans Note's) : SideStore va s'ouvrir. Appuie sur « Install » — iOS impose que le moteur soit une petite app signée à part, Note's ne peut pas l'installer lui-même.")

        // Le serveur local doit écouter pour servir l'IPA embarquée à SideStore.
        AutomationServer.shared.start { [weak self] ok in
            guard let self else { return }
            guard ok else {
                self.autoInstallPending = false
                self.setAutoMessage("Le serveur local n'a pas pu démarrer : \(AutomationServer.shared.lastError ?? "port indisponible"). Le moteur sera proposé au prochain lancement.")
                return
            }
            // Petit délai : l'écran de Note's a le temps de s'afficher avant
            // le passage dans SideStore.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.openSideStoreForEngine()
            }
        }
    }

    private func openSideStoreForEngine() {
        autoInstallPending = false
        guard !UserDefaults.standard.bool(forKey: Self.offeredInstallKey) else { return }
        guard UIApplication.shared.applicationState == .active else { return }
        let engine = ICTRLEngine.shared
        guard !engine.runnerInstalled(), engine.runnerIPAURL() != nil else { return }
        guard engine.installerScheme() != nil else { return }
        // Le drapeau est posé avant l'ouverture : si SideStore est annulé ou
        // échoue, Note's ne rouvrira pas SideStore tout seul en boucle (les
        // boutons de « Contrôle à distance » restent là pour recommencer).
        UserDefaults.standard.set(true, forKey: Self.offeredInstallKey)
        if !engine.beginInstall(serverPort: AutomationServer.shared.port) {
            UserDefaults.standard.removeObject(forKey: Self.offeredInstallKey)
        }
    }

    // MARK: - 2) Découverte, DDI, démarrage et association automatiques

    private func probeInBackground() {
        guard !probing else { return }
        probing = true
        workQueue.async { [weak self] in
            let found = ICTRLEngine.shared.probe() != nil
            DispatchQueue.main.async {
                guard let self else { return }
                self.probing = false
                if found {
                    self.probeRetries = 0
                    self.autoPairIfNeeded()
                } else {
                    self.handleRunnerNotFound()
                }
            }
        }
    }

    private func handleRunnerNotFound() {
        let engine = ICTRLEngine.shared
        guard engine.runnerInstalled() else { return }

        if MountingProgress.shared.coolisMounted {
            if !autoStartedRunner {
                autoStartRunnerIfNeeded()
            } else if probeRetries < 4 {
                // Le runner vient d'être lancé : on lui laisse quelques secondes
                // pour ouvrir son serveur sur 127.0.0.1:8200.
                probeRetries += 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                    guard let self, !self.probing else { return }
                    self.probeInBackground()
                }
            } else if !startFailureNoted {
                startFailureNoted = true
                setAutoMessage("Le moteur iCTRL ne répond pas encore : vérifie que la DDI est montée (LocalDevVPN connecté et fichier d'appairage importé dans Note's), puis appuie sur « Démarrer le moteur » ou « Chercher ».")
            }
            return
        }

        guard !autoMountRequested else { return }
        autoMountRequested = true
        setAutoMessage("Moteur iCTRL installé : Note's prépare la DDI et le démarre automatiquement…")
        if TunnelManager.shared.isConnected {
            MountingProgress.shared.pubMount()
        } else {
            // Mode silencieux : l'écran « Contrôle à distance » affiche l'état
            // du tunnel et de la DDI, et un message clair en cas d'échec.
            TunnelManager.shared.start(showErrorUI: false)
        }
    }

    /// Appelé quand MountingProgress change (montage de la DDI terminé ou
    /// tunnel connecté/déconnecté).
    private func ddiMayHaveMounted() {
        guard MountingProgress.shared.coolisMounted else { return }
        let engine = ICTRLEngine.shared
        guard engine.runnerInstalled(), engine.runner == nil, !autoStartedRunner else { return }
        autoStartRunnerIfNeeded()
    }

    private func autoStartRunnerIfNeeded() {
        guard !autoStartedRunner else { return }
        guard MountingProgress.shared.coolisMounted else { return }
        let engine = ICTRLEngine.shared
        guard engine.runnerInstalled() else { return }
        autoStartedRunner = true
        probeRetries = 0
        if engine.openRunner() {
            setAutoMessage("Démarrage automatique du moteur iCTRL… Note's revient ici dès qu'il est prêt.")
        } else {
            autoStartedRunner = false
            startFailureNoted = true
            setAutoMessage("Le moteur iCTRL n'a pas pu être ouvert : réinstalle-le avec « Installer le moteur iCTRL ».")
        }
    }

    private func tunnelStateChanged() {
        guard autoMountRequested, !autoStartedRunner, !tunnelErrorNoted else { return }
        let tunnel = TunnelManager.shared
        guard !tunnel.isConnected, !tunnel.isStarting, !MountingProgress.shared.coolisMounted else { return }
        guard let error = tunnel.lastError else { return }
        tunnelErrorNoted = true
        setAutoMessage("Tunnel impossible (\(error.localizedDescription)) : connecte LocalDevVPN et importe le fichier d'appairage dans Note's, puis appuie sur « Monter la DDI ».")
    }

    private func autoPairIfNeeded() {
        let engine = ICTRLEngine.shared
        guard engine.runner != nil, !engine.isPaired, !engine.isPairing, !autoPaired else { return }
        autoPaired = true
        autoPairingInFlight = true
        engine.beginPairing(clientName: "Note's")
        setAutoMessage("Moteur iCTRL trouvé : association automatique en cours — sur l'iPhone, tire la notification iCTRL et appuie sur « Autoriser ».")
    }

    private func pairingStateChanged() {
        guard autoPairingInFlight else { return }
        let engine = ICTRLEngine.shared
        guard !engine.isPairing else { return }
        autoPairingInFlight = false
        if !autoMessage.isEmpty, engine.installMessage == autoMessage {
            autoMessage = ""
            engine.setInstallMessage("")
        }
    }

    // MARK: - Messages (affichés dans l'écran et /remote)

    private func setAutoMessage(_ message: String) {
        autoMessage = message
        ICTRLEngine.shared.setInstallMessage(message)
    }
}
