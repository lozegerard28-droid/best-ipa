//
//  ICTRLRunnerMode.swift
//  Note's (StikKit)
//
//  SP-1 (3.5.0, build d'essai sans publication) : « iCTRL EST Note's » —
//  une seule installation. Note's héberge lui-même le moteur iCTRL.
//
//  Principe : une app ordinaire peut ouvrir elle-même la session XCTest
//  auprès de testmanagerd (XCTRunnerDaemonSession + enableAutomationMode) ;
//  elle charge ensuite le module de test officiel iCTRL embarqué dans
//  PlugIns/iCTRLUITests.xctest (NSBundle) et exécute sa suite XCTest
//  (testStartServer) dans SON processus. Le serveur 127.0.0.1:8200 appartient
//  alors à Note's : aucun runner séparé, aucun ictrl://start, aucun SideStore.
//  (Démarche « session XCTest dans son propre processus » documentée et
//  mesurée sur iPhone par le projet Poki, ESP-152 ; le chargement d'un
//  .xctest par NSBundle + XCTestSuite est celui du TestRunner d'Apple.)
//
//  Étapes, chacune journalisée dans Console › App et dans l'écran :
//   1. sonde minimale : ouvre 127.0.0.1:8200 dans Note's, répond, referme ;
//   2. frameworks développeur de la DDI (/System/Developer/...) ;
//   3. session XCTest (testmanagerd) : promesse partagée ou connexion propre ;
//   4. Automation Mode (iOS demande le code / affiche « Automation Running ») ;
//   5. chargement du .xctest officiel + XCTestSuite testSuiteForBundlePath: ;
//   6. testStartServer sur le thread principal + sonde GET /whoami sur :8200,
//      puis association automatique (notification iCTRL → « Autoriser »).
//

import Combine
import Darwin
import Foundation
import Network
import ObjectiveC
import UIKit

/// Boîte protégée pour le résultat asynchrone de sessionWithConnection:completion:.
private final class ICTRLSessionBox {
    let lock = NSLock()
    var session: AnyObject?
    var error: NSError?
}

final class ICTRLRunnerMode: ObservableObject {
    static let shared = ICTRLRunnerMode()

    enum Phase: String {
        case idle
        case waitingDDI
        case preparing
        case session
        case automation
        case loading
        case starting
        case running
        case failed

        var title: String {
            switch self {
            case .idle: return "Arrêté"
            case .waitingDDI: return "DDI non montée — préparation…"
            case .preparing: return "Préparation…"
            case .session: return "Ouverture de la session XCTest…"
            case .automation: return "Autorisation iOS (code / Automation)…"
            case .loading: return "Chargement du module iCTRL…"
            case .starting: return "Démarrage de testStartServer…"
            case .running: return "Moteur iCTRL démarré (127.0.0.1:8200)"
            case .failed: return "Échec — lis le diagnostic"
            }
        }
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var lines: [String] = []
    @Published private(set) var port8200OK = false
    @Published private(set) var sessionID = ""

    var isStarting: Bool {
        switch phase {
        case .waitingDDI, .preparing, .session, .automation, .loading, .starting: return true
        default: return false
        }
    }

    var pidText: String { String(getpid()) }

    /// Texte complet du diagnostic (en-tête + toutes les lignes conservées),
    /// prêt à copier ou exporter.
    var diagnosticText: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        var header = "Note's — diagnostic du mode runner (SP-1)\n"
        header += "Note's \(version) (\(build)) · iOS \(UIDevice.current.systemVersion) · PID \(getpid())\n"
        header += "Bundle : \(Bundle.main.bundleIdentifier ?? "inconnu")\n"
        header += "État : \(phase.title) · port 8200 : \(port8200OK ? "répond" : "en attente")"
        if !sessionID.isEmpty { header += " · session \(sessionID)" }
        return header + "\n\n" + lines.joined(separator: "\n")
    }

    private let workQueue = DispatchQueue(label: "com.notes.ictrl.spike.runner", qos: .userInitiated)
    private let probeQueue = DispatchQueue(label: "com.notes.ictrl.spike.probe", qos: .utility)
    private var probeTimer: DispatchSourceTimer?
    private var probeAttempts = 0
    private var busy = false
    private var mountRetries = 0
    /// Session XCTRunnerDaemonSession retenue pour la vie du processus.
    private var daemonSession: AnyObject?
    private var openedWithOwnConnection = false

    private init() {}

    // MARK: - Point d'entrée (bouton « Démarrer le mode runner (SP-1) »)

    func start() {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in self?.start() }
            return
        }
        if busy {
            log("Mode runner : déjà en cours (phase \(phase.rawValue)).")
            return
        }
        if phase == .running && port8200OK {
            log("Mode runner : déjà démarré dans ce processus (PID \(getpid())) — le port 8200 répond.")
            return
        }
        guard MountingProgress.shared.coolisMounted else {
            busy = true
            mountRetries = 0
            phase = .waitingDDI
            port8200OK = false
            lines.removeAll()
            log("notes.ictrl.spike.runnerMode : démarrage demandé (build SP-1).")
            log("DDI non montée : préparation du tunnel et montage demandés, puis relance automatique.")
            _ = ICTRLEngine.shared.prepareDDI()
            waitForDDI()
            return
        }
        begin()
    }

    private func waitForDDI() {
        mountRetries += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
            guard let self else { return }
            if MountingProgress.shared.coolisMounted {
                self.mountRetries = 0
                self.begin()
            } else if self.mountRetries < 20 {
                if self.mountRetries == 4 {
                    self.log("DDI toujours non montée — connecte LocalDevVPN et importe le fichier d'appairage dans Note's si besoin.")
                }
                self.waitForDDI()
            } else {
                self.mountRetries = 0
                self.busy = false
                self.phase = .failed
                self.log("DDI non montée après 60 s : le montage n'a pas abouti. Appuie sur « Monter la DDI » puis réessaie.", error: true)
            }
        }
    }

    private func begin() {
        busy = true
        phase = .preparing
        port8200OK = false
        probeAttempts = 0
        lines.removeAll()

        let pid = getpid()
        let bundleID = Bundle.main.bundleIdentifier ?? "inconnu"
        let xctestPath = Bundle.main.bundlePath + "/PlugIns/iCTRLUITests.xctest"
        let xctestExecutable = xctestPath + "/iCTRLUITests"
        sessionID = UUID().uuidString

        log("notes.ictrl.spike.runnerMode : lanceur = Note's lui-même (aucun autre processus).")
        log("processus hôte : \(bundleID) · PID \(pid) · session id \(sessionID)")

        guard FileManager.default.fileExists(atPath: xctestExecutable) else {
            fail("module iCTRL absent du bundle : \(xctestPath) introuvable (build non empaquetée avec le module).")
            return
        }
        let attributes = try? FileManager.default.attributesOfItem(atPath: xctestExecutable)
        let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        let plist = NSDictionary(contentsOfFile: xctestPath + "/Info.plist")
        let xtBundleID = (plist?["CFBundleIdentifier"] as? String) ?? "inconnu"
        log("module embarqué : PlugIns/iCTRLUITests.xctest · bundle id \(xtBundleID) · binaire \(size) octets")
        if xtBundleID != bundleID {
            if bundleID.hasPrefix(xtBundleID + ".") {
                let suffix = String(bundleID.dropFirst(xtBundleID.count))
                log("bundle id du .xctest = base de Note's (\(xtBundleID)) ; SideStore a ajouté le suffixe \(suffix) à l'installation — normal.")
            } else {
                log("attention : bundle id du .xctest (\(xtBundleID)) ≠ bundle id de Note's (\(bundleID)) — SideStore peut refuser de le signer.", error: true)
            }
        } else {
            log("bundle id du .xctest aligné sur Note's (\(bundleID)) : OK")
        }

        workQueue.async { [weak self] in
            self?.prepareAndRun(xctestPath: xctestPath, bundleID: bundleID, pid: pid)
        }
    }

    private func fail(_ message: String) {
        DispatchQueue.main.async {
            self.phase = .failed
            self.busy = false
        }
        log(message, error: true)
    }

    // MARK: - Déroulé (fil de travail : jamais le thread principal)

    private func prepareAndRun(xctestPath: String, bundleID: String, pid: Int32) {
        // 1) Sonde minimale : ouvre 127.0.0.1:8200 dans CE processus puis referme.
        let minimal = runMinimalProbe()
        log(minimal)

        // 2) Frameworks développeur (DDI montée).
        let frameworksOK = loadDeveloperFrameworks()
        let hasSessionClass = NSClassFromString("XCTRunnerDaemonSession") != nil
        let hasSuiteClass = NSClassFromString("XCTestSuite") != nil
        guard frameworksOK, hasSessionClass, hasSuiteClass else {
            fail("frameworks développeur incomplets (XCTRunnerDaemonSession=\(hasSessionClass), XCTestSuite=\(hasSuiteClass)) — DDI montée ? Voir les lignes « framework » ci-dessus.")
            return
        }

        // 3) Session XCTest auprès de testmanagerd.
        DispatchQueue.main.async { self.phase = .session }
        log("ouverture de la session XCTest (testmanagerd, session id \(self.sessionID))…")
        let sessionStart = Date()
        guard let session = openDaemonSession() else {
            fail("session XCTest impossible : testmanagerd n'a pas ouvert de session (voir les erreurs ci-dessus).")
            return
        }
        daemonSession = session
        let openSeconds = String(format: "%.2f", Date().timeIntervalSince(sessionStart))
        let how = openedWithOwnConnection ? "connexion propre (sessionWithConnection:)" : "promesse partagée (sharedSessionPromise)"
        log("session XCTest ouverte en \(openSeconds) s — \(how)")

        // 4) Automation Mode (bloque jusqu'au code / à l'écran iOS).
        guard let supports = callBool(session, "supportsAutomationMode"), supports else {
            fail("cette version d'iOS ne propose pas enableAutomationModeWithError: sur XCTRunnerDaemonSession.")
            return
        }
        DispatchQueue.main.async { self.phase = .automation }
        log("demande du mode Automation — iOS peut demander le code de l'iPhone (une seule fois par démarrage)…")
        let automationStart = Date()
        let (enabled, automationError) = enableAutomation(session)
        let automationSeconds = String(format: "%.2f", Date().timeIntervalSince(automationStart))
        guard enabled else {
            let detail = automationError.map { "\($0.domain) \($0.code) : \($0.localizedDescription)" } ?? "aucune erreur retournée"
            fail("automation activée : NON (\(detail)) après \(automationSeconds) s.")
            return
        }
        log("automation activée en \(automationSeconds) s — touchers et arbre d'accessibilité passent par testmanagerd.")

        // 5) Chargement du module iCTRL officiel.
        DispatchQueue.main.async { self.phase = .loading }
        log("chargement du module iCTRL officiel : \(xctestPath)…")
        guard let bundle = Bundle(path: xctestPath) else {
            fail("Bundle(path:) a refusé \(xctestPath).")
            return
        }
        var loadError: NSError?
        guard callBoolError(bundle, "loadAndReturnError:", &loadError) else {
            let detail = loadError.map { "\($0.domain) \($0.code) : \($0.localizedDescription)" } ?? "NSBundle loadAndReturnError: a échoué"
            fail("chargement du .xctest impossible : \(detail)")
            return
        }
        log("xctest chargé (NSBundle) : \(bundle.bundleIdentifier ?? bundleID)")

        guard let suite = makeTestSuite(bundlePath: xctestPath) else {
            fail("XCTestSuite testSuiteForBundlePath: n'a pas pu créer de suite pour \(xctestPath).")
            return
        }
        log("suite XCTest créée : \(suiteDescription(suite))")

        // 6) Sonde :8200 puis testStartServer sur le thread principal.
        startPortProbe()
        DispatchQueue.main.async { self.phase = .starting }
        log("démarrage du test iCTRL « testStartServer » dans le processus de Note's (PID \(pid), thread principal)…")
        DispatchQueue.main.async { [weak self] in
            self?.runSuite(suite)
        }
    }

    /// Exécute la suite XCTest. Le test iCTRL ne rend jamais la main (boucle
    /// distante) : le thread principal reste dans le run loop et sert l'UI.
    private func runSuite(_ suite: AnyObject) {
        for name in ["run", "runTest", "performTestRun"] {
            let sel = NSSelectorFromString(name)
            guard let cls = object_getClass(suite), let method = class_getInstanceMethod(cls, sel) else { continue }
            let imp = method_getImplementation(method)
            typealias Fn = @convention(c) (AnyObject, Selector) -> Void
            log("testStartServer : appel de XCTest « \(name) » (le test ne rend jamais la main : serveur 8200).")
            unsafeBitCast(imp, to: Fn.self)(suite, sel)
            log("testStartServer : « \(name) » a rendu la main (serveur arrêté).")
            return
        }
        fail("aucun sélecteur d'exécution XCTest trouvé (run / runTest / performTestRun) sur la suite.")
    }

    // MARK: - 1) Sonde minimale : 127.0.0.1:8200 dans Note's

    private func runMinimalProbe() -> String {
        guard let port = NWEndpoint.Port(rawValue: 8200) else { return "sonde minimale : port 8200 invalide" }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: NWEndpoint.Host("127.0.0.1"), port: port)
        let queue = DispatchQueue(label: "com.notes.ictrl.spike.minimal")
        let semaphore = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var outcome = "sonde minimale : délai dépassé (port 8200 déjà utilisé ?)"
        let listener: NWListener
        do {
            listener = try NWListener(using: parameters)
        } catch {
            return "sonde minimale : écouteur impossible (\(error.localizedDescription))"
        }
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready:
                lock.lock()
                outcome = "sonde minimale : OK — 127.0.0.1:8200 ouvert par Note's"
                lock.unlock()
                semaphore.signal()
            case .failed(let error):
                lock.lock()
                outcome = "sonde minimale : échec (\(error.localizedDescription)) — port 8200 déjà pris par un autre processus ?"
                lock.unlock()
                semaphore.signal()
            case .cancelled:
                break
            default:
                break
            }
        }
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { _, _, _, _ in
                let body = "{\"probe\":\"notes-runner-mode\",\"pid\":\(getpid()),\"ok\":true}"
                let response = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        listener.start(queue: queue)
        _ = semaphore.wait(timeout: .now() + 3.0)
        lock.lock()
        let result = outcome
        lock.unlock()
        if result.contains("OK") {
            if let reply = httpGet("http://127.0.0.1:8200/probe", timeout: 2.0) {
                log("sonde minimale : GET http://127.0.0.1:8200/probe → HTTP \(reply.0) · \(reply.1.prefix(160))")
            } else {
                log("sonde minimale : écoute ouverte mais GET /probe n'a pas répondu.", error: true)
            }
        }
        listener.cancel()
        Thread.sleep(forTimeInterval: 0.5)
        return result
    }

    // MARK: - 2) Frameworks développeur (DDI)

    private func loadDeveloperFrameworks() -> Bool {
        let fm = FileManager.default
        let root: String
        if fm.fileExists(atPath: "/System/Developer/Library/Frameworks/XCTest.framework/XCTest") {
            root = "/System/Developer"
        } else if fm.fileExists(atPath: "/Developer/Library/Frameworks/XCTest.framework/XCTest") {
            root = "/Developer"
        } else {
            log("frameworks : ni /System/Developer ni /Developer sur ce système (DDI non montée ?)", error: true)
            return false
        }
        log("frameworks : racine DDI \(root)")
        let relatives = [
            "Library/PrivateFrameworks/XCTestSupport.framework/XCTestSupport",
            "usr/lib/lib_TestingInterop.dylib",
            "Library/PrivateFrameworks/XCTestCore.framework/XCTestCore",
            "usr/lib/libXCTestSwiftSupport.dylib",
            "Library/PrivateFrameworks/libXCTestSwiftSupport.dylib",
            "Library/Frameworks/XCTest.framework/XCTest",
            "Library/PrivateFrameworks/XCTAutomationSupport.framework/XCTAutomationSupport",
            "Library/PrivateFrameworks/XCAutomationSupport.framework/XCAutomationSupport",
            "Library/Frameworks/XCUIAutomation.framework/XCUIAutomation",
        ]
        var failures = 0
        for relative in relatives {
            let path = root + "/" + relative
            guard fm.fileExists(atPath: path) else {
                if relative.contains("libXCTestSwiftSupport") {
                    continue
                }
                log("framework absent : \(path)")
                continue
            }
            if dlopen(path, RTLD_NOW | RTLD_GLOBAL) != nil {
                log("framework chargé : \(relative)")
            } else {
                let reason = dlerror().map { String(cString: $0) } ?? "dlopen a échoué"
                failures += 1
                log("framework en échec : \(relative) — \(reason)", error: true)
            }
        }
        let sessionClass = NSClassFromString("XCTRunnerDaemonSession") != nil
        let suiteClass = NSClassFromString("XCTestSuite") != nil
        log("frameworks : \(failures) échec(s) · XCTRunnerDaemonSession=\(sessionClass) · XCTestSuite=\(suiteClass)")
        return sessionClass && suiteClass
    }

    // MARK: - 3) Session XCTest (testmanagerd)

    private func openDaemonSession() -> AnyObject? {
        guard let cls = NSClassFromString("XCTRunnerDaemonSession") else {
            log("XCTRunnerDaemonSession absent.", error: true)
            return nil
        }
        openedWithOwnConnection = false

        // Voie normale : la promesse partagée d'XCTest (initie la session du processus).
        if let imp = classIMP(cls, "sharedSessionPromiseAndImplicitlyInitiateSession:") {
            let sel = NSSelectorFromString("sharedSessionPromiseAndImplicitlyInitiateSession:")
            typealias Fn = @convention(c) (AnyObject, Selector, Bool) -> Unmanaged<AnyObject>?
            if let promise = unsafeBitCast(imp, to: Fn.self)(cls as AnyObject, sel, true)?.takeUnretainedValue() {
                var fulfilled = false
                for _ in 0..<30 {
                    if callBool(promise, "promiseFulfilled") == true {
                        fulfilled = true
                        break
                    }
                    Thread.sleep(forTimeInterval: 0.1)
                }
                if fulfilled {
                    if let error = callObject(promise, "error") as? NSError {
                        log("promesse de session en erreur : \(error.domain) \(error.code) : \(error.localizedDescription)", error: true)
                    } else if let value = callObject(promise, "value") {
                        return value
                    }
                } else {
                    log("promesse de session non tenue après 3 s — ouverture d'une session propre.")
                }
            }
        } else {
            log("sélecteur sharedSessionPromiseAndImplicitlyInitiateSession: absent.")
        }

        // Repli : session propre sur une nouvelle connexion (comme XCTest).
        guard let connection = callClassObject(cls, "connectionForInitiatingSharedSession") else {
            log("connectionForInitiatingSharedSession indisponible.", error: true)
            return nil
        }
        guard let sessionIMP = classIMP(cls, "sessionWithConnection:completion:") else {
            log("sélecteur sessionWithConnection:completion: absent.", error: true)
            return nil
        }
        let sel = NSSelectorFromString("sessionWithConnection:completion:")
        typealias Completion = @convention(block) (AnyObject?, NSError?) -> Void
        typealias Fn = @convention(c) (AnyObject, Selector, AnyObject, Completion) -> Void
        let box = ICTRLSessionBox()
        let semaphore = DispatchSemaphore(value: 0)
        unsafeBitCast(sessionIMP, to: Fn.self)(cls as AnyObject, sel, connection, { session, error in
            box.lock.lock()
            box.session = session
            box.error = error
            box.lock.unlock()
            semaphore.signal()
        })
        if semaphore.wait(timeout: .now() + 6.0) == .timedOut {
            log("session propre : délai dépassé (6 s).", error: true)
            return nil
        }
        box.lock.lock()
        let opened = box.session
        let failure = box.error
        box.lock.unlock()
        if let opened {
            openedWithOwnConnection = true
            installSharedSessionOverride(cls, session: opened)
            log("session propre ouverte (sessionWithConnection:) ; +sharedSession pointe dessus.")
            return opened
        }
        if let failure {
            log("session propre en erreur : \(failure.domain) \(failure.code) : \(failure.localizedDescription)", error: true)
        }
        return nil
    }

    /// Après une session propre, XCUIDevice/XCUIApplication doivent trouver
    /// cette session via +[XCTRunnerDaemonSession sharedSession].
    private func installSharedSessionOverride(_ cls: AnyClass, session: AnyObject) {
        let sel = NSSelectorFromString("sharedSession")
        guard let method = class_getClassMethod(cls, sel) else {
            log("surcharge de +sharedSession impossible (sélecteur absent).")
            return
        }
        let block: @convention(block) (AnyObject) -> Unmanaged<AnyObject>? = { _ in
            Unmanaged.passUnretained(session)
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }

    private func enableAutomation(_ session: AnyObject) -> (Bool, NSError?) {
        let sel = NSSelectorFromString("enableAutomationModeWithError:")
        guard let imp = instanceIMP(session, "enableAutomationModeWithError:") else { return (false, nil) }
        typealias Fn = @convention(c) (AnyObject, Selector, AutoreleasingUnsafeMutablePointer<NSError?>?) -> Bool
        var error: NSError?
        let ok = unsafeBitCast(imp, to: Fn.self)(session, sel, &error)
        return (ok, error)
    }

    // MARK: - 5) Suite XCTest du module iCTRL

    private func makeTestSuite(bundlePath: String) -> AnyObject? {
        guard let cls = NSClassFromString("XCTestSuite") else { return nil }
        let path = bundlePath as NSString
        if let imp = classIMP(cls, "testSuiteForBundlePath:") {
            let sel = NSSelectorFromString("testSuiteForBundlePath:")
            typealias Fn = @convention(c) (AnyObject, Selector, NSString) -> Unmanaged<AnyObject>?
            if let suite = unsafeBitCast(imp, to: Fn.self)(cls as AnyObject, sel, path)?.takeUnretainedValue() {
                return suite
            }
        }
        if let imp = classIMP(cls, "testSuiteForBundle:") {
            let sel = NSSelectorFromString("testSuiteForBundle:")
            typealias Fn = @convention(c) (AnyObject, Selector, NSString) -> Unmanaged<AnyObject>?
            if let suite = unsafeBitCast(imp, to: Fn.self)(cls as AnyObject, sel, path)?.takeUnretainedValue() {
                return suite
            }
        }
        return nil
    }

    private func suiteDescription(_ suite: AnyObject) -> String {
        let name = (callObject(suite, "name") as? String) ?? "sans nom"
        let tests = (callObject(suite, "tests") as? [AnyObject]) ?? []
        var detail = "« \(name) » · \(tests.count) test(s)"
        let names = tests.compactMap { callObject($0, "name") as? String }.prefix(4)
        if !names.isEmpty {
            detail += " : " + names.joined(separator: ", ")
        }
        return detail
    }

    // MARK: - 6) Sonde :8200 et association automatique

    private func startPortProbe() {
        probeQueue.async { [weak self] in
            guard let self else { return }
            self.probeTimer?.cancel()
            let timer = DispatchSource.makeTimerSource(queue: self.probeQueue)
            timer.schedule(deadline: .now() + 2.0, repeating: 2.0)
            timer.setEventHandler { [weak self] in self?.probeOnce() }
            self.probeTimer = timer
            timer.resume()
        }
    }

    private func probeOnce() {
        probeAttempts += 1
        let result = httpGet("http://127.0.0.1:8200/whoami", timeout: 2.0)
        if let reply = result, reply.0 == 200 {
            let status = reply.0
            let body = reply.1
            probeTimer?.cancel()
            probeTimer = nil
            let compact = body.replacingOccurrences(of: "\n", with: " ").prefix(220)
            DispatchQueue.main.async {
                self.port8200OK = true
                self.phase = .running
                self.busy = false
            }
            log("sonde :8200 → HTTP \(status) depuis le processus Note's (PID \(getpid())) : \(compact)")
            _ = ICTRLEngine.shared.probe()
            DispatchQueue.main.async {
                if ICTRLEngine.shared.isPaired {
                    self.log("association : déjà associé au moteur iCTRL.")
                } else if !ICTRLEngine.shared.isPairing {
                    ICTRLEngine.shared.beginPairing(clientName: "Note's")
                    self.log("association automatique en cours — tire la notification iCTRL et appuie sur « Autoriser ».")
                }
            }
            return
        }
        let reason: String
        if let reply = result {
            reason = "HTTP \(reply.0)"
        } else {
            reason = "connexion refusée / délai"
        }
        if probeAttempts == 1 || probeAttempts % 5 == 0 {
            log("sonde :8200 tentative \(probeAttempts) : pas encore de réponse (\(reason))")
        }
        if probeAttempts >= 30 {
            probeTimer?.cancel()
            probeTimer = nil
            log("sonde :8200 : aucune réponse après 60 s — lis les lignes ci-dessus (frameworks, session, Automation, testStartServer).", error: true)
            DispatchQueue.main.async {
                if self.phase != .running {
                    self.phase = .failed
                    self.busy = false
                }
            }
        }
    }

    private func httpGet(_ urlString: String, timeout: TimeInterval) -> (Int, String)? {
        guard let url = URL(string: urlString) else { return nil }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.waitsForConnectivity = false
        let session = URLSession(configuration: configuration)
        let semaphore = DispatchSemaphore(value: 0)
        let box = NSMutableArray()
        let task = session.dataTask(with: url) { data, response, _ in
            if let http = response as? HTTPURLResponse { box.add(http.statusCode) }
            if let data, let text = String(data: data, encoding: .utf8) { box.add(text) }
            semaphore.signal()
        }
        task.resume()
        if semaphore.wait(timeout: .now() + timeout + 0.5) == .timedOut {
            task.cancel()
            session.invalidateAndCancel()
            return nil
        }
        session.finishTasksAndInvalidate()
        guard box.count >= 1, let status = box[0] as? Int else { return nil }
        let body = (box.count >= 2 ? box[1] as? String : nil) ?? ""
        return (status, body)
    }

    // MARK: - Pont Objective-C dynamique (XCTest n'est pas lié à la compilation)

    private func classIMP(_ cls: AnyClass, _ name: String) -> IMP? {
        let sel = NSSelectorFromString(name)
        guard let method = class_getClassMethod(cls, sel) else { return nil }
        return method_getImplementation(method)
    }

    private func instanceIMP(_ object: AnyObject, _ name: String) -> IMP? {
        let sel = NSSelectorFromString(name)
        guard let cls = object_getClass(object), let method = class_getInstanceMethod(cls, sel) else { return nil }
        return method_getImplementation(method)
    }

    private func callClassObject(_ cls: AnyClass, _ name: String) -> AnyObject? {
        let sel = NSSelectorFromString(name)
        guard let imp = classIMP(cls, name) else { return nil }
        typealias Fn = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
        return unsafeBitCast(imp, to: Fn.self)(cls as AnyObject, sel)?.takeUnretainedValue()
    }

    private func callObject(_ target: AnyObject, _ name: String) -> AnyObject? {
        let sel = NSSelectorFromString(name)
        guard let imp = instanceIMP(target, name) else { return nil }
        typealias Fn = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
        return unsafeBitCast(imp, to: Fn.self)(target, sel)?.takeUnretainedValue()
    }

    private func callBool(_ target: AnyObject, _ name: String) -> Bool? {
        let sel = NSSelectorFromString(name)
        guard let imp = instanceIMP(target, name) else { return nil }
        typealias Fn = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(imp, to: Fn.self)(target, sel)
    }

    private func callBoolError(_ target: AnyObject, _ name: String, _ error: AutoreleasingUnsafeMutablePointer<NSError?>?) -> Bool {
        let sel = NSSelectorFromString(name)
        guard let imp = instanceIMP(target, name) else { return false }
        typealias Fn = @convention(c) (AnyObject, Selector, AutoreleasingUnsafeMutablePointer<NSError?>?) -> Bool
        return unsafeBitCast(imp, to: Fn.self)(target, sel, error)
    }

    // MARK: - Journal (écran + Console › App)

    private func log(_ line: String, error: Bool = false) {
        let stamped = Self.timeStamp() + " " + line
        DispatchQueue.main.async {
            self.lines.append(stamped)
            if self.lines.count > 80 {
                self.lines.removeFirst(self.lines.count - 80)
            }
        }
        if error {
            LogManager.shared.addErrorLog("[Mode runner] " + line)
        } else {
            LogManager.shared.addInfoLog("[Mode runner] " + line)
        }
    }

    private static func timeStamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: Date())
    }
}
