//
//  NotesUIAutomation.swift
//  Note's (StikKit)
//
//  Moteur intégré Note's (3.9.1) — TOUT dans Note's, aucune installation tierce.
//
//  Note's ouvre lui-même la session d'automatisation auprès de testmanagerd
//  (XCTRunnerDaemonSession + enableAutomationModeWithError:, DDI montée), puis
//  exécute directement, dans SON processus :
//    - touchers, appuis longs, glissements : XCPointerEventPath +
//      XCSynthesizedEventRecord remis à testmanagerd par le daemonProxy
//      (_XCT_synthesizeEvent:implicitConfirmationInterval:completion:) ;
//    - saisie : XCPointerEventPath(forTextInput:) +
//      typeText:atOffset:typingSpeed:shouldRedact: (Entrée = « \n ») ;
//    - maison / boutons : XCDeviceEvent + XCUIDevice performDeviceEvent:error: ;
//    - lancer / fermer une app : daemonProxy _XCT_launchApplicationWithBundleID:…
//      et _XCT_terminateApplicationWithBundleID:… (repli LSApplicationWorkspace) ;
//    - ouvrir un lien : XCTRunnerDaemonSession openDefaultApplicationForURL:… ;
//    - arbre d'accessibilité : XCAXClient_iOS (accessibilityInterface) +
//      requestSnapshotForElement:attributes:parameters:error: ;
//    - capture : _XCT_requestScreenshotOfScreenWithID:withRect:uti:compressionQuality:withReply:.
//
//  Pourquoi ne pas passer par XCUIApplication ? In-process, XCUIApplication.state
//  et app.frame attendent une réponse de testmanagerd qui n'arrive jamais hors
//  d'un test lancé par testmanagerd : c'était le blocage « Limite connue (3.8.0) »
//  du mode runner iCTRL. Les appels ci-dessus sont ceux de WebDriverAgent et du
//  projet Poki (session XCTest dans son propre processus, ESP-152), sans
//  XCUIApplication : ils fonctionnent depuis une app ordinaire autorisée.
//  Les classes XCTest/XCTestCore/XCUIAutomation de la DDI sont chargées
//  dynamiquement (aucun lien à la compilation) et chaque sélecteur critique est
//  vérifié (signature ABI) avant appel.
//

import Combine
import Darwin
import Foundation
import ObjectiveC
import UIKit

final class NotesUIAutomationError: LocalizedError {
    enum Kind { case unavailable, action }

    let kind: Kind
    let message: String

    init(_ message: String, kind: Kind = .action) {
        self.message = message
        self.kind = kind
    }

    var errorDescription: String? { message }
}

private final class NUASessionBox {
    let lock = NSLock()
    var session: AnyObject?
    var error: NSError?
}

private final class NUAErrorBox {
    let lock = NSLock()
    var error: NSError?
}

private final class NUAOpenBox {
    let lock = NSLock()
    var ok = false
    var error: NSError?
}

private final class NUADataBox {
    let lock = NSLock()
    var data: NSData?
    var error: NSError?
}

private final class NUAOutcome<T> {
    var value: T?
    var error: Error?
}

final class NotesUIAutomation: ObservableObject {
    static let shared = NotesUIAutomation()

    enum Phase: String {
        case idle
        case waitingDDI
        case opening
        case authorizing
        case ready
        case failed

        var title: String {
            switch self {
            case .idle: return "Arrêté"
            case .waitingDDI: return "DDI non montée — préparation…"
            case .opening: return "Ouverture de la session d'automatisation…"
            case .authorizing: return "Autorisation iOS (code de l'iPhone)…"
            case .ready: return "Prêt (moteur intégré)"
            case .failed: return "Échec — lis le diagnostic"
            }
        }

        var isBusy: Bool {
            switch self {
            case .waitingDDI, .opening, .authorizing: return true
            default: return false
            }
        }
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var lines: [String] = []
    @Published private(set) var lastError: String = ""

    /// Méthodes iCTRL exécutées par le moteur intégré.
    static let supportedMethods: Set<String> = [
        "tap", "double_tap", "long_press", "drag", "swipe", "scroll", "page", "page_down", "page_up", "type", "home",
        "launch_app", "activate_app", "terminate_app", "open_url", "open",
        "page_source", "ui_tree", "view_tree", "device_info", "screenshot",
    ]

    private static let elementTypeNames: [String] = [
        "Any", "Other", "Application", "Group", "Window", "Sheet", "Drawer", "Alert", "Dialog", "Button",
        "RadioButton", "RadioGroup", "CheckBox", "DisclosureTriangle", "PopUpButton", "ComboBox", "MenuButton",
        "ToolbarButton", "Popover", "Keyboard", "Key", "NavigationBar", "TabBar", "TabGroup", "Toolbar",
        "StatusBar", "Table", "TableRow", "TableColumn", "Outline", "OutlineRow", "Browser", "CollectionView",
        "Slider", "PageIndicator", "ProgressIndicator", "ActivityIndicator", "SegmentedControl", "Picker",
        "PickerWheel", "Switch", "Toggle", "Link", "Image", "Icon", "SearchField", "ScrollView", "ScrollBar",
        "StaticText", "TextField", "SecureTextField", "DatePicker", "TextView", "Menu", "MenuItem", "MenuBar",
        "MenuBarItem", "Map", "WebView", "IncrementArrow", "DecrementArrow", "Timeline", "RatingIndicator",
        "ValueIndicator", "SplitGroup", "Splitter", "RelevanceIndicator", "ColorWell", "HelpTag", "Matte",
        "DockItem", "Ruler", "RulerMarker", "Grid", "LevelIndicator", "Cell", "LayoutArea", "LayoutItem",
        "Handle", "Stepper", "Tab", "TouchBar", "StatusItem",
    ]

    // MARK: - État protégé (thread de préparation, fils d'appel, UI)

    private let stateCond = NSCondition()
    private var phaseValue: Phase = .idle
    private var _ready = false
    private var _starting = false
    private var _invalidated = false
    private var errorValue = ""
    private var _session: AnyObject?
    private var invalidationToken: AnyObject?
    private var automationEnabled = false
    private var storedLines: [String] = []
    private var axPatched = false
    private var axLoaded = false
    private var axLoadFailed = false
    private let axStateLock = NSLock()
    private var axInFlight = false
    private var quiescencePatched = false
    private var interactionBoundsApplied = false

    private let prepareQueue = DispatchQueue(label: "com.notes.uiautomation.prepare", qos: .userInitiated)
    private let opQueue = DispatchQueue(label: "com.notes.uiautomation.ops", qos: .userInitiated)
    private let axQueue = DispatchQueue(label: "com.notes.uiautomation.ax", qos: .userInitiated)

    // Maintien en arrière-plan (comme le runner XCTest : l'utilisateur passe
    // dans Safari pour utiliser /remote, Note's doit rester éveillé).
    private let assertionLock = NSLock()
    private var processAssertion: AnyObject?
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    private var originalSuspendIMP: IMP?
    private var suspendGuardInstalled = false
    private var backgroundAssertionLogged = false
    private var lastAssertionAttempt = Date.distantPast
    private var lifecycleObserver: NSObjectProtocol?

    private init() {}

    // MARK: - État lisible (RPC ictrl.status, diagnostic)

    var isReady: Bool {
        stateCond.lock()
        defer { stateCond.unlock() }
        return _ready && !_invalidated
    }

    var statusPhase: String {
        stateCond.lock()
        defer { stateCond.unlock() }
        return phaseValue.rawValue
    }

    var statusPhaseTitle: String {
        stateCond.lock()
        defer { stateCond.unlock() }
        return phaseValue.title
    }

    var statusError: String {
        stateCond.lock()
        defer { stateCond.unlock() }
        return errorValue
    }

    var isBusy: Bool {
        stateCond.lock()
        defer { stateCond.unlock() }
        return _starting || phaseValue.isBusy
    }

    var diagnosticText: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        var header = "Note's — diagnostic du moteur intégré (SP-1, tout dans Note's)\n"
        header += "Note's \(version) (\(build)) · iOS \(UIDevice.current.systemVersion) · PID \(getpid())\n"
        header += "Bundle : \(Bundle.main.bundleIdentifier ?? "inconnu")\n"
        header += "État : \(statusPhaseTitle)"
        if !statusError.isEmpty { header += " · \(statusError)" }
        return header + "\n\n" + storedLinesSnapshot().joined(separator: "\n")
    }

    // MARK: - Démarrage (bouton, RPC ictrl.start, ou premier appel ictrl.call)

    /// Démarre le moteur intégré. Sans effet s'il est déjà prêt ou en cours.
    func start() {
        requestStart()
    }

    private func requestStart() {
        stateCond.lock()
        if _ready && !_invalidated {
            stateCond.unlock()
            return
        }
        if _starting {
            stateCond.unlock()
            return
        }
        _starting = true
        errorValue = ""
        if _invalidated {
            _invalidated = false
            _session = nil
            invalidationToken = nil
            automationEnabled = false
            axLoaded = false
            axLoadFailed = false
        }
        let mounted = onMain { MountingProgress.shared.coolisMounted }
        phaseValue = mounted ? .opening : .waitingDDI
        let phaseNow = phaseValue
        stateCond.broadcast()
        stateCond.unlock()
        publishPhase(phaseNow)
        publishError("")
        log("moteur intégré : démarrage demandé (tout dans Note's, aucune app séparée).")
        prepareQueue.async { [weak self] in
            self?.waitForDDIThenPrepare()
        }
    }

    /// Garantit que le moteur est prêt, en attendant l'autorisation iOS au besoin.
    func ensureReady(timeout: TimeInterval) -> Bool {
        stateCond.lock()
        if _ready && !_invalidated {
            stateCond.unlock()
            return true
        }
        stateCond.unlock()
        requestStart()
        let deadline = Date().addingTimeInterval(timeout)
        stateCond.lock()
        defer { stateCond.unlock() }
        while !(_ready && !_invalidated) {
            if phaseValue == .failed && !_starting { break }
            if !stateCond.wait(until: deadline) { break }
        }
        return _ready && !_invalidated
    }

    private func waitForDDIThenPrepare() {
        var attempts = 0
        while !onMain({ MountingProgress.shared.coolisMounted }) {
            attempts += 1
            if attempts == 1 {
                log("DDI non montée : préparation du tunnel et montage demandés (LocalDevVPN connecté + fichier d'appairage importé dans Note's).")
                _ = ICTRLEngine.shared.prepareDDI()
            }
            if attempts >= 20 {
                finishFailure("DDI non montée après 60 s : appuie sur « Monter la DDI » (tunnel de Note's), puis relance le moteur intégré.", kind: .unavailable)
                return
            }
            Thread.sleep(forTimeInterval: 3.0)
        }
        prepare()
    }

    private func prepare() {
        updatePhase(.opening)
        prepareBackgroundExecution()
        log("moteur intégré : frameworks développeur (DDI)…")
        let frameworksOK = loadDeveloperFrameworks()
        let hasSessionClass = NSClassFromString("XCTRunnerDaemonSession") != nil
        let hasPaths = NSClassFromString("XCPointerEventPath") != nil && NSClassFromString("XCSynthesizedEventRecord") != nil
        guard frameworksOK, hasSessionClass, hasPaths else {
            finishFailure("frameworks d'automatisation incomplets (XCTRunnerDaemonSession=\(hasSessionClass), chemins tactiles=\(hasPaths)) — DDI montée ? Voir le diagnostic.", kind: .unavailable)
            return
        }
        patchQuiescenceIfNeeded()
        log("ouverture de la session d'automatisation (testmanagerd)…")
        let sessionStart = Date()
        guard let session = openDaemonSession() else {
            finishFailure("session d'automatisation impossible : testmanagerd n'a pas ouvert de session (voir les erreurs ci-dessus).", kind: .unavailable)
            return
        }
        stateCond.lock()
        _session = session
        stateCond.unlock()
        log("session d'automatisation ouverte en \(String(format: "%.2f", Date().timeIntervalSince(sessionStart))) s (\(openedWithOwnConnection ? "connexion propre" : "promesse partagée")).")
        registerInvalidationHandler(session)
        updatePhase(.authorizing)
        log("demande du mode Automation — iOS peut demander le code de l'iPhone (une seule fois par redémarrage)…")
        let automationStart = Date()
        let (enabled, automationError) = enableAutomation(session)
        let automationSeconds = String(format: "%.2f", Date().timeIntervalSince(automationStart))
        guard enabled else {
            let detail = automationError.map { "\($0.domain) \($0.code) : \($0.localizedDescription)" } ?? "aucune erreur retournée"
            finishFailure("autorisation d'automatisation refusée ou expirée (\(detail)) après \(automationSeconds) s. Relance le moteur intégré et réponds au code de l'iPhone.", kind: .unavailable)
            return
        }
        automationEnabled = true
        log("automation activée en \(automationSeconds) s — touchers, saisie et arbre passent par testmanagerd.")
        applyInteractionBounds()
        patchAccessibilityNotificationsIfNeeded()
        stateCond.lock()
        _starting = false
        _ready = true
        phaseValue = .ready
        errorValue = ""
        stateCond.broadcast()
        stateCond.unlock()
        publishPhase(.ready)
        publishError("")
        log("moteur intégré prêt : touchers, saisie et arbre exécutés par Note's lui-même (aucune app séparée).")
    }

    private func finishFailure(_ message: String, kind: NotesUIAutomationError.Kind) {
        stateCond.lock()
        _starting = false
        _ready = false
        phaseValue = .failed
        errorValue = message
        stateCond.broadcast()
        stateCond.unlock()
        publishPhase(.failed)
        publishError(message)
        log(message, error: true)
        releaseBackgroundExecution()
    }

    // MARK: - Appels (toujours hors du thread principal)

    func handles(_ method: String) -> Bool {
        Self.supportedMethods.contains(method.lowercased())
    }

    /// Appel synchrone (jamais depuis le thread principal). Au premier appel, ouvre
    /// la session et attend l'autorisation iOS (code de l'iPhone) jusqu'à 240 s.
    func call(method: String, params: [String: Any] = [:], timeout: TimeInterval = 45) throws -> Any {
        let name = method.lowercased()
        guard handles(name) else {
            throw NotesUIAutomationError("Moteur intégré : méthode « \(method) » non prise en charge (tap, double_tap, long_press, drag, swipe, scroll, page, type, home, launch_app, terminate_app, open_url, page_source, device_info, screenshot).")
        }
        if name == "device_info" {
            return deviceInfo()
        }
        guard isReady || ensureReady(timeout: 240) else {
            let message = statusError
            throw NotesUIAutomationError(message.isEmpty ? "Moteur intégré pas encore prêt — ouvre Note's, appuie sur « Démarrer le moteur intégré » et réponds au code de l'iPhone." : message, kind: .unavailable)
        }
        return try opQueue.sync {
            try perform(name, params: params, timeout: timeout)
        }
    }

    private func perform(_ method: String, params: [String: Any], timeout: TimeInterval) throws -> [String: Any] {
        switch method {
        case "tap": return try performTap(params)
        case "double_tap": return try performDoubleTap(params)
        case "long_press": return try performLongPress(params)
        case "drag": return try performDrag(params)
        case "swipe", "scroll": return try performSwipe(params, method: method)
        case "page", "page_down", "page_up": return try performPage(params, method: method)
        case "type": return try performType(params)
        case "home": return try performHome()
        case "launch_app", "activate_app": return try performLaunch(params)
        case "terminate_app": return try performTerminate(params)
        case "open_url", "open": return try performOpenURL(params)
        case "page_source", "ui_tree", "view_tree": return try performPageSource(params)
        case "screenshot": return try performScreenshot()
        default:
            throw NotesUIAutomationError("Moteur intégré : méthode « \(method) » non prise en charge.")
        }
    }

    // MARK: - device_info (taille en points, sans session)

    private func deviceInfo() -> [String: Any] {
        var bounds = CGRect.zero
        var nativeBounds = CGRect.zero
        var scale: CGFloat = 3
        var orientation = UIDeviceOrientation.unknown
        let read: () -> Void = {
            bounds = UIScreen.main.bounds
            nativeBounds = UIScreen.main.nativeBounds
            scale = UIScreen.main.scale
            orientation = UIDevice.current.orientation
        }
        if Thread.isMainThread { read() } else { DispatchQueue.main.sync(execute: read) }
        let label = orientation.isLandscape ? "landscape" : "portrait"
        return [
            "message": "Écran \(Int(bounds.width))×\(Int(bounds.height)) pt",
            "engine": "integrated",
            "point_width": Double(bounds.width),
            "point_height": Double(bounds.height),
            "pixel_width": Double(nativeBounds.width),
            "pixel_height": Double(nativeBounds.height),
            "width": Int(nativeBounds.width),
            "height": Int(nativeBounds.height),
            "scale": Double(scale),
            "orientation": label,
        ]
    }

    // MARK: - Touchers, appui long, glissement

    private func performTap(_ params: [String: Any]) throws -> [String: Any] {
        let p = try point(params, "x", "y")
        let record = try makeRecord("Note's tap")
        let path = try newTouchPath(at: p, offset: 0.0)
        try pressDown(path, at: 0.0)
        try liftUp(path, at: 0.05)
        try addPath(record, path)
        try synthesize(record, label: "toucher")
        log("👆 toucher (\(Int(p.x)), \(Int(p.y))) envoyé.")
        return ["message": "Toucher à (\(Int(p.x)), \(Int(p.y)))", "engine": "integrated"]
    }

    private func performLongPress(_ params: [String: Any]) throws -> [String: Any] {
        let p = try point(params, "x", "y")
        let requested = doubleValue(params["duration"]) ?? 0.8
        let duration = max(0.2, min(10.0, requested))
        let record = try makeRecord("Note's long press")
        let path = try newTouchPath(at: p, offset: 0.0)
        try pressDown(path, at: 0.0)
        // Échantillons immobiles toutes les 100 ms : le reconnaisseur d'appui
        // long de UIKit ne voit la persistance que si le toucher continue.
        var t = 0.1
        while t < duration - 0.01 {
            try move(path, to: p, at: t)
            t += 0.1
        }
        try liftUp(path, at: duration)
        try addPath(record, path)
        try synthesize(record, label: "appui long")
        let text = String(format: "%.1f", duration)
        log("👆 appui long (\(Int(p.x)), \(Int(p.y))) \(text) s envoyé.")
        return ["message": "Appui long à (\(Int(p.x)), \(Int(p.y))) (\(text) s)", "engine": "integrated"]
    }

    private func performDoubleTap(_ params: [String: Any]) throws -> [String: Any] {
        let p = try point(params, "x", "y")
        let record = try makeRecord("Note's double tap")
        let path = try newTouchPath(at: p, offset: 0.0)
        // Deux appuis dans un seul chemin, espacés de 70 ms (comme iCTRL) :
        // deux envois séparés dépassent la fenêtre du double toucher.
        try pressDown(path, at: 0.0)
        try liftUp(path, at: 0.05)
        try pressDown(path, at: 0.12)
        try liftUp(path, at: 0.17)
        try addPath(record, path)
        try synthesize(record, label: "double toucher")
        log("👆 double toucher (\(Int(p.x)), \(Int(p.y))) envoyé.")
        return ["message": "Double toucher à (\(Int(p.x)), \(Int(p.y)))", "engine": "integrated"]
    }

    private func performDrag(_ params: [String: Any]) throws -> [String: Any] {
        guard let fromX = firstDouble(params, ["from_x", "x1", "start_x"]),
              let fromY = firstDouble(params, ["from_y", "y1", "start_y"]),
              let toX = firstDouble(params, ["to_x", "x2", "end_x"]),
              let toY = firstDouble(params, ["to_y", "y2", "end_y"]),
              fromX.isFinite, fromY.isFinite, toX.isFinite, toY.isFinite else {
            throw NotesUIAutomationError("Glissement : paramètres from_x/from_y/to_x/to_y requis (points).")
        }
        let duration = max(0.05, min(10.0, firstDouble(params, ["duration"]) ?? 0.3))
        let hold = max(0.0, min(2.0, firstDouble(params, ["hold"]) ?? 0.05))
        try sendDrag(from: CGPoint(x: fromX, y: fromY), to: CGPoint(x: toX, y: toY), duration: duration, hold: hold, label: "glissement")
        log("👆 glissement (\(Int(fromX)), \(Int(fromY))) → (\(Int(toX)), \(Int(toY))) envoyé.")
        return ["message": "Glissement (\(Int(fromX)), \(Int(fromY))) → (\(Int(toX)), \(Int(toY)))", "engine": "integrated"]
    }

    /// Construit et envoie un glissement : appui, déplacement, maintien éventuel
    /// (échantillons immobiles avec micro-oscillation : des points identiques
    /// peuvent être fusionnés, sans eux le doigt part avec de l'élan), lever.
    private func sendDrag(from start: CGPoint, to end: CGPoint, duration: Double, hold: Double, label: String) throws {
        let record = try makeRecord("Note's drag")
        let path = try newTouchPath(at: start, offset: 0.0)
        try pressDown(path, at: 0.0)
        try move(path, to: end, at: duration)
        if hold >= 0.1 {
            var t = duration + 0.04
            var jitter = 0.3
            while t < duration + hold - 0.01 {
                try move(path, to: CGPoint(x: end.x, y: end.y + jitter), at: t)
                jitter = -jitter
                t += 0.04
            }
        }
        try liftUp(path, at: duration + hold)
        try addPath(record, path)
        try synthesize(record, label: label)
    }

    /// Glissement façon iCTRL : `direction` (up/down/left/right) + `distance`
    /// (points ; 100 pour swipe, 300 pour scroll) depuis `x`/`y` (centre de
    /// l'écran par défaut), `velocity` (fast/normal/slow) ; ou directement
    /// `from_x/from_y/to_x/to_y` comme `drag`.
    private func performSwipe(_ params: [String: Any], method: String) throws -> [String: Any] {
        if firstDouble(params, ["from_x", "x1", "start_x"]) != nil {
            return try performDrag(params)
        }
        let size = screenSizePoints()
        guard size.width > 0, size.height > 0 else {
            throw NotesUIAutomationError("Glissement : taille de l'écran indisponible.")
        }
        let start = CGPoint(x: firstDouble(params, ["x"]) ?? Double(size.width / 2),
                            y: firstDouble(params, ["y"]) ?? Double(size.height / 2))
        guard start.x.isFinite, start.y.isFinite else {
            throw NotesUIAutomationError("Glissement : coordonnées x/y invalides (points).")
        }
        let direction = ((params["direction"] as? String) ?? "up").lowercased()
        let defaultDistance: Double = method == "scroll" ? 300.0 : 100.0
        let distance = max(1.0, firstDouble(params, ["distance"]) ?? defaultDistance)
        var end = start
        switch direction {
        case "up": end.y -= CGFloat(distance)
        case "down": end.y += CGFloat(distance)
        case "left": end.x -= CGFloat(distance)
        case "right": end.x += CGFloat(distance)
        default:
            throw NotesUIAutomationError("Glissement : direction inconnue « \(direction) » (up, down, left, right).")
        }
        end.x = min(max(end.x, 0), size.width)
        end.y = min(max(end.y, 0), size.height)
        let duration: Double
        if let explicit = firstDouble(params, ["duration"]) {
            duration = max(0.05, min(10.0, explicit))
        } else {
            switch ((params["velocity"] as? String) ?? "normal").lowercased() {
            case "fast", "flick": duration = method == "scroll" ? 0.15 : 0.05
            case "slow", "precise": duration = 0.5
            default: duration = method == "scroll" ? 0.35 : 0.15
            }
        }
        let defaultHold: Double = method == "scroll" ? 0.12 : 0.05
        let hold = max(0.0, min(2.0, firstDouble(params, ["hold"]) ?? defaultHold))
        try sendDrag(from: start, to: end, duration: duration, hold: hold, label: "glissement")
        log("👆 glissement \(direction) (\(Int(start.x)), \(Int(start.y))) → (\(Int(end.x)), \(Int(end.y))) envoyé.")
        return ["message": "Glissement \(direction) (\(Int(start.x)), \(Int(start.y))) → (\(Int(end.x)), \(Int(end.y)))",
                "direction": direction,
                "from": ["x": Double(start.x), "y": Double(start.y)],
                "to": ["x": Double(end.x), "y": Double(end.y)],
                "engine": "integrated"]
    }

    /// Page façon iCTRL : `direction` down (défaut : le doigt monte, contenu
    /// suivant) ou up, `distance` en écrans (0,1 à 5 ; un écran = 66 % de la
    /// hauteur, pour que deux lectures se chevauchent d'un tiers), en glissements
    /// max 4 avec maintien final (pas d'élan).
    private func performPage(_ params: [String: Any], method: String) throws -> [String: Any] {
        let size = screenSizePoints()
        guard size.width > 0, size.height > 0 else {
            throw NotesUIAutomationError("Page : taille de l'écran indisponible.")
        }
        let h = Double(size.height)
        let cx = Double(size.width) / 2
        var goingDown: Bool
        if method == "page_up" { goingDown = false }
        else if method == "page_down" { goingDown = true }
        else { goingDown = ((params["direction"] as? String) ?? "down").lowercased() != "up" }
        let pages = max(0.1, min(5.0, firstDouble(params, ["distance"]) ?? 1.0))
        let duration = max(0.05, min(10.0, firstDouble(params, ["duration"]) ?? 0.35))
        let perDrag = h * 0.66
        let total = perDrag * pages
        var remaining = total
        var drags = 0
        let fromY = goingDown ? h * 0.78 : h * 0.22
        while remaining > 1, drags < 4 {
            let travel = min(remaining, perDrag)
            let endY = goingDown ? max(h * 0.12, fromY - travel) : min(h * 0.88, fromY + travel)
            try sendDrag(from: CGPoint(x: cx, y: fromY), to: CGPoint(x: cx, y: endY), duration: duration, hold: 0.25, label: "page")
            remaining -= travel
            drags += 1
        }
        let moved = max(0, total - remaining) / perDrag
        let movedText = String(format: "%.2g", moved)
        log("👆 page \(goingDown ? "suivante" : "précédente") (\(movedText) écran(s)) envoyée.")
        return ["message": "Page \(goingDown ? "vers le bas" : "vers le haut") (\(movedText) écran(s))", "moved_screens": moved, "engine": "integrated"]
    }

    /// Taille de l'écran en points, lue sur le fil principal (0 si indisponible).
    private func screenSizePoints() -> CGSize {
        onMain {
            let size = UIScreen.main.bounds.size
            return size.width > 0 && size.height > 0 ? size : CGSize.zero
        }
    }

    // MARK: - Saisie de texte

    private func performType(_ params: [String: Any]) throws -> [String: Any] {
        let text = (params["text"] as? String) ?? ""
        let submit = boolValue(params["submit"]) ?? false
        guard !text.isEmpty || submit else {
            throw NotesUIAutomationError("Saisie : paramètre text vide.")
        }
        if !text.isEmpty {
            try sendText(text, label: "saisie")
        }
        if submit {
            try sendText("\n", label: "touche Entrée")
        }
        let message = text.isEmpty
            ? "Touche Entrée envoyée"
            : "Texte écrit (\(text.count) caractère(s))" + (submit ? " + Entrée" : "")
        log("⌨️ \(message).")
        return ["message": message, "via": "integrated"]
    }

    private func sendText(_ text: String, label: String) throws {
        guard let cls = NSClassFromString("XCPointerEventPath") else {
            throw NotesUIAutomationError("XCPointerEventPath absent (frameworks d'automatisation non chargés).")
        }
        let initName = "initForTextInput"
        guard class_getInstanceMethod(cls, NSSelectorFromString(initName)) != nil,
              let raw = allocObject(cls), let types = methodTypes(raw, initName), matches(types, "@", []),
              let imp = instanceIMP(raw, initName) else {
            throw NotesUIAutomationError("Saisie : XCPointerEventPath(forTextInput:) indisponible sur cette version d'iOS.")
        }
        typealias Make = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
        guard let path = unsafeBitCast(imp, to: Make.self)(raw, NSSelectorFromString(initName))?.takeUnretainedValue() else {
            throw NotesUIAutomationError("Saisie : création du chemin de saisie impossible.")
        }
        try typeOnPath(path, text: text)
        let record = try makeRecord("Note's text")
        try addPath(record, path)
        try synthesize(record, label: label, timeout: max(10, 10 + Double(text.count) / 20))
    }

    private func typeOnPath(_ path: AnyObject, text: String) throws {
        let name = "typeText:atOffset:typingSpeed:shouldRedact:"
        guard let imp = instanceIMP(path, name), let types = methodTypes(path, name), types.count == 7 else {
            throw NotesUIAutomationError("Saisie : typeText:atOffset:typingSpeed:shouldRedact: indisponible sur cette version d'iOS.")
        }
        let returnType = types[0]
        let textType = types[3]
        let offsetType = types[4]
        let speedType = types[5]
        let boolType = types[6]
        guard returnType == "v", textType == "@", offsetType == "d",
              ["Q", "q"].contains(speedType), ["B", "c"].contains(boolType) else {
            throw NotesUIAutomationError("Saisie : signature de typeText:… inattendue sur cette version d'iOS (\(textType), \(offsetType), \(speedType), \(boolType)).")
        }
        let sel = NSSelectorFromString(name)
        let speed: UInt = 60
        if speedType == "Q" {
            typealias Fn = @convention(c) (AnyObject, Selector, NSString, Double, UInt, Bool) -> Void
            unsafeBitCast(imp, to: Fn.self)(path, sel, text as NSString, 0.0, speed, false)
        } else {
            typealias Fn = @convention(c) (AnyObject, Selector, NSString, Double, Int, Bool) -> Void
            unsafeBitCast(imp, to: Fn.self)(path, sel, text as NSString, 0.0, Int(speed), false)
        }
    }

    // MARK: - Maison, apps, liens

    private func performHome() throws -> [String: Any] {
        var failureDetail: String?
        var pressSent = false
        // 1) Bouton Maison public de XCTest (comme iCTRL) : XCUIDevice.shared.press(.home).
        if let deviceCls = NSClassFromString("XCUIDevice"), let device = callClassObject(deviceCls, "sharedDevice"),
           let imp = instanceIMP(device, "press:"), let types = methodTypes(device, "press:"),
           types.count == 4, types[0] == "v", ["q", "Q", "i", "I"].contains(types[3]) {
            let sel = NSSelectorFromString("press:")
            switch types[3] {
            case "q":
                typealias Fn = @convention(c) (AnyObject, Selector, Int64) -> Void
                unsafeBitCast(imp, to: Fn.self)(device, sel, 0)
            case "Q":
                typealias Fn = @convention(c) (AnyObject, Selector, UInt64) -> Void
                unsafeBitCast(imp, to: Fn.self)(device, sel, 0)
            case "i":
                typealias Fn = @convention(c) (AnyObject, Selector, Int32) -> Void
                unsafeBitCast(imp, to: Fn.self)(device, sel, 0)
            default:
                typealias Fn = @convention(c) (AnyObject, Selector, UInt32) -> Void
                unsafeBitCast(imp, to: Fn.self)(device, sel, 0)
            }
            pressSent = true
            let springPid = axClient().flatMap { callObject($0, "systemApplication") }.flatMap { elementPID($0) } ?? 0
            for _ in 0..<12 {
                usleep(100_000)
                if springPid > 0, frontmostPID() == springPid {
                    log("🏠 bouton Maison (XCUIDevice.press(.home)) : écran d'accueil atteint.")
                    return ["message": "Retour à l'écran d'accueil", "foreground_app": "com.apple.springboard", "method": "home-button"]
                }
            }
            log("🏠 bouton Maison envoyé, SpringBoard pas encore au premier plan — activation directe de SpringBoard.")
        }
        // 2) Activer SpringBoard comme une app (WebDriverAgent, iCTRL) : le
        // changement de premier plan ne dépend pas de la synthèse du bouton,
        // qui reste sans effet sur les iPhone sans bouton physique (iOS 26/27).
        do {
            if let failure = try launchAppViaDaemon("com.apple.springboard", timeout: 6) {
                failureDetail = joinDetail(failureDetail, failure)
            } else {
                usleep(150_000)
                log("🏠 SpringBoard activé (testmanagerd).")
                return ["message": "Retour à l'écran d'accueil", "foreground_app": "com.apple.springboard", "method": "activate-springboard"]
            }
        } catch {
            failureDetail = joinDetail(failureDetail, error.localizedDescription)
        }
        // 3) Événement bouton (XCDeviceEvent) — conservé comme secours.
        if let eventCls = NSClassFromString("XCDeviceEvent"),
           let makeImp = classIMP(eventCls, "deviceEventWithPage:usage:duration:"),
           let makeTypes = methodTypes(eventCls as AnyObject, "deviceEventWithPage:usage:duration:"),
           matches(makeTypes, "@", ["I", "I", "d"]),
           let deviceCls = NSClassFromString("XCUIDevice"), let device = callClassObject(deviceCls, "sharedDevice"),
           let performImp = instanceIMP(device, "performDeviceEvent:error:"),
           let performTypes = methodTypes(device, "performDeviceEvent:error:"),
           performTypes.count == 5,
           performTypes[3] == "@",
           performTypes[4] == "^@",
           ["B", "c"].contains(performTypes[0]) {
            typealias Make = @convention(c) (AnyObject, Selector, UInt32, UInt32, Double) -> Unmanaged<AnyObject>?
            let makeSel = NSSelectorFromString("deviceEventWithPage:usage:duration:")
            if let event = unsafeBitCast(makeImp, to: Make.self)(eventCls as AnyObject, makeSel, 0x0C, 0x40, 0.1)?.takeUnretainedValue() {
                typealias Perform = @convention(c) (AnyObject, Selector, AnyObject, AutoreleasingUnsafeMutablePointer<NSError?>?) -> Bool
                var error: NSError?
                let ok = unsafeBitCast(performImp, to: Perform.self)(device, NSSelectorFromString("performDeviceEvent:error:"), event, &error)
                if ok {
                    log("🏠 bouton Maison envoyé (XCDeviceEvent 0x0C/0x40).")
                    return ["message": "Retour à l'écran d'accueil", "foreground_app": "com.apple.springboard", "method": "device-event"]
                }
                failureDetail = joinDetail(failureDetail, error?.localizedDescription ?? "performDeviceEvent refusé")
            }
        }
        // 4) LSApplicationWorkspace.
        if workspaceOpen("com.apple.springboard") {
            log("🏠 SpringBoard ouvert (LSApplicationWorkspace).")
            return ["message": "Retour à l'écran d'accueil", "foreground_app": "com.apple.springboard", "method": "workspace"]
        }
        if pressSent {
            log("🏠 bouton Maison envoyé (vérification impossible) — retour considéré comme demandé.")
            return ["message": "Retour à l'écran d'accueil", "foreground_app": "com.apple.springboard", "method": "home-button"]
        }
        throw NotesUIAutomationError("Maison : iOS a refusé ou n'a pas répondu (\(failureDetail ?? "aucune erreur retournée")) — vérifie que l'écran n'est pas verrouillé.")
    }

    private func performLaunch(_ params: [String: Any]) throws -> [String: Any] {
        guard let bundle = stringValue(params["bundle_id"]) ?? stringValue(params["bundleId"]), !bundle.isEmpty else {
            throw NotesUIAutomationError("launch_app : paramètre bundle_id requis (ex. com.apple.Preferences).")
        }
        do {
            if let failure = try launchAppViaDaemon(bundle, timeout: 12) {
                throw NotesUIAutomationError("Lancement de \(bundle) refusé : \(failure)")
            }
            log("🚀 lancement de \(bundle) (testmanagerd).")
            return ["message": "Lancement de \(bundle)", "bundle_id": bundle, "method": "daemon"]
        } catch {
            if workspaceOpen(bundle) {
                log("🚀 lancement de \(bundle) (LSApplicationWorkspace).")
                return ["message": "Lancement de \(bundle)", "bundle_id": bundle, "method": "workspace"]
            }
            throw error
        }
    }

    private func performTerminate(_ params: [String: Any]) throws -> [String: Any] {
        guard let bundle = stringValue(params["bundle_id"]) ?? stringValue(params["bundleId"]), !bundle.isEmpty else {
            throw NotesUIAutomationError("terminate_app : paramètre bundle_id requis.")
        }
        if let failure = try terminateAppViaDaemon(bundle, timeout: 10) {
            throw NotesUIAutomationError("Arrêt de \(bundle) refusé : \(failure)")
        }
        log("⏹ arrêt de \(bundle) (testmanagerd).")
        return ["message": "Arrêt de \(bundle)", "bundle_id": bundle]
    }

    private func performOpenURL(_ params: [String: Any]) throws -> [String: Any] {
        guard let raw = (params["url"] as? String) ?? (params["text"] as? String), !raw.isEmpty else {
            throw NotesUIAutomationError("open_url : paramètre url requis (ex. https://example.com).")
        }
        guard let url = URL(string: raw) else {
            throw NotesUIAutomationError("Lien invalide : « \(raw) ».")
        }
        var opened = false
        var detail = ""
        if let session = currentSession() {
            let name = "openDefaultApplicationForURL:completion:"
            if let imp = instanceIMP(session, name), let types = methodTypes(session, name), matches(types, "v", ["@", "@?"]) {
                typealias Completion = @convention(block) (Bool, NSError?) -> Void
                typealias Fn = @convention(c) (AnyObject, Selector, NSURL, Completion) -> Void
                let semaphore = DispatchSemaphore(value: 0)
                let box = NUAOpenBox()
                let completion: Completion = { result, error in
                    box.lock.lock()
                    box.ok = result && error == nil
                    box.error = error
                    box.lock.unlock()
                    semaphore.signal()
                }
                unsafeBitCast(imp, to: Fn.self)(session, NSSelectorFromString(name), url as NSURL, completion)
                if semaphore.wait(timeout: .now() + 6.0) == .timedOut {
                    detail = "délai dépassé (6 s)"
                } else {
                    box.lock.lock()
                    opened = box.ok
                    detail = box.error?.localizedDescription ?? ""
                    box.lock.unlock()
                }
            }
        }
        if !opened { opened = workspaceOpenURL(url) }
        guard opened else {
            throw NotesUIAutomationError("Impossible d'ouvrir « \(raw) »" + (detail.isEmpty ? "." : " (\(detail))."))
        }
        usleep(150_000)
        log("🔗 lien ouvert : \(raw)")
        return ["message": "Lien ouvert : \(url.scheme ?? "")://…", "engine": "integrated"]
    }

    private func launchAppViaDaemon(_ bundle: String, timeout: TimeInterval) throws -> String? {
        guard let session = currentSession(), let proxy = callObject(session, "daemonProxy") else {
            throw NotesUIAutomationError("testmanagerd : session ou daemonProxy absent.")
        }
        let name = "_XCT_launchApplicationWithBundleID:arguments:environment:completion:"
        guard let imp = instanceIMP(proxy, name), let types = methodTypes(proxy, name),
              matches(types, "v", ["@", "@", "@", "@?"]) else {
            throw NotesUIAutomationError("testmanagerd : lancement d'app indisponible sur cette version d'iOS.")
        }
        typealias Completion = @convention(block) (NSError?) -> Void
        typealias Fn = @convention(c) (AnyObject, Selector, NSString, NSArray, NSDictionary, Completion) -> Void
        let semaphore = DispatchSemaphore(value: 0)
        let box = NUAErrorBox()
        let completion: Completion = { error in
            box.lock.lock()
            box.error = error
            box.lock.unlock()
            semaphore.signal()
        }
        unsafeBitCast(imp, to: Fn.self)(proxy, NSSelectorFromString(name), bundle as NSString, NSArray(), NSDictionary(), completion)
        if semaphore.wait(timeout: .now() + timeout) == .timedOut {
            throw NotesUIAutomationError("testmanagerd n'a pas répondu au lancement de \(bundle) en \(Int(timeout)) s.")
        }
        box.lock.lock()
        let failure = box.error
        box.lock.unlock()
        return failure?.localizedDescription
    }

    private func terminateAppViaDaemon(_ bundle: String, timeout: TimeInterval) throws -> String? {
        guard let session = currentSession(), let proxy = callObject(session, "daemonProxy") else {
            throw NotesUIAutomationError("testmanagerd : session ou daemonProxy absent.")
        }
        let name = "_XCT_terminateApplicationWithBundleID:completion:"
        guard let imp = instanceIMP(proxy, name), let types = methodTypes(proxy, name),
              matches(types, "v", ["@", "@?"]) else {
            throw NotesUIAutomationError("testmanagerd : arrêt d'app indisponible sur cette version d'iOS.")
        }
        typealias Completion = @convention(block) (NSError?) -> Void
        typealias Fn = @convention(c) (AnyObject, Selector, NSString, Completion) -> Void
        let semaphore = DispatchSemaphore(value: 0)
        let box = NUAErrorBox()
        let completion: Completion = { error in
            box.lock.lock()
            box.error = error
            box.lock.unlock()
            semaphore.signal()
        }
        unsafeBitCast(imp, to: Fn.self)(proxy, NSSelectorFromString(name), bundle as NSString, completion)
        if semaphore.wait(timeout: .now() + timeout) == .timedOut {
            throw NotesUIAutomationError("testmanagerd n'a pas répondu à l'arrêt de \(bundle) en \(Int(timeout)) s.")
        }
        box.lock.lock()
        let failure = box.error
        box.lock.unlock()
        return failure?.localizedDescription
    }

    private func loadLSWorkspaceIfNeeded() {
        if NSClassFromString("LSApplicationWorkspace") != nil { return }
        for path in [
            "/System/Library/PrivateFrameworks/MobileCoreServices.framework/MobileCoreServices",
            "/System/Library/PrivateFrameworks/CoreServicesInternal.framework/CoreServicesInternal",
        ] {
            _ = dlopen(path, RTLD_NOW | RTLD_GLOBAL)
        }
    }

    private func workspaceOpen(_ bundle: String) -> Bool {
        loadLSWorkspaceIfNeeded()
        guard let wsCls = NSClassFromString("LSApplicationWorkspace"), let ws = callClassObject(wsCls, "defaultWorkspace"),
              let imp = instanceIMP(ws, "openApplicationWithBundleID:") else { return false }
        typealias Fn = @convention(c) (AnyObject, Selector, NSString) -> Bool
        return unsafeBitCast(imp, to: Fn.self)(ws, NSSelectorFromString("openApplicationWithBundleID:"), bundle as NSString)
    }

    private func workspaceOpenURL(_ url: URL) -> Bool {
        loadLSWorkspaceIfNeeded()
        guard let wsCls = NSClassFromString("LSApplicationWorkspace"), let ws = callClassObject(wsCls, "defaultWorkspace") else { return false }
        if let imp = instanceIMP(ws, "openSensitiveURL:withOptions:") {
            typealias Fn = @convention(c) (AnyObject, Selector, NSURL, NSDictionary?) -> Bool
            if unsafeBitCast(imp, to: Fn.self)(ws, NSSelectorFromString("openSensitiveURL:withOptions:"), url as NSURL, nil) { return true }
        }
        if let imp = instanceIMP(ws, "openURL:") {
            typealias Fn = @convention(c) (AnyObject, Selector, NSURL) -> Bool
            if unsafeBitCast(imp, to: Fn.self)(ws, NSSelectorFromString("openURL:"), url as NSURL) { return true }
        }
        return false
    }

    // MARK: - Capture d'écran (testmanagerd, puis XCUIScreen en secours)

    private func performScreenshot() throws -> [String: Any] {
        var failureDetail = "session ou daemonProxy absent"
        if let session = currentSession(), let proxy = callObject(session, "daemonProxy") {
            var display: Int64 = 0
            if let screenCls = NSClassFromString("XCUIScreen"), let screen = callClassObject(screenCls, "mainScreen"),
               let imp = instanceIMP(screen, "displayID"), let types = methodTypes(screen, "displayID"),
               let displayType = types.first, ["q", "Q"].contains(displayType) {
                typealias Fn = @convention(c) (AnyObject, Selector) -> Int64
                display = unsafeBitCast(imp, to: Fn.self)(screen, NSSelectorFromString("displayID"))
            }
            let name = "_XCT_requestScreenshotOfScreenWithID:withRect:uti:compressionQuality:withReply:"
            if let imp = instanceIMP(proxy, name), let types = methodTypes(proxy, name), types.count == 8 {
                let args = Array(types[3...7])
                let rectType = "{CGRect={CGPoint=dd}{CGSize=dd}}"
                if ["q", "Q"].contains(args[0]), args[1] == rectType, args[2] == "@", args[3] == "d", types[0] == "v" {
                    typealias Reply = @convention(block) (NSData?, NSError?) -> Void
                    typealias Fn = @convention(c) (AnyObject, Selector, Int64, CGRect, NSString, Double, Reply) -> Void
                    let semaphore = DispatchSemaphore(value: 0)
                    let box = NUADataBox()
                    let reply: Reply = { data, error in
                        box.lock.lock()
                        box.data = data
                        box.error = error
                        box.lock.unlock()
                        semaphore.signal()
                    }
                    unsafeBitCast(imp, to: Fn.self)(proxy, NSSelectorFromString(name), display, CGRect.null, "public.jpeg" as NSString, 0.7, reply)
                    if semaphore.wait(timeout: .now() + 2.5) == .timedOut {
                        failureDetail = "testmanagerd n'a pas répondu en 2,5 s"
                    } else {
                        box.lock.lock()
                        let data = box.data
                        let failure = box.error
                        box.lock.unlock()
                        if let data, !data.isEmpty {
                            let bytes = data as Data
                            return [
                                "message": "Capture \(bytes.count) octets (JPEG)",
                                "format": "jpeg",
                                "bytes": bytes.count,
                                "image_base64": bytes.base64EncodedString(),
                                "jpeg_base64": bytes.base64EncodedString(),
                                "engine": "integrated",
                                "method": "daemon",
                            ]
                        }
                        failureDetail = failure?.localizedDescription ?? "réponse vide"
                    }
                } else {
                    failureDetail = "signature de capture inattendue sur cette version d'iOS (\(args.joined(separator: ", ")))"
                }
            } else {
                failureDetail = "sélecteur de capture absent du daemonProxy"
            }
        }
        if let shot = screenScreenshotData() {
            log("📸 capture d'écran XCUIScreen (\(shot.data.count) octets, \(shot.format)).")
            return [
                "message": "Capture \(shot.data.count) octets (\(shot.format == "png" ? "PNG" : "JPEG"))",
                "format": shot.format,
                "bytes": shot.data.count,
                "image_base64": shot.data.base64EncodedString(),
                "engine": "integrated",
                "method": "xcUIScreen",
            ]
        }
        throw NotesUIAutomationError("Capture impossible : \(failureDetail) ; XCUIScreen.main.screenshot() indisponible.")
    }

    /// Capture de secours par XCUIScreen.main.screenshot() (lue sur le fil
    /// principal, comme iCTRL et Poki : PNG si fourni, sinon JPEG de l'image).
    private func screenScreenshotData() -> (data: Data, format: String)? {
        let read: () -> AnyObject? = {
            guard let cls = NSClassFromString("XCUIScreen"), let screen = self.callClassObject(cls, "mainScreen") else { return nil }
            return self.callObject(screen, "screenshot")
        }
        let shot: AnyObject? = Thread.isMainThread ? read() : DispatchQueue.main.sync(execute: read)
        guard let shot else { return nil }
        if let data = callReturnsObject(shot, "pngRepresentation") as? Data, !data.isEmpty {
            return (data, "png")
        }
        if let data = callReturnsObject(shot, "PNGRepresentation") as? Data, !data.isEmpty {
            return (data, "png")
        }
        if let image = callReturnsObject(shot, "image") as? UIImage {
            if let png = image.pngData() { return (png, "png") }
            if let jpeg = image.jpegData(compressionQuality: 0.7) { return (jpeg, "jpeg") }
        }
        return nil
    }

    // MARK: - Arbre d'accessibilité (XCAXClient_iOS via XCUIDevice.accessibilityInterface)

    /// Interface d'accessibilité XCTest (via XCUIDevice, comme Poki et iCTRL).
    private func axClient() -> AnyObject? {
        if let deviceCls = NSClassFromString("XCUIDevice"), let device = callClassObject(deviceCls, "sharedDevice"),
           let ax = callObject(device, "accessibilityInterface") {
            return ax
        }
        return NSClassFromString("XCAXClient_iOS").flatMap { callClassObject($0, "sharedClient") }
    }

    /// PID de l'app au premier plan d'après activeApplications (0 si inconnu).
    private func frontmostPID() -> Int32 {
        guard let ax = axClient(), let apps = callObject(ax, "activeApplications") as? NSArray else { return 0 }
        for item in apps {
            let element = item as AnyObject
            guard let pid = elementPID(element), pid > 0 else { continue }
            if kill(pid, 0) == 0 || errno != ESRCH { return pid }
        }
        return 0
    }

    private func performPageSource(_ params: [String: Any]) throws -> [String: Any] {
        let maxElements = max(50, min(1500, Int(doubleValue(params["max_elements"]) ?? 400)))
        let maxDepth = max(2, min(40, Int(doubleValue(params["max_depth"]) ?? 20)))
        // Une seule lecture à la fois : si la précédente n'a toujours pas
        // répondu (serveur AX bloqué), une nouvelle attendrait derrière elle
        // puis échouerait aussi — on refuse tout de suite.
        axStateLock.lock()
        if axInFlight {
            axStateLock.unlock()
            throw NotesUIAutomationError("arbre d'accessibilité : une lecture précédente n'a pas encore répondu — réessaie dans un instant (les gestes restent disponibles).")
        }
        axInFlight = true
        axStateLock.unlock()
        let semaphore = DispatchSemaphore(value: 0)
        let outcome = NUAOutcome<[String: Any]>()
        axQueue.async { [weak self] in
            defer {
                if let self {
                    self.axStateLock.lock()
                    self.axInFlight = false
                    self.axStateLock.unlock()
                }
                semaphore.signal()
            }
            do {
                guard let self else { throw NotesUIAutomationError("Moteur libéré.") }
                outcome.value = try self.snapshotSource(maxElements: maxElements, maxDepth: maxDepth)
                outcome.error = nil
            } catch {
                outcome.error = error
            }
        }
        if semaphore.wait(timeout: .now() + 10.0) == .timedOut {
            throw NotesUIAutomationError("arbre d'accessibilité : l'appareil n'a pas répondu en 10 s (réessaie ; les gestes restent disponibles).")
        }
        if let error = outcome.error { throw error }
        guard let value = outcome.value else {
            throw NotesUIAutomationError("arbre d'accessibilité : réponse vide.")
        }
        return value
    }

    private func snapshotSource(maxElements: Int, maxDepth: Int) throws -> [String: Any] {
        guard let deviceCls = NSClassFromString("XCUIDevice"), let device = callClassObject(deviceCls, "sharedDevice") else {
            throw NotesUIAutomationError("Arbre : XCUIDevice absent.")
        }
        let ax = callObject(device, "accessibilityInterface")
            ?? NSClassFromString("XCAXClient_iOS").flatMap { callClassObject($0, "sharedClient") }
        guard let ax else {
            throw NotesUIAutomationError("Arbre : interface d'accessibilité indisponible (moteur prêt ? autorisation iOS donnée ?).")
        }
        if !axLoaded && !axLoadFailed {
            let name = "loadAccessibility:"
            if let imp = instanceIMP(ax, name), let types = methodTypes(ax, name), types.count == 4 {
                typealias Fn = @convention(c) (AnyObject, Selector, AutoreleasingUnsafeMutablePointer<NSError?>?) -> Bool
                var error: NSError?
                let ok = unsafeBitCast(imp, to: Fn.self)(ax, NSSelectorFromString(name), &error)
                if ok {
                    axLoaded = true
                } else {
                    axLoadFailed = true
                    log("arbre : loadAccessibility a échoué (\(error?.localizedDescription ?? "sans détail")) — essai direct.", error: true)
                }
            } else {
                axLoadFailed = true
            }
        }
        let active = objectArray(callObject(ax, "activeApplications")).filter { (elementPID($0) ?? 0) > 0 }
        guard !active.isEmpty else {
            throw NotesUIAutomationError("Arbre : aucune application active (écran verrouillé ?).")
        }
        let target = pickTarget(ax: ax, active: active)
        let attributes = snapshotAttributes()
        let requestName = "requestSnapshotForElement:attributes:parameters:error:"
        guard let imp = instanceIMP(ax, requestName), let types = methodTypes(ax, requestName),
              matches(types, "@", ["@", "@", "@", "^@"]) else {
            throw NotesUIAutomationError("Arbre : requestSnapshotForElement:… indisponible sur cette version d'iOS.")
        }
        var base: [String: Any] = [:]
        if let defaults = callObject(ax, "defaultParameters") as? NSDictionary {
            for (key, value) in defaults { if let key = key as? String { base[key] = value } }
        }
        typealias Fn = @convention(c) (AnyObject, Selector, AnyObject, NSArray, NSDictionary, AutoreleasingUnsafeMutablePointer<NSError?>?) -> Unmanaged<AnyObject>?
        // Un serveur AX chargé peut refuser une profondeur : chaque profondeur plus
        // petite est tentée une fois (comme Poki) avant de déclarer l'arbre indisponible.
        var depths: [Int] = []
        for candidate in [maxDepth, 24, 12, 6] where candidate >= 2 && candidate <= maxDepth && !depths.contains(candidate) {
            depths.append(candidate)
        }
        var root: AnyObject?
        var lastFailure = ""
        for depth in depths {
            var query = base
            query["maxDepth"] = depth
            query["maxChildren"] = maxElements
            query["maxArrayCount"] = maxElements
            query["traverseFromParentsToChildren"] = true
            var error: NSError?
            if let result = unsafeBitCast(imp, to: Fn.self)(ax, NSSelectorFromString(requestName), target, attributes as NSArray, query as NSDictionary, &error)?.takeUnretainedValue() {
                root = callObject(result, "_rootElementSnapshot") ?? callObject(result, "rootElementSnapshot") ?? result
                if root != nil { break }
                lastFailure = "instantané vide"
            } else {
                lastFailure = error?.localizedDescription ?? "sans détail"
            }
        }
        guard let root else {
            throw NotesUIAutomationError("Arbre : testmanagerd n'a pas renvoyé d'instantané (\(lastFailure)).")
        }
        var count = 0
        let text = renderTree(root, depth: 0, maxDepth: maxDepth, cap: maxElements, count: &count)
        return [
            "source": text,
            "total_returned": count,
            "message": "\(count) élément(s) d'accessibilité",
            "engine": "integrated",
        ]
    }

    private func snapshotAttributes() -> [AnyObject] {
        let keyPaths: [NSString] = ["elementType", "identifier", "label", "value", "placeholderValue", "frame", "enabled", "selected", "hasFocus", "hasKeyboardFocus", "children"]
        let fallback: [AnyObject] = keyPaths.map { $0 as AnyObject }
        guard let cls = NSClassFromString("XCElementSnapshot") else { return fallback }
        let name = "axAttributesForElementSnapshotKeyPaths:isMacOS:"
        guard let imp = classIMP(cls, name), let types = methodTypes(cls as AnyObject, name),
              types.count == 5, types[0] == "@", types[3] == "@" else { return fallback }
        typealias Fn = @convention(c) (AnyObject, Selector, NSArray, Bool) -> Unmanaged<AnyObject>?
        guard let mapped = unsafeBitCast(imp, to: Fn.self)(cls as AnyObject, NSSelectorFromString(name), keyPaths as NSArray, false)?.takeUnretainedValue() else {
            return fallback
        }
        if let array = mapped as? NSArray {
            let list = objectArray(array)
            if !list.isEmpty { return list }
        }
        if let set = mapped as? NSSet {
            let list = objectArray(set.allObjects as AnyObject)
            if !list.isEmpty { return list }
        }
        return fallback
    }

    private func elementPID(_ element: AnyObject) -> Int32? {
        for name in ["processIdentifier", "pid"] {
            if let value = callReturnsInt64(element, name) { return Int32(truncatingIfNeeded: value) }
        }
        return nil
    }

    /// App cible de l'arbre : celle sous le centre de l'écran (testmanagerd), sinon la
    /// première app active qui n'est ni Note's ni SpringBoard (comme Poki).
    private func pickTarget(ax: AnyObject, active: [AnyObject]) -> AnyObject {
        let own = Int32(getpid())
        let springPid = callObject(ax, "systemApplication").flatMap { elementPID($0) }
        if let hit = hitTestElement(ax), let pid = elementPID(hit), pid > 0,
           let match = active.first(where: { elementPID($0) == pid }) {
            return match
        }
        let nonOwn = active.filter { elementPID($0) != own }
        if let front = nonOwn.first(where: { springPid == nil || elementPID($0) != springPid }) { return front }
        if let other = nonOwn.first { return other }
        return active.first(where: { elementPID($0) == own }) ?? active[0]
    }

    private func hitTestElement(_ ax: AnyObject) -> AnyObject? {
        let name = "accessibilityElementForElementAtPoint:error:"
        guard let imp = instanceIMP(ax, name), let types = methodTypes(ax, name),
              matches(types, "@", ["{CGPoint=dd}", "^@"]) else { return nil }
        let size = screenSizePoints()
        guard size.width > 0, size.height > 0 else { return nil }
        let point = CGPoint(x: size.width / 2, y: size.height / 2)
        typealias Fn = @convention(c) (AnyObject, Selector, CGPoint, AutoreleasingUnsafeMutablePointer<NSError?>?) -> Unmanaged<AnyObject>?
        var error: NSError?
        return unsafeBitCast(imp, to: Fn.self)(ax, NSSelectorFromString(name), point, &error)?.takeUnretainedValue()
    }

    private func renderTree(_ node: AnyObject, depth: Int, maxDepth: Int, cap: Int, count: inout Int) -> String {
        if count >= cap { return "" }
        count += 1
        let type = elementTypeName(callReturnsInt64(node, "elementType") ?? 1)
        var attrs = ""
        if let identifier = nonEmptyString(callReturnsObject(node, "identifier")) {
            attrs += " identifier=\"\(xmlEscape(identifier))\""
        }
        if let label = nonEmptyString(callReturnsObject(node, "label")) {
            attrs += " label=\"\(xmlEscape(label))\""
        }
        if let value = nonEmptyString(callReturnsObject(node, "value")) {
            attrs += " value=\"\(xmlEscape(value))\""
        }
        if let placeholder = nonEmptyString(callReturnsObject(node, "placeholderValue")) {
            attrs += " placeholder=\"\(xmlEscape(placeholder))\""
        }
        if callReturnsBool(node, "hasKeyboardFocus") == true || callReturnsBool(node, "hasFocus") == true {
            attrs += " focused=\"true\""
        }
        if let frame = callReturnsCGRect(node, "frame"), !frame.isNull, !frame.isInfinite {
            attrs += " x=\"\(Int(frame.origin.x.rounded()))\" y=\"\(Int(frame.origin.y.rounded()))\""
            attrs += " width=\"\(Int(frame.size.width.rounded()))\" height=\"\(Int(frame.size.height.rounded()))\""
        }
        var line = String(repeating: "  ", count: depth) + "<\(type)\(attrs)"
        let children = objectArray(callReturnsObject(node, "children"))
        if children.isEmpty || depth >= maxDepth || count >= cap {
            line += children.isEmpty ? "/>" : "/> <!-- \(children.count) enfant(s) masqué(s) -->"
            return line
        }
        var parts = [line + ">"]
        for child in children {
            if count >= cap { break }
            let rendered = renderTree(child, depth: depth + 1, maxDepth: maxDepth, cap: cap, count: &count)
            if !rendered.isEmpty { parts.append(rendered) }
        }
        parts.append(String(repeating: "  ", count: depth) + "</\(type)>")
        return parts.joined(separator: "\n")
    }

    private func objectArray(_ value: AnyObject?) -> [AnyObject] {
        guard let value, let array = value as? NSArray else { return [] }
        var result: [AnyObject] = []
        result.reserveCapacity(array.count)
        for item in array { result.append(item as AnyObject) }
        return result
    }

    private func elementTypeName(_ value: Int64) -> String {
        let index = Int(value)
        return index >= 0 && index < Self.elementTypeNames.count ? Self.elementTypeNames[index] : "Other"
    }

    private func nonEmptyString(_ value: AnyObject?) -> String? {
        if let string = value as? String, !string.isEmpty { return string }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    private func xmlEscape(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count + 8)
        for character in text.unicodeScalars {
            switch character {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "\n": out += "&#10;"
            default:
                if character.value >= 0x20 { out.unicodeScalars.append(character) }
            }
        }
        return out
    }

    // MARK: - Lecture de l'instantané (XCElementSnapshot) sans exception

    private func callReturnsObject(_ target: AnyObject, _ name: String) -> AnyObject? {
        guard let imp = instanceIMP(target, name), let types = methodTypes(target, name),
              types.first == "@" else { return nil }
        typealias Fn = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
        return unsafeBitCast(imp, to: Fn.self)(target, NSSelectorFromString(name))?.takeUnretainedValue()
    }

    private func callReturnsInt64(_ target: AnyObject, _ name: String) -> Int64? {
        guard let imp = instanceIMP(target, name), let types = methodTypes(target, name), let type = types.first else { return nil }
        let sel = NSSelectorFromString(name)
        switch type {
        case "q":
            typealias Fn = @convention(c) (AnyObject, Selector) -> Int64
            return unsafeBitCast(imp, to: Fn.self)(target, sel)
        case "Q":
            typealias Fn = @convention(c) (AnyObject, Selector) -> UInt64
            return Int64(bitPattern: unsafeBitCast(imp, to: Fn.self)(target, sel))
        case "i":
            typealias Fn = @convention(c) (AnyObject, Selector) -> Int32
            return Int64(unsafeBitCast(imp, to: Fn.self)(target, sel))
        case "I":
            typealias Fn = @convention(c) (AnyObject, Selector) -> UInt32
            return Int64(unsafeBitCast(imp, to: Fn.self)(target, sel))
        default:
            return nil
        }
    }

    private func callReturnsCGRect(_ target: AnyObject, _ name: String) -> CGRect? {
        guard let imp = instanceIMP(target, name), let types = methodTypes(target, name),
              (types.first ?? "").hasPrefix("{CGRect") else { return nil }
        typealias Fn = @convention(c) (AnyObject, Selector) -> CGRect
        return unsafeBitCast(imp, to: Fn.self)(target, NSSelectorFromString(name))
    }

    private func callReturnsBool(_ target: AnyObject, _ name: String) -> Bool? {
        guard let imp = instanceIMP(target, name), let types = methodTypes(target, name), let type = types.first else { return nil }
        guard type == "B" || type == "c" else { return nil }
        typealias Fn = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(imp, to: Fn.self)(target, NSSelectorFromString(name))
    }

    // MARK: - Fabrique des événements synthétisés et envoi à testmanagerd

    private func makeRecord(_ name: String) throws -> AnyObject {
        guard let cls = NSClassFromString("XCSynthesizedEventRecord") else {
            throw NotesUIAutomationError("XCSynthesizedEventRecord absent (frameworks d'automatisation non chargés).")
        }
        guard let raw = allocObject(cls) else {
            throw NotesUIAutomationError("XCSynthesizedEventRecord indisponible.")
        }
        let oriented = "initWithName:interfaceOrientation:"
        if class_getInstanceMethod(cls, NSSelectorFromString(oriented)) != nil,
           let types = methodTypes(raw, oriented), matches(types, "@", ["@", "q"]),
           let imp = instanceIMP(raw, oriented) {
            typealias Fn = @convention(c) (AnyObject, Selector, NSString, Int) -> Unmanaged<AnyObject>?
            if let record = unsafeBitCast(imp, to: Fn.self)(raw, NSSelectorFromString(oriented), name as NSString, 1)?.takeUnretainedValue() {
                return record
            }
        }
        let plain = "initWithName:"
        if let types = methodTypes(raw, plain), matches(types, "@", ["@"]), let imp = instanceIMP(raw, plain) {
            typealias Fn = @convention(c) (AnyObject, Selector, NSString) -> Unmanaged<AnyObject>?
            if let record = unsafeBitCast(imp, to: Fn.self)(raw, NSSelectorFromString(plain), name as NSString)?.takeUnretainedValue() {
                return record
            }
        }
        throw NotesUIAutomationError("XCSynthesizedEventRecord inattendu sur cette version d'iOS (initWithName:).")
    }

    private func newTouchPath(at point: CGPoint, offset: Double) throws -> AnyObject {
        guard let cls = NSClassFromString("XCPointerEventPath") else {
            throw NotesUIAutomationError("XCPointerEventPath absent (frameworks d'automatisation non chargés).")
        }
        let name = "initForTouchAtPoint:offset:"
        guard class_getInstanceMethod(cls, NSSelectorFromString(name)) != nil,
              let raw = allocObject(cls), let types = methodTypes(raw, name), matches(types, "@", ["{CGPoint=dd}", "d"]),
              let imp = instanceIMP(raw, name) else {
            throw NotesUIAutomationError("XCPointerEventPath inattendu sur cette version d'iOS (initForTouchAtPoint:offset:).")
        }
        typealias Fn = @convention(c) (AnyObject, Selector, CGPoint, Double) -> Unmanaged<AnyObject>?
        guard let path = unsafeBitCast(imp, to: Fn.self)(raw, NSSelectorFromString(name), point, offset)?.takeUnretainedValue() else {
            throw NotesUIAutomationError("Création du chemin tactile impossible.")
        }
        return path
    }

    private func pressDown(_ path: AnyObject, at offset: Double) throws {
        let name = "pressDownAtOffset:"
        guard let imp = instanceIMP(path, name), let types = methodTypes(path, name), matches(types, "v", ["d"]) else {
            throw NotesUIAutomationError("XCPointerEventPath.pressDownAtOffset: indisponible sur cette version d'iOS.")
        }
        typealias Fn = @convention(c) (AnyObject, Selector, Double) -> Void
        unsafeBitCast(imp, to: Fn.self)(path, NSSelectorFromString(name), offset)
    }

    private func move(_ path: AnyObject, to point: CGPoint, at offset: Double) throws {
        let name = "moveToPoint:atOffset:"
        guard let imp = instanceIMP(path, name), let types = methodTypes(path, name), matches(types, "v", ["{CGPoint=dd}", "d"]) else {
            throw NotesUIAutomationError("XCPointerEventPath.moveToPoint:atOffset: indisponible sur cette version d'iOS.")
        }
        typealias Fn = @convention(c) (AnyObject, Selector, CGPoint, Double) -> Void
        unsafeBitCast(imp, to: Fn.self)(path, NSSelectorFromString(name), point, offset)
    }

    private func liftUp(_ path: AnyObject, at offset: Double) throws {
        let name = "liftUpAtOffset:"
        guard let imp = instanceIMP(path, name), let types = methodTypes(path, name), matches(types, "v", ["d"]) else {
            throw NotesUIAutomationError("XCPointerEventPath.liftUpAtOffset: indisponible sur cette version d'iOS.")
        }
        typealias Fn = @convention(c) (AnyObject, Selector, Double) -> Void
        unsafeBitCast(imp, to: Fn.self)(path, NSSelectorFromString(name), offset)
    }

    private func addPath(_ record: AnyObject, _ path: AnyObject) throws {
        let name = "addPointerEventPath:"
        guard let imp = instanceIMP(record, name), let types = methodTypes(record, name), matches(types, "v", ["@"]) else {
            throw NotesUIAutomationError("XCSynthesizedEventRecord.addPointerEventPath: indisponible sur cette version d'iOS.")
        }
        typealias Fn = @convention(c) (AnyObject, Selector, AnyObject) -> Void
        unsafeBitCast(imp, to: Fn.self)(record, NSSelectorFromString(name), path)
    }

    private func synthesize(_ record: AnyObject, label: String, timeout: TimeInterval = 10) throws {
        guard let session = currentSession() else {
            throw NotesUIAutomationError("Session d'automatisation fermée — relance le moteur intégré.", kind: .unavailable)
        }
        guard let proxy = callObject(session, "daemonProxy") else {
            throw NotesUIAutomationError("testmanagerd : daemonProxy absent de la session.")
        }
        let name = "_XCT_synthesizeEvent:implicitConfirmationInterval:completion:"
        guard let imp = instanceIMP(proxy, name), let types = methodTypes(proxy, name),
              matches(types, "v", ["@", "d", "@?"]) else {
            let detail = methodTypes(proxy, name).map { "retour \($0.first ?? "?"), \(max(0, $0.count - 3)) arguments" } ?? "sélecteur absent"
            throw NotesUIAutomationError("testmanagerd : _XCT_synthesizeEvent:… a une signature inattendue sur cette version d'iOS (\(detail)).")
        }
        typealias Completion = @convention(block) (NSError?) -> Void
        typealias Fn = @convention(c) (AnyObject, Selector, AnyObject, Double, Completion) -> Void
        let semaphore = DispatchSemaphore(value: 0)
        let box = NUAErrorBox()
        let completion: Completion = { error in
            box.lock.lock()
            box.error = error
            box.lock.unlock()
            semaphore.signal()
        }
        unsafeBitCast(imp, to: Fn.self)(proxy, NSSelectorFromString(name), record, 0.0, completion)
        if semaphore.wait(timeout: .now() + timeout) == .timedOut {
            throw NotesUIAutomationError("\(label) : testmanagerd n'a pas confirmé le geste en \(Int(timeout)) s.")
        }
        box.lock.lock()
        let failure = box.error
        box.lock.unlock()
        if let failure {
            throw NotesUIAutomationError("\(label) : \(failure.localizedDescription)")
        }
    }

    // MARK: - Session testmanagerd (XCTRunnerDaemonSession)

    private func openDaemonSession() -> AnyObject? {
        guard let cls = NSClassFromString("XCTRunnerDaemonSession") else {
            log("XCTRunnerDaemonSession absent.", error: true)
            return nil
        }
        openedWithOwnConnection = false
        // La promesse partagée n'est lue qu'une fois : après une fermeture de session,
        // elle garde la session morte (y réactiver l'automatisation bloque une minute).
        // Toute session suivante est une session propre (même choix que Poki).
        let trySharedPromise = !sharedSessionConsumed
        sharedSessionConsumed = true
        if trySharedPromise, let imp = classIMP(cls, "sharedSessionPromiseAndImplicitlyInitiateSession:") {
            let sel = NSSelectorFromString("sharedSessionPromiseAndImplicitlyInitiateSession:")
            typealias Fn = @convention(c) (AnyObject, Selector, Bool) -> Unmanaged<AnyObject>?
            if let promise = unsafeBitCast(imp, to: Fn.self)(cls as AnyObject, sel, true)?.takeUnretainedValue() {
                var fulfilled = false
                for _ in 0..<30 {
                    if callReturnsBool(promise, "promiseFulfilled") == true {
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
        let box = NUASessionBox()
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
            rebindLocalDevice()
            log("session propre ouverte (sessionWithConnection:) ; +sharedSession pointe dessus.")
            return opened
        }
        if let failure {
            log("session propre en erreur : \(failure.domain) \(failure.code) : \(failure.localizedDescription)", error: true)
        }
        return nil
    }

    /// Après une session propre, XCUIDevice / XCAXClient_iOS doivent trouver cette
    /// session via +[XCTRunnerDaemonSession sharedSession].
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

    /// XCUIDevice garde le périphérique local créé avec l'ancienne session : on le
    /// recrée pour qu'il suive +sharedSession (même recette que Poki).
    private func rebindLocalDevice() {
        guard let cls = NSClassFromString("XCUIDevice") else { return }
        let makeName = "initLocalDeviceWithPlatform:"
        guard let raw = allocObject(cls), let types = methodTypes(raw, makeName), types.count == 4,
              types[0] == "@", let imp = instanceIMP(raw, makeName) else { return }
        let argType = types[3]
        let sel = NSSelectorFromString(makeName)
        var fresh: AnyObject?
        switch argType {
        case "q":
            typealias Fn = @convention(c) (AnyObject, Selector, Int64) -> Unmanaged<AnyObject>?
            fresh = unsafeBitCast(imp, to: Fn.self)(raw, sel, 2)?.takeUnretainedValue()
        case "Q":
            typealias Fn = @convention(c) (AnyObject, Selector, UInt64) -> Unmanaged<AnyObject>?
            fresh = unsafeBitCast(imp, to: Fn.self)(raw, sel, 2)?.takeUnretainedValue()
        case "i":
            typealias Fn = @convention(c) (AnyObject, Selector, Int32) -> Unmanaged<AnyObject>?
            fresh = unsafeBitCast(imp, to: Fn.self)(raw, sel, 2)?.takeUnretainedValue()
        case "I":
            typealias Fn = @convention(c) (AnyObject, Selector, UInt32) -> Unmanaged<AnyObject>?
            fresh = unsafeBitCast(imp, to: Fn.self)(raw, sel, 2)?.takeUnretainedValue()
        default:
            return
        }
        guard let fresh else { return }
        let setName = "setLocalDevice:"
        guard let setImp = classIMP(cls, setName), let setTypes = methodTypes(cls as AnyObject, setName),
              matches(setTypes, "v", ["@"]) else { return }
        if let old = callClassObject(cls, "localDevice") { retiredDevices.append(old) }
        typealias SetFn = @convention(c) (AnyObject, Selector, AnyObject) -> Void
        unsafeBitCast(setImp, to: SetFn.self)(cls as AnyObject, NSSelectorFromString(setName), fresh)
        log("périphérique local XCUIDevice recréé pour la session propre.")
    }

    private func registerInvalidationHandler(_ session: AnyObject) {
        let name = "registerInvalidationHandler:"
        guard let imp = instanceIMP(session, name), let types = methodTypes(session, name),
              types.count == 4, types[0] == "@", types[3] == "@?" else {
            log("registerInvalidationHandler: indisponible — la fermeture de session par iOS ne sera pas signalée.")
            return
        }
        typealias Handler = @convention(block) () -> Void
        typealias Fn = @convention(c) (AnyObject, Selector, Handler) -> Unmanaged<AnyObject>?
        let handler: Handler = { [weak self] in
            self?.sessionInvalidated()
        }
        if let token = unsafeBitCast(imp, to: Fn.self)(session, NSSelectorFromString(name), handler)?.takeUnretainedValue() {
            invalidationToken = token
        }
    }

    private func sessionInvalidated() {
        stateCond.lock()
        _invalidated = true
        _ready = false
        _session = nil
        phaseValue = .idle
        errorValue = "Session d'automatisation fermée par iOS — relance le moteur intégré."
        stateCond.broadcast()
        stateCond.unlock()
        publishPhase(.idle)
        log("session d'automatisation invalidée par iOS — relance le moteur intégré.", error: true)
    }

    private func enableAutomation(_ session: AnyObject) -> (Bool, NSError?) {
        let name = "enableAutomationModeWithError:"
        guard let imp = instanceIMP(session, name) else { return (false, nil) }
        typealias Fn = @convention(c) (AnyObject, Selector, AutoreleasingUnsafeMutablePointer<NSError?>?) -> Bool
        var error: NSError?
        let ok = unsafeBitCast(imp, to: Fn.self)(session, NSSelectorFromString(name), &error)
        return (ok, error)
    }

    private func currentSession() -> AnyObject? {
        stateCond.lock()
        defer { stateCond.unlock() }
        return _session
    }

    /// Neutralise les notifications d'accessibilité : hors bundle de test,
    /// XCAXClient_iOS les transmet à XCUIApplicationMonitor qui lève une
    /// exception et arrête le processus (constaté et corrigé par Poki).
    private func patchAccessibilityNotificationsIfNeeded() {
        if axPatched { return }
        axPatched = true
        guard let cls = NSClassFromString("XCAXClient_iOS") else { return }
        let sel = NSSelectorFromString("handleAccessibilityNotification:fromElement:payload:")
        guard let method = class_getInstanceMethod(cls, sel) else { return }
        let block: @convention(block) (AnyObject, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> Void = { _, _, _, _ in }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }

    /// Borne les attentes internes de XCTest, comme iCTRL et WebDriverAgent :
    /// l'attente d'état d'application passe à 2 s (après l'autorisation iOS,
    /// jamais avant : sinon XCTest sort du processus pendant l'autorisation) et
    /// le délai des messages d'accessibilité à 10 s, pour qu'un arbre lent ne
    /// tienne pas la file des gestes plusieurs minutes.
    private func applyInteractionBounds() {
        if interactionBoundsApplied { return }
        interactionBoundsApplied = true
        let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
        if let symbol = dlsym(rtldDefault, "_XCTSetApplicationStateTimeout") {
            typealias Setter = @convention(c) (Double) -> Void
            unsafeBitCast(symbol, to: Setter.self)(2.0)
            log("bornes d'interaction : attente d'état d'application limitée à 2 s (_XCTSetApplicationStateTimeout).")
        } else {
            log("bornes d'interaction : _XCTSetApplicationStateTimeout introuvable (sans effet).")
        }
        guard let ax = axClient() else {
            log("bornes d'interaction : interface d'accessibilité indisponible pour le délai AX.")
            return
        }
        let setWithError = "_setAXTimeout:error:"
        if let imp = instanceIMP(ax, setWithError), let types = methodTypes(ax, setWithError),
           types.count == 5, ["B", "c"].contains(types[0]), types[3] == "d", types[4] == "^@" {
            typealias Fn = @convention(c) (AnyObject, Selector, Double, AutoreleasingUnsafeMutablePointer<NSError?>?) -> Bool
            var error: NSError?
            let ok = unsafeBitCast(imp, to: Fn.self)(ax, NSSelectorFromString(setWithError), 10.0, &error)
            if ok {
                log("bornes d'interaction : délai des messages d'accessibilité limité à 10 s (_setAXTimeout:error:).")
            } else {
                log("bornes d'interaction : _setAXTimeout:error: a refusé 10 s (\(error?.localizedDescription ?? "sans détail")).")
            }
            return
        }
        let plain = "setAXTimeout:"
        if let imp = instanceIMP(ax, plain), let types = methodTypes(ax, plain), types.count == 4, types[3] == "d" {
            typealias Fn = @convention(c) (AnyObject, Selector, Double) -> Void
            unsafeBitCast(imp, to: Fn.self)(ax, NSSelectorFromString(plain), 10.0)
            log("bornes d'interaction : délai des messages d'accessibilité limité à 10 s (setAXTimeout:).")
        } else {
            log("bornes d'interaction : réglage du délai AX absent sur cette version d'iOS.")
        }
    }

    /// Désactive l'attente de quiescence de XCTest (comme iCTRL) : aucun geste
    /// ni lancement n'attend que l'interface se stabilise.
    private func patchQuiescenceIfNeeded() {
        if quiescencePatched { return }
        quiescencePatched = true
        guard let cls = NSClassFromString("XCUIApplicationProcess") else {
            log("quiescence : XCUIApplicationProcess absent (attente laissée telle quelle).")
            return
        }
        let first = NSSelectorFromString("waitForQuiescenceIncludingAnimationsIdle:")
        if let method = class_getInstanceMethod(cls, first) {
            let block: @convention(block) (AnyObject, Bool) -> Void = { _, _ in }
            method_setImplementation(method, imp_implementationWithBlock(block))
            log("quiescence : attente désactivée (waitForQuiescenceIncludingAnimationsIdle:).")
            return
        }
        let second = NSSelectorFromString("waitForQuiescenceIncludingAnimationsIdle:isPreEvent:")
        if let method = class_getInstanceMethod(cls, second) {
            let block: @convention(block) (AnyObject, Bool, Bool) -> Void = { _, _, _ in }
            method_setImplementation(method, imp_implementationWithBlock(block))
            log("quiescence : attente désactivée (…:isPreEvent:).")
            return
        }
        log("quiescence : aucun sélecteur d'attente sur cette version d'iOS.")
    }

    // MARK: - Frameworks développeur (DDI)

    private var openedWithOwnConnection = false
    private var sharedSessionConsumed = false
    private var retiredDevices: [AnyObject] = []

    private func loadDeveloperFrameworks() -> Bool {
        let fm = FileManager.default
        let root: String
        if fm.fileExists(atPath: "/System/Developer/Library/Frameworks/XCTest.framework/XCTest") {
            root = "/System/Developer"
        } else if fm.fileExists(atPath: "/Developer/Library/Frameworks/XCTest.framework/XCTest") {
            root = "/Developer"
        } else {
            log("frameworks : ni /System/Developer ni /Developer sur ce système (DDI non montée ?).", error: true)
            return false
        }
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
                if relative.contains("libXCTestSwiftSupport") { continue }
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
        let pathClass = NSClassFromString("XCPointerEventPath") != nil
        let recordClass = NSClassFromString("XCSynthesizedEventRecord") != nil
        log("frameworks : \(failures) échec(s) · XCTRunnerDaemonSession=\(sessionClass) · XCPointerEventPath=\(pathClass) · XCSynthesizedEventRecord=\(recordClass)")
        return sessionClass && pathClass && recordClass
    }

    // MARK: - Maintien en arrière-plan

    private func prepareBackgroundExecution() {
        installSuspendGuard()
        refreshBackgroundAssertion(force: true)
        observeBackgroundRenewal()
        DispatchQueue.main.sync {
            self.beginUIKitBackgroundTask()
        }
    }

    private func installSuspendGuard() {
        guard !suspendGuardInstalled else { return }
        let sel = NSSelectorFromString("suspend")
        guard let method = class_getInstanceMethod(UIApplication.self, sel) else {
            log("garde de suspend() : sélecteur absent de UIApplication.")
            return
        }
        originalSuspendIMP = method_getImplementation(method)
        let block: @convention(block) (AnyObject) -> Void = { application in
            let engine = NotesUIAutomation.shared
            if engine.canSuspendSafely(), let imp = engine.originalSuspendIMP {
                engine.log("iOS demande le passage en arrière-plan de Note's : autorisé (assertion anti-suspension active).")
                typealias Fn = @convention(c) (AnyObject, Selector) -> Void
                unsafeBitCast(imp, to: Fn.self)(application, NSSelectorFromString("suspend"))
            } else {
                engine.log("iOS demande le passage en arrière-plan de Note's : ignoré — Note's reste éveillé pour le moteur intégré.")
            }
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
        suspendGuardInstalled = true
        log("garde de suspend() installée : Note's ne passe en arrière-plan que si l'assertion anti-suspension est active.")
    }

    private func canSuspendSafely() -> Bool {
        assertionLock.lock()
        defer { assertionLock.unlock() }
        guard let assertion = processAssertion else { return false }
        return callReturnsBool(assertion, "valid") ?? true
    }

    private func observeBackgroundRenewal() {
        guard lifecycleObserver == nil else { return }
        lifecycleObserver = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: nil) { [weak self] _ in
            self?.refreshBackgroundAssertion(force: false)
        }
    }

    private func refreshBackgroundAssertion(force: Bool = false) {
        assertionLock.lock()
        defer { assertionLock.unlock() }
        let valid = processAssertion.map { callReturnsBool($0, "valid") ?? true } ?? false
        if valid {
            if !backgroundAssertionLogged {
                backgroundAssertionLogged = true
                log("assertion anti-suspension active : BKSProcessAssertion(flags=1 PreventSuspend, reason=4).")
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
                log("assertion anti-suspension : indisponible (BKSProcessAssertion refusée).", error: true)
            }
            return
        }
        processAssertion = assertion
        if callReturnsBool(assertion, "valid") ?? true {
            backgroundAssertionLogged = true
            log("assertion anti-suspension active : BKSProcessAssertion(flags=1 PreventSuspend, reason=4).")
        } else {
            backgroundAssertionLogged = false
            log("assertion anti-suspension : créée mais signalée non valide.", error: true)
        }
    }

    private func makeProcessAssertion() -> AnyObject? {
        let framework = "/System/Library/PrivateFrameworks/AssertionServices.framework/AssertionServices"
        _ = dlopen(framework, RTLD_NOW | RTLD_GLOBAL)
        guard let cls = NSClassFromString("BKSProcessAssertion") else { return nil }
        guard let raw = allocObject(cls) else { return nil }
        let pid = Int32(getpid())
        let name = "Note's moteur intégré" as NSString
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

    private func callVoid(_ target: AnyObject, _ name: String) -> Bool {
        let sel = NSSelectorFromString(name)
        guard let imp = instanceIMP(target, name) else { return false }
        typealias Fn = @convention(c) (AnyObject, Selector) -> Void
        unsafeBitCast(imp, to: Fn.self)(target, sel)
        return true
    }

    private func beginUIKitBackgroundTask() {
        guard backgroundTaskID == .invalid else { return }
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "Note's moteur intégré") { [weak self] in
            guard let self else { return }
            let id = self.backgroundTaskID
            self.backgroundTaskID = .invalid
            self.log("tâche de fond UIKit : délai écoulé — l'assertion anti-suspension maintient le processus éveillé.")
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
        if let assertion = processAssertion {
            processAssertion = nil
            callVoid(assertion, "invalidate")
        }
        backgroundAssertionLogged = false
        assertionLock.unlock()
        DispatchQueue.main.async {
            guard self.backgroundTaskID != .invalid else { return }
            let id = self.backgroundTaskID
            self.backgroundTaskID = .invalid
            UIApplication.shared.endBackgroundTask(id)
        }
    }

    // MARK: - Pont Objective-C dynamique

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

    private func allocObject(_ cls: AnyClass) -> AnyObject? {
        let sel = NSSelectorFromString("alloc")
        guard let imp = classIMP(cls, "alloc") else { return nil }
        typealias Fn = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
        return unsafeBitCast(imp, to: Fn.self)(cls as AnyObject, sel)?.takeRetainedValue()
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

    /// Types ABI d'une méthode (retour, self, _cmd, puis arguments), lus dans
    /// l'encodage runtime (method_getTypeEncoding) : « v32@0:8@16@?24 » donne
    /// ["v", "@", ":", "@", "@?"]. NSMethodSignature n'est pas disponible en Swift.
    private func methodTypes(_ target: AnyObject, _ name: String) -> [String]? {
        let sel = NSSelectorFromString(name)
        guard let cls = object_getClass(target), let method = class_getInstanceMethod(cls, sel),
              let encoding = method_getTypeEncoding(method) else { return nil }
        return parseMethodEncoding(encoding)
    }

    private func parseMethodEncoding(_ pointer: UnsafePointer<CChar>) -> [String]? {
        let chars = Array(String(cString: pointer).unicodeScalars)
        let count = chars.count
        var index = 0
        var types: [String] = []

        func skipDigits(_ i: inout Int) {
            while i < count, chars[i].value >= 48, chars[i].value <= 57 { i += 1 }
        }
        func skipQuoted(_ i: inout Int) {
            guard i < count, chars[i] == "\"" else { return }
            i += 1
            while i < count, chars[i] != "\"" { i += 1 }
            if i < count { i += 1 }
        }
        func parseType(_ i: inout Int) -> String? {
            guard i < count else { return nil }
            let c = chars[i]
            switch c {
            case "{", "(", "[":
                let start = i
                var depth = 0
                while i < count {
                    let ch = chars[i]
                    if ch == "{" || ch == "(" || ch == "[" { depth += 1 }
                    else if ch == "}" || ch == ")" || ch == "]" {
                        depth -= 1
                        if depth == 0 { i += 1; break }
                    }
                    i += 1
                }
                let end = i
                skipDigits(&i)
                return String(String.UnicodeScalarView(chars[start..<end]))
            case "^":
                i += 1
                guard let inner = parseType(&i) else { return nil }
                return "^" + inner
            case "@":
                i += 1
                if i < count, chars[i] == "?" {
                    i += 1
                    if i < count, chars[i] == "<" {
                        var depth = 0
                        while i < count {
                            if chars[i] == "<" { depth += 1 }
                            else if chars[i] == ">" {
                                depth -= 1
                                if depth == 0 { i += 1; break }
                            }
                            i += 1
                        }
                    }
                    skipDigits(&i)
                    return "@?"
                }
                skipQuoted(&i)
                skipDigits(&i)
                return "@"
            case "b":
                i += 1
                skipDigits(&i)
                return "b"
            default:
                i += 1
                skipDigits(&i)
                return String(c)
            }
        }

        while index < count {
            guard let type = parseType(&index) else { return nil }
            types.append(type)
        }
        return types.isEmpty ? nil : types
    }

    /// Vérifie le type de retour et les types des arguments (hors self et _cmd).
    private func matches(_ types: [String]?, _ result: String, _ arguments: [String]) -> Bool {
        guard let types, types.count == arguments.count + 3, types[0] == result else { return false }
        for (index, expected) in arguments.enumerated() where types[index + 3] != expected { return false }
        return true
    }

    // MARK: - Petits utilitaires

    private func onMain<T>(_ work: () -> T) -> T {
        if Thread.isMainThread { return work() }
        return DispatchQueue.main.sync(execute: work)
    }

    private func doubleValue(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let string = value as? String { return Double(string) }
        return nil
    }

    private func firstDouble(_ params: [String: Any], _ keys: [String]) -> Double? {
        for key in keys {
            if let value = doubleValue(params[key]) { return value }
        }
        return nil
    }

    private func boolValue(_ value: Any?) -> Bool? {
        if let number = value as? NSNumber { return number.boolValue }
        if let string = value as? String {
            switch string.lowercased() {
            case "true", "1", "yes", "oui": return true
            case "false", "0", "no", "non": return false
            default: return nil
            }
        }
        return nil
    }

    private func stringValue(_ value: Any?) -> String? {
        value as? String
    }

    private func point(_ params: [String: Any], _ xKey: String, _ yKey: String) throws -> CGPoint {
        guard let x = doubleValue(params[xKey]), let y = doubleValue(params[yKey]), x.isFinite, y.isFinite else {
            throw NotesUIAutomationError("Paramètres \(xKey)/\(yKey) manquants ou invalides (coordonnées en points).")
        }
        return CGPoint(x: x, y: y)
    }

    private func joinDetail(_ current: String?, _ extra: String) -> String {
        if let current, !current.isEmpty { return current + " ; " + extra }
        return extra
    }

    // MARK: - Journal (écran + Console › App)

    private func updatePhase(_ value: Phase) {
        stateCond.lock()
        phaseValue = value
        stateCond.broadcast()
        stateCond.unlock()
        publishPhase(value)
    }

    private func publishPhase(_ value: Phase) {
        let apply = {
            if self.phase != value { self.phase = value }
        }
        if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
    }

    private func publishError(_ value: String) {
        let apply = {
            if self.lastError != value { self.lastError = value }
        }
        if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
    }

    private func publishLines() {
        let snapshot = Array(storedLinesSnapshot().suffix(80))
        let apply = {
            if self.lines != snapshot { self.lines = snapshot }
        }
        if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
    }

    private func log(_ line: String, error: Bool = false) {
        let stamped = Self.timeStamp() + " " + line
        stateCond.lock()
        storedLines.append(stamped)
        if storedLines.count > 400 {
            storedLines.removeFirst(storedLines.count - 400)
        }
        stateCond.unlock()
        publishLines()
        if error {
            LogManager.shared.addErrorLog("[Moteur intégré] " + line)
        } else {
            LogManager.shared.addInfoLog("[Moteur intégré] " + line)
        }
    }

    private func storedLinesSnapshot() -> [String] {
        stateCond.lock()
        defer { stateCond.unlock() }
        return storedLines
    }

    private static func timeStamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: Date())
    }
}
