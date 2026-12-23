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
//   5. chargement du .xctest officiel + configuration XCTest active
//      (XCTestConfiguration, XCTTestIdentifier) + suite XCTest
//      (testSuiteForTestConfiguration:, testSuiteForBundlePath:, classe
//      explicite ; repli : appel direct de testStartServerAndReturnError:) ;
//   6. testStartServer sur le thread principal + sonde GET /whoami sur :8200,
//      puis association automatique (notification iCTRL → « Autoriser »).
//

import Combine
import Darwin
import Foundation
import Network
import ObjectiveC
import UIKit
import UserNotifications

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

    /// Journal complet protégé par verrou : le diagnostic copié ne perd aucune
    /// ligne même quand le thread principal est occupé par iCTRL.
    private let linesLock = NSLock()
    private var storedLines: [String] = []

    /// Maintien en arrière-plan (comme le runner XCTest) : assertion
    /// anti-suspension BKSProcessAssertion + tâche de fond UIKit, et garde de
    /// -[UIApplication suspend] (iCTRL met son app en arrière-plan).
    private let assertionLock = NSLock()
    private var processAssertion: AnyObject?
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    private var originalSuspendIMP: IMP?
    private var suspendGuardInstalled = false
    private var backgroundAssertionLogged = false
    private var lastAssertionAttempt = Date.distantPast
    private var lifecycleObservers: [NSObjectProtocol] = []

    /// Recopie du journal persisté d'iCTRL (Library/Logs/iCTRL/ictrl-*.log).
    private let ictrlLogLock = NSLock()
    private var ictrlLogOffset: UInt64 = 0
    private var ictrlLogDay = ""
    private var ictrlLogPartial = ""
    /// Note's 3.8.0 : marqueurs vus dans le journal iCTRL recopié (serveur
    /// démarré, boucle de service atteinte) pour le verdict de la veille.
    private var ictrlSawServerStarted = false
    private var ictrlSawRunLoop = false
    private var logTimer: DispatchSourceTimer?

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
        return header + "\n\n" + storedLinesSnapshot().joined(separator: "\n")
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
    /// Configuration XCTest active, gardée en vie pendant toute l'exécution du test.
    private var testConfiguration: AnyObject?
    /// Journal de debug interne d'XCTest (XCTDefaultDebugLogHandler), 24 dernières lignes.
    private let xtestDebugLock = NSLock()
    private var xtestDebugLines: [String] = []
    private var xtestDebugHookInstalled = false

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
            clearLog()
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
        clearLog()
        resetICTRLLogMirror()
        observeAppLifecycle()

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
        releaseBackgroundExecution()
        DispatchQueue.main.async {
            self.phase = .failed
            self.busy = false
        }
        log(message, error: true)
    }

    // MARK: - Déroulé (fil de travail : jamais le thread principal)

    private func prepareAndRun(xctestPath: String, bundleID: String, pid: Int32) {
        // 0) Maintien en arrière-plan (assertion anti-suspension + garde de
        // suspend()), autorisation des notifications, journal iCTRL recopié.
        prepareBackgroundExecution()
        requestNotificationAuthorizationIfNeeded()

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
        let xctestExecutablePath = xctestPath + "/" + ((bundle.executablePath as NSString?)?.lastPathComponent ?? "iCTRLUITests")
        if dlopen(xctestExecutablePath, RTLD_NOW | RTLD_GLOBAL) != nil {
            log("image du .xctest chargée (dlopen RTLD_GLOBAL) : \(xctestExecutablePath)")
        } else {
            let reason = dlerror().map { String(cString: $0) } ?? "dlopen a échoué"
            log("dlopen du .xctest : \(reason) — le chargement NSBundle reste utilisé.", error: true)
        }

        // 5 bis) Classe de test, configuration XCTest active et suite.
        installXCTestDebugLogHook()
        let testClass = findTestClass()
        if let testClass {
            var chain: [String] = []
            var current: AnyClass? = testClass.cls
            while let cls = current, chain.count < 8 {
                let name = NSStringFromClass(cls)
                chain.append(name)
                if name == "XCTestCase" || name == "XCTest" { break }
                current = class_getSuperclass(cls)
            }
            log("classe de test : \(testClass.name) · runtime \(NSStringFromClass(testClass.cls)) · chaîne \(chain.joined(separator: " → "))")
            if let invocations = callClassObject(testClass.cls, "testInvocations") {
                log("+testInvocations : \(callCount(invocations, "count")) invocation(s)")
            } else {
                log("+testInvocations : sélecteur absent de la classe.")
            }
        } else {
            log("classe de test introuvable (iCTRLUITests.iCTRLUITests) après chargement du .xctest.", error: true)
        }
        let suiteResult = makeTestSuite(xctestPath: xctestPath, bundleID: bundleID, moduleName: "iCTRLUITests", testClass: testClass)
        dumpXCTestDebugLog()
        let suite = suiteResult.suite
        let suiteCount = suite.map { suiteTestCount($0) } ?? 0
        if let suite {
            log("suite XCTest retenue (\(suiteResult.label)) : \(suiteDescription(suite))")
        } else {
            log("aucune suite XCTest créée (testSuiteForTestConfiguration: / testSuiteForBundlePath: / classe) — repli sur l'appel direct.", error: true)
        }
        testConfiguration = suiteResult.config

        // 6) Sonde :8200 puis testStartServer sur le thread principal.
        startPortProbe()
        DispatchQueue.main.async { self.phase = .starting }
        log("démarrage du test iCTRL « testStartServer » dans le processus de Note's (PID \(pid), thread principal)…")
        DispatchQueue.main.async { [weak self] in
            self?.runSuite(suiteCount > 0 ? suite : nil, testClass: testClass)
        }
    }

    /// Exécute la suite XCTest (aucun test → repli sur l'appel direct de
    /// testStartServerAndReturnError:). Le test iCTRL ne rend jamais la main
    /// (boucle distante) : le thread principal reste dans le run loop et sert l'UI.
    private func runSuite(_ suite: AnyObject?, testClass: (cls: AnyClass, name: String)?) {
        if let suite, suiteTestCount(suite) > 0 {
            for name in ["run", "runTest", "performTestRun"] {
                let sel = NSSelectorFromString(name)
                guard let cls = object_getClass(suite), let method = class_getInstanceMethod(cls, sel) else { continue }
                let imp = method_getImplementation(method)
                typealias Fn = @convention(c) (AnyObject, Selector) -> Void
                log("testStartServer : appel de XCTest « \(name) » (le test ne rend jamais la main : serveur 8200).")
                scheduleInterfaceWatchdog()
                unsafeBitCast(imp, to: Fn.self)(suite, sel)
                log("testStartServer : « \(name) » a rendu la main (serveur arrêté) — repli sur l'appel direct.")
                break
            }
        } else {
            log("suite XCTest vide ou absente — repli : appel direct du test « testStartServer ».")
        }
        invokeTestDirectly(testClass)
    }

    /// Dernier recours : appelle la méthode Objective-C du test
    /// (testStartServerAndReturnError:, thunk Swift de testStartServer() throws)
    /// sur une instance de la classe de test, sur le thread principal.
    private func invokeTestDirectly(_ testClass: (cls: AnyClass, name: String)?) {
        let selectorName = "testStartServerAndReturnError:"
        guard let testClass else {
            fail("aucune suite XCTest exploitable et classe de test introuvable (iCTRLUITests.iCTRLUITests) — voir les lignes ci-dessus.")
            return
        }
        let sel = NSSelectorFromString(selectorName)
        guard let method = class_getInstanceMethod(testClass.cls, sel) else {
            fail("méthode \(selectorName) absente de \(testClass.name).")
            return
        }
        guard let instance = allocInit(testClass.cls) else {
            fail("instanciation de \(testClass.name) impossible pour l'appel direct.")
            return
        }
        typealias Fn = @convention(c) (AnyObject, Selector, AutoreleasingUnsafeMutablePointer<NSError?>?) -> Bool
        var error: NSError?
        log("testStartServer : appel direct du test sur le thread principal (le serveur 8200 ne rend jamais la main).")
        scheduleInterfaceWatchdog()
        let ok = unsafeBitCast(method_getImplementation(method), to: Fn.self)(instance, sel, &error)
        let detail = error.map { "\($0.domain) \($0.code) : \($0.localizedDescription)" } ?? "aucune erreur"
        log("testStartServer : appel direct rendu (ok=\(ok), \(detail)) — serveur arrêté.")
    }

    // MARK: - Verdict du canal d'interface (3.8.0)

    /// 25 s après le lancement de runTest, si le journal iCTRL montre le serveur
    /// (« Server started on …:8200 ») sans jamais atteindre sa boucle de service
    /// (« entering run loop » / « auto-backgrounded »), le test est bloqué dans
    /// waitUntilTestable → XCUIApplication(bundleIdentifier:).state : cet appel
    /// passe par le canal d'automatisation de testmanagerd et ne répond pas dans
    /// le processus hôte de Note's (journal 3.7.0 : serveur 8200 OK, device_info
    /// « queued behind device_info (running 23s) », appels UI bloqués). On écrit
    /// le verdict dans le journal au lieu de laisser « Démarrage de
    /// testStartServer… » sans explication.
    private func scheduleInterfaceWatchdog() {
        probeQueue.asyncAfter(deadline: .now() + 25.0) { [weak self] in
            guard let self else { return }
            self.mirrorICTRLLog()
            self.ictrlLogLock.lock()
            let started = self.ictrlSawServerStarted
            let reached = self.ictrlSawRunLoop
            self.ictrlLogLock.unlock()
            guard started, !reached else { return }
            let message = "mode runner : le serveur iCTRL écoute sur 8200 (« Server started on 127.0.0.1:8200 »), mais le test est bloqué dans waitUntilTestable : XCUIApplication.state (SpringBoard) passe par le canal d'automatisation de testmanagerd et ne répond pas dans le processus hôte de Note's. L'interface ne peut pas être pilotée par ce mode ; utilise le moteur iCTRL séparé (« Installer le moteur iCTRL » → « Monter la DDI » → « Démarrer le moteur » → « Associer »)."
            self.log(message, error: true)
        }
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

    // MARK: - 5) Configuration XCTest, classe de test et suite du module iCTRL

    /// Candidats d'identifiants pour le filtre XCTest (XCTTestIdentifier) : la
    /// classe qualifiée du module (Swift), la méthode avec et sans « () », et
    /// les formes courtes sans préfixe de module.
    private func testIdentifierCandidates() -> [String] {
        let cls = "iCTRLUITests.iCTRLUITests"
        return [
            "\(cls)/testStartServer()",
            "\(cls)/testStartServer",
            "iCTRLUITests/testStartServer()",
            "iCTRLUITests/testStartServer",
            cls,
            "iCTRLUITests",
        ]
    }

    private func allocRaw(_ cls: AnyClass) -> AnyObject? {
        let sel = NSSelectorFromString("alloc")
        guard let imp = classIMP(cls, "alloc") else { return nil }
        typealias Fn = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
        return unsafeBitCast(imp, to: Fn.self)(cls as AnyObject, sel)?.takeRetainedValue()
    }

    /// [[cls alloc] init] par le pont Objective-C dynamique.
    private func allocInit(_ cls: AnyClass) -> AnyObject? {
        guard let raw = allocRaw(cls) else { return nil }
        let sel = NSSelectorFromString("init")
        guard let imp = instanceIMP(raw, "init") else { return raw }
        typealias Fn = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
        return unsafeBitCast(imp, to: Fn.self)(raw, sel)?.takeUnretainedValue() ?? raw
    }

    private func makeIdentifier(_ cls: AnyClass, _ text: String) -> AnyObject? {
        guard let raw = allocRaw(cls) else { return nil }
        let sel = NSSelectorFromString("initWithStringRepresentation:preserveModulePrefix:")
        guard let imp = instanceIMP(raw, "initWithStringRepresentation:preserveModulePrefix:") else { return nil }
        typealias Fn = @convention(c) (AnyObject, Selector, NSString, Bool) -> Unmanaged<AnyObject>?
        return unsafeBitCast(imp, to: Fn.self)(raw, sel, text as NSString, true)?.takeUnretainedValue()
    }

    /// XCTTestIdentifierSet construit comme XCTest (XCTTestIdentifierSetBuilder).
    private func makeTestIdentifierSet(_ strings: [String]) -> AnyObject? {
        guard let builderCls = NSClassFromString("XCTTestIdentifierSetBuilder"),
              let identifierCls = NSClassFromString("XCTTestIdentifier") else {
            log("XCTTestIdentifierSetBuilder / XCTTestIdentifier absents — filtre testsToRun ignoré.")
            return nil
        }
        guard let builder = allocInit(builderCls) else {
            log("XCTTestIdentifierSetBuilder : alloc/init impossible.")
            return nil
        }
        let addSel = NSSelectorFromString("addTestIdentifier:")
        guard let addIMP = instanceIMP(builder, "addTestIdentifier:") else {
            log("XCTTestIdentifierSetBuilder : addTestIdentifier: absent.")
            return nil
        }
        typealias AddFn = @convention(c) (AnyObject, Selector, AnyObject) -> Void
        var added = 0
        for text in strings {
            guard let identifier = makeIdentifier(identifierCls, text) else { continue }
            unsafeBitCast(addIMP, to: AddFn.self)(builder, addSel, identifier)
            added += 1
        }
        guard added > 0 else {
            log("XCTTestIdentifier : aucun identifiant construit.")
            return nil
        }
        let sel = NSSelectorFromString("testIdentifierSet")
        guard let imp = instanceIMP(builder, "testIdentifierSet") else { return nil }
        typealias SetFn = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
        let set = unsafeBitCast(imp, to: SetFn.self)(builder, sel)?.takeUnretainedValue()
        log("filtre XCTest : \(added) identifiant(s) construit(s) (\(strings.prefix(6).joined(separator: " · ")))")
        return set
    }

    /// setValue:forKey: seulement si le setter (ou l'ivar) existe : jamais de
    /// NSUnknownKeyException si une clé privée change d'une version d'iOS.
    @discardableResult
    private func setConfigValue(_ object: AnyObject, _ key: String, _ value: AnyObject?) -> Bool {
        guard let cls = object_getClass(object) else { return false }
        let capitalized = key.prefix(1).uppercased() + String(key.dropFirst())
        let lower = key.prefix(1).lowercased() + String(key.dropFirst())
        let setter = NSSelectorFromString("set" + capitalized + ":")
        let hasAccessor = class_getInstanceMethod(cls, setter) != nil
            || class_getInstanceVariable(cls, "_" + key) != nil
            || class_getInstanceVariable(cls, "_" + lower) != nil
            || class_getInstanceVariable(cls, key) != nil
            || class_getInstanceVariable(cls, lower) != nil
        guard hasAccessor, let imp = instanceIMP(object, "setValue:forKey:") else { return false }
        let sel = NSSelectorFromString("setValue:forKey:")
        typealias Fn = @convention(c) (AnyObject, Selector, AnyObject?, NSString) -> Void
        unsafeBitCast(imp, to: Fn.self)(object, sel, value, key as NSString)
        return true
    }

    private func automationFrameworkPath() -> String? {
        let fm = FileManager.default
        for root in ["/System/Developer", "/Developer"] {
            let path = root + "/Library/Frameworks/XCUIAutomation.framework"
            if fm.fileExists(atPath: path + "/XCUIAutomation") { return path }
        }
        return nil
    }

    /// XCTTestSelection (Xcode 27 : IdentifiersToRun) à partir du même ensemble.
    private func makeTestSelection(_ identifierSet: AnyObject) -> AnyObject? {
        guard let cls = NSClassFromString("XCTTestSelection"), let selection = allocInit(cls) else { return nil }
        var ok = setConfigValue(selection, "IdentifiersToRun", identifierSet)
        if !ok { ok = setConfigValue(selection, "identifiersToRun", identifierSet) }
        guard ok else { return nil }
        _ = setConfigValue(selection, "IdentifiersToSkip", nil)
        return selection
    }

    private func makeTestConfiguration(xctestPath: String, bundleID: String, moduleName: String, identifiers: [String]?) -> AnyObject? {
        guard let cls = NSClassFromString("XCTestConfiguration") else {
            log("XCTestConfiguration absent — configuration XCTest impossible.", error: true)
            return nil
        }
        guard let config = allocInit(cls) else {
            log("XCTestConfiguration : alloc/init impossible.", error: true)
            return nil
        }
        let bundleURL = URL(fileURLWithPath: xctestPath, isDirectory: true)
        let relativePath = "PlugIns/" + (xctestPath as NSString).lastPathComponent
        let setup: [(String, AnyObject?)] = [
            ("sessionIdentifier", nil),
            ("testBundleURL", bundleURL as NSURL),
            ("testBundleRelativePath", relativePath as NSString),
            ("productModuleName", moduleName as NSString),
            ("targetApplicationBundleID", bundleID as NSString),
            ("targetApplicationPath", Bundle.main.bundlePath as NSString),
            ("testsMustRunOnMainThread", NSNumber(value: true)),
            ("initializeForUITesting", NSNumber(value: true)),
            ("reportResultsToIDE", NSNumber(value: false)),
            ("reportActivities", NSNumber(value: false)),
            ("testsDrivenByIDE", NSNumber(value: false)),
            ("inProcessParallelizationEnabled", NSNumber(value: false)),
            ("initializeForMultiDevice", NSNumber(value: false)),
            ("disablePerformanceMetrics", NSNumber(value: true)),
            ("treatMissingBaselinesAsFailures", NSNumber(value: false)),
            ("testTimeoutsEnabled", NSNumber(value: false)),
            ("gatherLocalizableStringsData", NSNumber(value: false)),
            ("emitOSLogs", NSNumber(value: false)),
        ]
        var applied = 0
        var missing: [String] = []
        for (key, value) in setup {
            if setConfigValue(config, key, value) { applied += 1 } else { missing.append(key) }
        }
        if let automation = automationFrameworkPath() {
            if setConfigValue(config, "automationFrameworkPath", automation as NSString) { applied += 1 }
        }
        var filterNote = "sans filtre"
        if let identifiers, let set = makeTestIdentifierSet(identifiers) {
            let legacy = setConfigValue(config, "testsToRun", set)
            let modern = setConfigValue(config, "testIdentifiersToRun", set)
            var selectionNote = "non"
            if let selection = makeTestSelection(set) {
                if setConfigValue(config, "testSelection", selection) { selectionNote = "oui" }
            }
            filterNote = "filtre testStartServer (testsToRun=\(legacy) · testIdentifiersToRun=\(modern) · testSelection=\(selectionNote))"
        }
        log("configuration XCTest prête : \(applied) propriétés posées · \(filterNote)" + (missing.isEmpty ? "" : " · ignorées : \(missing.joined(separator: ", "))"))
        return config
    }

    /// Rend la configuration active pour XCTest (+setActiveTestConfiguration:) et
    /// vide le cache de suites (+invalidateCache).
    private func activateTestConfiguration(_ config: AnyObject) -> Bool {
        guard let cfgCls = NSClassFromString("XCTestConfiguration") else { return false }
        if let imp = classIMP(cfgCls, "setActiveTestConfiguration:") {
            let sel = NSSelectorFromString("setActiveTestConfiguration:")
            typealias Fn = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
            unsafeBitCast(imp, to: Fn.self)(cfgCls as AnyObject, sel, config)
        }
        if let suiteCls = NSClassFromString("XCTestSuite"), let invalidate = classIMP(suiteCls, "invalidateCache") {
            typealias VoidFn = @convention(c) (AnyObject, Selector) -> Void
            unsafeBitCast(invalidate, to: VoidFn.self)(suiteCls as AnyObject, NSSelectorFromString("invalidateCache"))
        }
        return callClassObject(cfgCls, "activeTestConfiguration") != nil
    }

    private func classSuite(_ suiteCls: AnyClass, _ selectorName: String, _ argument: AnyObject) -> AnyObject? {
        guard let imp = classIMP(suiteCls, selectorName) else { return nil }
        let sel = NSSelectorFromString(selectorName)
        typealias Fn = @convention(c) (AnyObject, Selector, AnyObject) -> Unmanaged<AnyObject>?
        return unsafeBitCast(imp, to: Fn.self)(suiteCls as AnyObject, sel, argument)?.takeUnretainedValue()
    }

    private func suiteForBundlePath(_ suiteCls: AnyClass, _ xctestPath: String) -> AnyObject? {
        classSuite(suiteCls, "testSuiteForBundlePath:", xctestPath as NSString)
    }

    private func suiteForTestConfiguration(_ suiteCls: AnyClass, _ config: AnyObject) -> AnyObject? {
        guard classIMP(suiteCls, "testSuiteForTestConfiguration:") != nil else { return nil }
        return classSuite(suiteCls, "testSuiteForTestConfiguration:", config)
    }

    /// Cherche la classe de test Swift : NSClassFromString (nom module.classe,
    /// nom manglé), puis toutes les sous-classes XCTestCase enregistrées.
    private func findTestClass() -> (cls: AnyClass, name: String)? {
        for name in ["iCTRLUITests.iCTRLUITests", "_TtC12iCTRLUITests12iCTRLUITests", "iCTRLUITests"] {
            if let cls = NSClassFromString(name) { return (cls, name) }
        }
        if let caseCls = NSClassFromString("XCTestCase"), let subclasses = callClassObject(caseCls, "allSubclassesOutsideXCTest") {
            var list: [AnyObject] = []
            if let set = subclasses as? NSSet { list = set.allObjects.map { $0 as AnyObject } }
            else if let array = subclasses as? [AnyObject] { list = array }
            var names: [String] = []
            for item in list {
                let cls: AnyClass = unsafeBitCast(item, to: AnyClass.self)
                let name = NSStringFromClass(cls)
                names.append(name)
                if name.contains("iCTRLUITests") { return (cls, name) }
            }
            log("sous-classes XCTestCase enregistrées (\(names.count)) : \(names.prefix(10).joined(separator: ", "))")
        }
        return nil
    }

    /// Essaie toutes les voies de création de suite, dans l'ordre : configuration
    /// sans filtre, configuration filtrée (testStartServer), puis classe explicite.
    private func makeTestSuite(xctestPath: String, bundleID: String, moduleName: String, testClass: (cls: AnyClass, name: String)?) -> (suite: AnyObject?, label: String, config: AnyObject?) {
        guard let suiteCls = NSClassFromString("XCTestSuite") else { return (nil, "XCTestSuite absent", nil) }
        let classes = ["XCTestConfiguration", "XCTTestIdentifierSetBuilder", "XCTTestIdentifier", "XCTTestSelection", "XCTDefaultDebugLogHandler", "XCTestCase"]
        let present = classes.filter { NSClassFromString($0) != nil }
        log("classes XCTest disponibles : \(present.joined(separator: ", "))")

        var fallbackSuite: AnyObject?
        var fallbackLabel = "aucune"
        var usedConfig: AnyObject?

        func accept(_ candidate: AnyObject?, _ label: String) -> AnyObject? {
            guard let candidate else { return nil }
            let count = suiteTestCount(candidate)
            log("suite XCTest [\(label)] : \(suiteDescription(candidate))")
            if fallbackSuite == nil { fallbackSuite = candidate; fallbackLabel = label }
            return count > 0 ? candidate : nil
        }

        // Voie A : configuration sans filtre → +testSuiteForTestConfiguration:, puis +testSuiteForBundlePath:.
        if let config = makeTestConfiguration(xctestPath: xctestPath, bundleID: bundleID, moduleName: moduleName, identifiers: nil) {
            usedConfig = config
            let active = activateTestConfiguration(config)
            log("configuration XCTest (sans filtre) active=\(active)")
            if let suite = accept(suiteForTestConfiguration(suiteCls, config), "+testSuiteForTestConfiguration: sans filtre") {
                return (suite, "+testSuiteForTestConfiguration: sans filtre", config)
            }
            if let suite = accept(suiteForBundlePath(suiteCls, xctestPath), "+testSuiteForBundlePath: avec configuration active") {
                return (suite, "+testSuiteForBundlePath: avec configuration active", config)
            }
        }

        // Voie B : configuration avec le filtre testStartServer (XCTTestIdentifier).
        if let config = makeTestConfiguration(xctestPath: xctestPath, bundleID: bundleID, moduleName: moduleName, identifiers: testIdentifierCandidates()) {
            usedConfig = config
            let active = activateTestConfiguration(config)
            log("configuration XCTest (filtre testStartServer) active=\(active)")
            if let suite = accept(suiteForTestConfiguration(suiteCls, config), "+testSuiteForTestConfiguration: filtre") {
                return (suite, "+testSuiteForTestConfiguration: filtre", config)
            }
            if let suite = accept(suiteForBundlePath(suiteCls, xctestPath), "+testSuiteForBundlePath: configuration filtrée") {
                return (suite, "+testSuiteForBundlePath: configuration filtrée", config)
            }
        }

        // Voie C : suites construites directement depuis la classe de test.
        if let testClass {
            let cls = testClass.cls
            if let suite = accept(classSuite(suiteCls, "testSuiteForTestCaseClass:", cls as AnyObject), "+testSuiteForTestCaseClass:") {
                return (suite, "+testSuiteForTestCaseClass:", usedConfig)
            }
            if let suite = accept(callClassObject(cls, "defaultTestSuite"), "+defaultTestSuite") {
                return (suite, "+defaultTestSuite", usedConfig)
            }
            for name in ["iCTRLUITests.iCTRLUITests", "iCTRLUITests", "iCTRLUITests.iCTRLUITests/testStartServer"] {
                if let suite = accept(classSuite(suiteCls, "testSuiteForTestCaseWithName:", name as NSString), "+testSuiteForTestCaseWithName: \(name)") {
                    return (suite, "+testSuiteForTestCaseWithName: \(name)", usedConfig)
                }
            }
        }
        return (fallbackSuite, fallbackLabel, usedConfig)
    }

    private func callCount(_ target: AnyObject, _ name: String = "count") -> Int {
        let sel = NSSelectorFromString(name)
        guard let imp = instanceIMP(target, name) else { return 0 }
        typealias Fn = @convention(c) (AnyObject, Selector) -> UInt
        return Int(unsafeBitCast(imp, to: Fn.self)(target, sel))
    }

    private func suiteTestCount(_ suite: AnyObject) -> Int {
        if let tests = callObject(suite, "tests") {
            let count = callCount(tests)
            if count > 0 { return count }
        }
        return callCount(suite, "testCaseCount")
    }

    // MARK: - 5 bis) Journal de debug interne d'XCTest

    /// Capture -[XCTDefaultDebugLogHandler logDebugMessage:] : sans session IDE,
    /// XCTest y explique la découverte (« faulted in », classes, identifiants).
    private func installXCTestDebugLogHook() {
        guard !xtestDebugHookInstalled else { return }
        guard let cls = NSClassFromString("XCTDefaultDebugLogHandler") else { return }
        let sel = NSSelectorFromString("logDebugMessage:")
        guard let method = class_getInstanceMethod(cls, sel) else { return }
        let block: @convention(block) (NSString) -> Void = { message in
            ICTRLRunnerMode.shared.recordXCTestDebug(message as String)
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
        xtestDebugHookInstalled = true
        log("journal de debug XCTest capturé (XCTDefaultDebugLogHandler).")
    }

    fileprivate func recordXCTestDebug(_ message: String) {
        let clean = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        xtestDebugLock.lock()
        xtestDebugLines.append(clean)
        if xtestDebugLines.count > 24 { xtestDebugLines.removeFirst(xtestDebugLines.count - 24) }
        xtestDebugLock.unlock()
    }

    private func dumpXCTestDebugLog() {
        xtestDebugLock.lock()
        let recent = Array(xtestDebugLines.suffix(12))
        xtestDebugLock.unlock()
        guard !recent.isEmpty else { return }
        for line in recent {
            log("XCTest debug : \(line.prefix(240))")
        }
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
            self.logTimer?.cancel()
            self.logTimer = nil
            let timer = DispatchSource.makeTimerSource(queue: self.probeQueue)
            timer.schedule(deadline: .now() + 2.0, repeating: 2.0)
            timer.setEventHandler { [weak self] in self?.probeOnce() }
            self.probeTimer = timer
            timer.resume()
        }
    }

    private func probeOnce() {
        probeAttempts += 1
        refreshBackgroundAssertion()
        mirrorICTRLLog()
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
            startLogMirrorTimer()
            mirrorICTRLLog()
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
        if probeAttempts >= 150 {
            probeTimer?.cancel()
            probeTimer = nil
            log("sonde :8200 : aucune réponse après 300 s — lis les lignes ci-dessus (frameworks, session, Automation, testStartServer, iCTRL ›).", error: true)
            releaseBackgroundExecution()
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

    // MARK: - Maintien en arrière-plan (parité runner XCTest)

    /// Le runner XCTest officiel survit en arrière-plan grâce à un
    /// BKSProcessAssertion(flags=1 PreventSuspend, reason=4) et à une tâche de
    /// fond ; iCTRL appelle -[UIApplication suspend] (EarlyURLHook + 
    /// backgroundSelfNow). Sans cela, Note's est suspendu et le port 8200 gèle.
    private func prepareBackgroundExecution() {
        installSuspendGuard()
        refreshBackgroundAssertion(force: true)
        DispatchQueue.main.sync {
            self.beginUIKitBackgroundTask()
        }
    }

    private func installSuspendGuard() {
        guard !suspendGuardInstalled else { return }
        let sel = NSSelectorFromString("suspend")
        guard let method = class_getInstanceMethod(UIApplication.self, sel) else {
            log("garde de suspend() : sélecteur absent de UIApplication.", error: true)
            return
        }
        originalSuspendIMP = method_getImplementation(method)
        let block: @convention(block) (AnyObject) -> Void = { application in
            let mode = ICTRLRunnerMode.shared
            if mode.canSuspendSafely(), let imp = mode.originalSuspendIMP {
                mode.log("iCTRL demande le passage en arrière-plan (UIApplication suspend) : autorisé — assertion anti-suspension active.")
                typealias Fn = @convention(c) (AnyObject, Selector) -> Void
                unsafeBitCast(imp, to: Fn.self)(application, NSSelectorFromString("suspend"))
            } else {
                mode.log("iCTRL demande le passage en arrière-plan (UIApplication suspend) : ignoré — Note's reste au premier plan pour garder le serveur 8200 en vie.")
            }
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
        suspendGuardInstalled = true
        log("garde de suspend() installée : Note's n'est mis en arrière-plan que si l'assertion anti-suspension est active.")
    }

    private func canSuspendSafely() -> Bool {
        assertionLock.lock()
        defer { assertionLock.unlock() }
        guard let assertion = processAssertion else { return false }
        return callBool(assertion, "valid") ?? true
    }

    private func refreshBackgroundAssertion(force: Bool = false) {
        assertionLock.lock()
        defer { assertionLock.unlock() }
        let valid = processAssertion.map { callBool($0, "valid") ?? true } ?? false
        if valid {
            if !backgroundAssertionLogged {
                backgroundAssertionLogged = true
                log("assertion anti-suspension active : BKSProcessAssertion(flags=1 PreventSuspend, reason=4) — le processus reste éveillé en arrière-plan comme le runner XCTest.")
            }
            return
        }
        guard force || Date().timeIntervalSince(lastAssertionAttempt) > 5 else { return }
        lastAssertionAttempt = Date()
        if let old = processAssertion {
            processAssertion = nil
            callVoid(old, "invalidate")
        }
        guard let assertion = makeProcessAssertion() else {
            if backgroundAssertionLogged || force {
                backgroundAssertionLogged = false
                log("assertion anti-suspension : indisponible (BKSProcessAssertion refusée) — Note's restera au premier plan.", error: true)
            }
            return
        }
        processAssertion = assertion
        let nowValid = callBool(assertion, "valid") ?? true
        if nowValid {
            backgroundAssertionLogged = true
            log("assertion anti-suspension active : BKSProcessAssertion(flags=1 PreventSuspend, reason=4) — le processus reste éveillé en arrière-plan comme le runner XCTest.")
        } else if force || backgroundAssertionLogged {
            backgroundAssertionLogged = false
            log("assertion anti-suspension : créée mais signalée non valide — Note's restera au premier plan.", error: true)
        }
    }

    private func makeProcessAssertion() -> AnyObject? {
        let framework = "/System/Library/PrivateFrameworks/AssertionServices.framework/AssertionServices"
        _ = dlopen(framework, RTLD_NOW | RTLD_GLOBAL)
        guard let cls = NSClassFromString("BKSProcessAssertion") else {
            log("BKSProcessAssertion introuvable (AssertionServices).", error: true)
            return nil
        }
        // `raw` (issu de +alloc, +1) appartient déjà à ARC : init rend le même
        // objet avec le même +1, donc takeUnretainedValue() et pas
        // takeRetainedValue() — sinon l'objet était libéré deux fois et
        // l'assertion gardée devenait un pointeur mort (crash au démarrage).
        guard let raw = allocRaw(cls) else { return nil }
        let pid = Int32(getpid())
        let name = "Note's iCTRL runner" as NSString
        let initSel = NSSelectorFromString("initWithPID:flags:reason:name:")
        if let method = class_getInstanceMethod(cls, initSel) {
            typealias Fn = @convention(c) (AnyObject, Selector, Int32, UInt, UInt, NSString) -> Unmanaged<AnyObject>?
            let fn = unsafeBitCast(method_getImplementation(method), to: Fn.self)
            if let obj = fn(raw, initSel, pid, 1, 4, name)?.takeUnretainedValue() {
                return obj
            }
        }
        let handlerSel = NSSelectorFromString("initWithPID:flags:reason:name:withHandler:")
        if let method = class_getInstanceMethod(cls, handlerSel) {
            typealias Fn = @convention(c) (AnyObject, Selector, Int32, UInt, UInt, NSString, AnyObject?) -> Unmanaged<AnyObject>?
            let fn = unsafeBitCast(method_getImplementation(method), to: Fn.self)
            if let obj = fn(raw, handlerSel, pid, 1, 4, name, nil)?.takeUnretainedValue() {
                return obj
            }
        }
        return nil
    }

    @discardableResult
    private func callVoid(_ target: AnyObject, _ name: String) -> Bool {
        let sel = NSSelectorFromString(name)
        guard let imp = instanceIMP(target, name) else { return false }
        typealias Fn = @convention(c) (AnyObject, Selector) -> Void
        unsafeBitCast(imp, to: Fn.self)(target, sel)
        return true
    }

    /// À appeler sur le thread principal.
    private func beginUIKitBackgroundTask() {
        guard backgroundTaskID == .invalid else { return }
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "Note's iCTRL runner") { [weak self] in
            guard let self else { return }
            let id = self.backgroundTaskID
            self.backgroundTaskID = .invalid
            self.log("tâche de fond UIKit : délai écoulé (fin de la tâche) — l'assertion anti-suspension maintient le processus éveillé.")
            if id != .invalid { UIApplication.shared.endBackgroundTask(id) }
        }
        if backgroundTaskID == .invalid {
            log("tâche de fond UIKit : refusée (beginBackgroundTask).", error: true)
        } else {
            log("tâche de fond UIKit : démarrée (beginBackgroundTask).")
        }
    }

    private func releaseBackgroundExecution() {
        assertionLock.lock()
        let hadAssertion = processAssertion != nil
        if let assertion = processAssertion {
            processAssertion = nil
            callVoid(assertion, "invalidate")
        }
        backgroundAssertionLogged = false
        assertionLock.unlock()
        if hadAssertion {
            log("assertion anti-suspension : libérée.")
        }
        DispatchQueue.main.async {
            guard self.backgroundTaskID != .invalid else { return }
            let id = self.backgroundTaskID
            self.backgroundTaskID = .invalid
            UIApplication.shared.endBackgroundTask(id)
        }
    }

    private func observeAppLifecycle() {
        let center = NotificationCenter.default
        lifecycleObservers.forEach { center.removeObserver($0) }
        lifecycleObservers = [
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { [weak self] _ in
                self?.log("Note's est passé en arrière-plan.")
            },
            center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil) { [weak self] _ in
                self?.log("Note's est revenu au premier plan.")
            },
        ]
    }

    // MARK: - Notifications (l'association iCTRL s'approuve depuis une notification)

    private func requestNotificationAuthorizationIfNeeded() {
        let center = UNUserNotificationCenter.current()
        let lock = NSLock()
        var status = "inconnu"
        let readSemaphore = DispatchSemaphore(value: 0)
        center.getNotificationSettings { settings in
            lock.lock()
            switch settings.authorizationStatus {
            case .notDetermined: status = "notDetermined"
            case .denied: status = "denied"
            case .authorized, .provisional, .ephemeral: status = "authorized"
            @unknown default: status = "inconnu"
            }
            lock.unlock()
            readSemaphore.signal()
        }
        if readSemaphore.wait(timeout: .now() + 3.0) == .timedOut {
            log("notifications : état inconnu (pas de réponse de UNUserNotificationCenter).")
            return
        }
        lock.lock()
        let current = status
        lock.unlock()
        if current == "notDetermined" {
            log("notifications : autorisation demandée — indispensable pour approuver l'association iCTRL depuis la notification « Autoriser ». Réponds à la demande système.")
            let promptSemaphore = DispatchSemaphore(value: 0)
            center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
                lock.lock()
                status = granted ? "authorized" : "denied"
                lock.unlock()
                promptSemaphore.signal()
            }
            if promptSemaphore.wait(timeout: .now() + 120.0) == .timedOut {
                log("notifications : pas de réponse après 120 s — la demande système reste affichée ; l'association iCTRL attendra ta réponse.", error: true)
                return
            }
        }
        lock.lock()
        let final = status
        lock.unlock()
        switch final {
        case "authorized":
            log("notifications : autorisées — la demande d'association iCTRL pourra être approuvée depuis la notification.")
        case "denied":
            log("notifications : refusées — l'association iCTRL ne pourra pas être approuvée : autorise les notifications pour Note's dans Réglages.", error: true)
        default:
            log("notifications : état \(final).")
        }
    }

    // MARK: - Recopie du journal persisté d'iCTRL (Library/Logs/iCTRL)

    private func ictrlLogURL() -> URL? {
        guard let base = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first else { return nil }
        let dir = base.appendingPathComponent("Logs/iCTRL", isDirectory: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return dir.appendingPathComponent("ictrl-\(formatter.string(from: Date())).log")
    }

    /// Positionne le curseur à la fin du fichier existant : seules les lignes
    /// écrites par cette tentative sont recopiées dans le diagnostic.
    private func resetICTRLLogMirror() {
        ictrlLogLock.lock()
        ictrlLogOffset = 0
        ictrlLogDay = ""
        ictrlLogPartial = ""
        ictrlSawServerStarted = false
        ictrlSawRunLoop = false
        if let url = ictrlLogURL() {
            ictrlLogDay = url.lastPathComponent
            if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
               let size = (attrs[.size] as? NSNumber)?.uint64Value {
                ictrlLogOffset = size
            }
            log("journal iCTRL recopié dans ce diagnostic : Library/Logs/iCTRL/\(url.lastPathComponent)")
        }
        ictrlLogLock.unlock()
    }

    private func mirrorICTRLLog() {
        guard let url = ictrlLogURL() else { return }
        let name = url.lastPathComponent
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attrs[.size] as? NSNumber)?.uint64Value else { return }
        ictrlLogLock.lock()
        if ictrlLogDay != name || size < ictrlLogOffset {
            ictrlLogDay = name
            ictrlLogOffset = 0
            ictrlLogPartial = ""
        }
        let start = ictrlLogOffset
        ictrlLogLock.unlock()
        guard size > start, let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }
        do { try handle.seek(toOffset: start) } catch { return }
        guard let data = try? handle.readToEnd(), !data.isEmpty else { return }
        ictrlLogLock.lock()
        ictrlLogOffset = start + UInt64(data.count)
        let combined = ictrlLogPartial + (String(data: data, encoding: .utf8) ?? "")
        var parts = combined.components(separatedBy: "\n")
        ictrlLogPartial = parts.removeLast()
        ictrlLogLock.unlock()
        for line in parts {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                log("iCTRL › " + String(trimmed.prefix(240)))
                ictrlLogLock.lock()
                if trimmed.contains("Server started on ") { ictrlSawServerStarted = true }
                if trimmed.contains("entering run loop") || trimmed.contains("auto-backgrounded")
                    || trimmed.contains("auto-background skipped") || trimmed.contains("run loop exited") {
                    ictrlSawRunLoop = true
                }
                ictrlLogLock.unlock()
            }
        }
    }

    private func startLogMirrorTimer() {
        probeQueue.async { [weak self] in
            guard let self else { return }
            self.logTimer?.cancel()
            let timer = DispatchSource.makeTimerSource(queue: self.probeQueue)
            timer.schedule(deadline: .now() + 3.0, repeating: 3.0)
            timer.setEventHandler { [weak self] in
                self?.refreshBackgroundAssertion()
                self?.mirrorICTRLLog()
            }
            self.logTimer = timer
            timer.resume()
        }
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
        linesLock.lock()
        storedLines.append(stamped)
        if storedLines.count > 400 {
            storedLines.removeFirst(storedLines.count - 400)
        }
        linesLock.unlock()
        DispatchQueue.main.async {
            let latest = Array(self.storedLinesSnapshot().suffix(80))
            if self.lines != latest { self.lines = latest }
        }
        if error {
            LogManager.shared.addErrorLog("[Mode runner] " + line)
        } else {
            LogManager.shared.addInfoLog("[Mode runner] " + line)
        }
    }

    private func storedLinesSnapshot() -> [String] {
        linesLock.lock()
        defer { linesLock.unlock() }
        return storedLines
    }

    private func clearLog() {
        linesLock.lock()
        storedLines.removeAll()
        linesLock.unlock()
        lines = []
    }

    private static func timeStamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: Date())
    }
}
