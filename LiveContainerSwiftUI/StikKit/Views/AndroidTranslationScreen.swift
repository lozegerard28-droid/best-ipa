//
//  AndroidTranslationScreen.swift
//  Note's (StikKit)
//
//  Écran du translation layer (M6) : une couche CAMetalLayer que le moteur
//  (ANGLE sur Metal) remplit directement ; la vue traduit les touches, le
//  clavier et le texte vers le runtime natif (husk-tl-next, Husk 3.4). Adapté
//  de Husk 3.4 (src/app/Husk/TLUnityView.swift, GPL-2.0-or-later) pour Note's :
//  aucune interface Husk, barre Note's minimale (Fermer, état, clavier,
//  statistiques, journal).
//
//  researched: yes — sources : Husk 3.4 TLUnityView.swift, TranslationLayer.swift
//  (TLUnityModel), HuskApp.swift (HuskOrientation).
//

import SwiftUI
import UIKit
import QuartzCore
import AVFoundation
import UniformTypeIdentifiers

// MARK: - Orientation de l'écran

enum AndroidTLOrientation {
    static let standard: UIInterfaceOrientationMask = [.portrait, .landscapeLeft, .landscapeRight]
    private(set) static var current: UIInterfaceOrientationMask = standard

    /// Autorise `mask` et tourne l'écran s'il ne l'est pas déjà. Réessaie
    /// quelques fois : iOS peut refuser pendant que le plein écran s'affiche.
    @MainActor
    static func set(_ mask: UIInterfaceOrientationMask, attempt: Int = 0) {
        current = mask
        guard #available(iOS 16.0, *) else {
            UIViewController.attemptRotationToDeviceOrientation()
            return
        }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            var vc = scene.keyWindow?.rootViewController
            while let v = vc {
                v.setNeedsUpdateOfSupportedInterfaceOrientations()
                vc = v.presentedViewController
            }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in
                guard attempt < 5 else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    Task { @MainActor in
                        if current == mask { set(mask, attempt: attempt + 1) }
                    }
                }
            }
        }
    }
}

// MARK: - Vue de l'app (CAMetalLayer + entrées)

/// L'écran d'une app du translation layer : la couche CAMetalLayer reçoit le
/// dessin du moteur via ANGLE ; cette vue règle sa taille, la pause, les
/// touches, le clavier et le texte. Adapté de TLUnityUIView (Husk 3.4).
final class AndroidTLView: UIView, UIKeyInput {
    override class var layerClass: AnyClass { CAMetalLayer.self }

    /// Touche sur une WebView d'une app Java : elle appartient à la page.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if engine == .java, husk_java_web_hit(Float(point.x), Float(point.y)) != 0 { return nil }
        return super.hitTest(point, with: event)
    }

    /// La vue à l'écran (les demandes clavier arrivent sur le fil du moteur).
    nonisolated(unsafe) static weak var activeView: AndroidTLView?

    private let apk: String
    private let extraApks: [String]
    private let dataDir: String
    let engine: TLNativeEngine
    private let portrait: Bool
    private(set) var launched = false
    private var pointers: [ObjectIdentifier: Int32] = [:]

    var onStats: ((String) -> Void)?
    var onThreeFingerTap: (() -> Void)?

    private let stats = UILabel()
    private var statsTimer: Timer?

    init(apk: String, extraApks: [String] = [], dataDir: String, engine: TLNativeEngine, portrait: Bool = false, scale: CGFloat = 2) {
        self.apk = apk
        self.portrait = portrait
        self.dataDir = dataDir
        self.engine = engine
        self.extraApks = extraApks
        super.init(frame: .zero)
        backgroundColor = .black
        isMultipleTouchEnabled = true
        contentScaleFactor = scale
        if let metal = layer as? CAMetalLayer {
            metal.pixelFormat = .bgra8Unorm
            metal.framebufferOnly = true
            metal.contentsScale = scale
            metal.isOpaque = true
        }
        let threeFingers = UITapGestureRecognizer(target: self, action: #selector(threeFingerTapped))
        threeFingers.numberOfTouchesRequired = 3
        threeFingers.cancelsTouchesInView = false
        threeFingers.delaysTouchesBegan = false
        threeFingers.delaysTouchesEnded = false
        addGestureRecognizer(threeFingers)

        stats.font = .monospacedSystemFont(ofSize: 10, weight: .medium)
        stats.textColor = .white
        stats.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        stats.layer.cornerRadius = 4
        stats.layer.masksToBounds = true
        stats.textAlignment = .center
        stats.isUserInteractionEnabled = false
        stats.text = " "
        if engine == .unity { addSubview(stats) }

        if engine == .unity {
            AndroidTLView.activeView = self
            AndroidTLView.installUnityKeyboardHandler()
        } else if engine == .cocos {
            AndroidTLView.activeView = self
            AndroidTLView.installCocosHandlers()
        } else if engine == .sdl {
            AndroidTLView.activeView = self
            AndroidTLView.installSDLKeyboardHandler()
        } else if engine == .minecraft {
            AndroidTLView.activeView = self
            AndroidTLView.installGameActivityKeyboardHandler()
        } else if engine == .java {
            AndroidTLView.activeView = self
            AndroidTLView.installJavaHandlers()
            let back = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(edgeSwiped(_:)))
            back.edges = .left
            addGestureRecognizer(back)
            for name in [UIResponder.keyboardWillChangeFrameNotification, UIResponder.keyboardWillHideNotification] {
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                    self?.keyboardMoved(note)
                }
            }
        }
        // L'app en arrière-plan ne garde pas le GPU : dessin en pause, reprise au retour.
        NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { _ in
            husk_unity_set_paused(true)
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            if self?.window != nil { husk_unity_set_paused(false) }
        }
    }

    @objc private func threeFingerTapped() { onThreeFingerTap?() }

    // MARK: WebView d'une app Java

    private var webHost: UIView?
    private func attachWebHost(fresh: Bool) {
        guard let superview else { return }
        webHost?.removeFromSuperview()
        let host = UIView(frame: frame)
        host.backgroundColor = .black
        superview.insertSubview(host, belowSubview: self)
        let back = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(edgeSwiped(_:)))
        back.edges = .left
        host.addGestureRecognizer(back)
        webHost = host
        husk_java_web_attach(Unmanaged.passUnretained(self).toOpaque(), Unmanaged.passUnretained(host).toOpaque(),
                             Float(contentScaleFactor), fresh ? 1 : 0)
    }

    override func willMove(toSuperview newSuperview: UIView?) {
        super.willMove(toSuperview: newSuperview)
        if newSuperview == nil { webHost?.removeFromSuperview() }
    }

    @objc private func edgeSwiped(_ g: UIScreenEdgePanGestureRecognizer) {
        if g.state == .ended, g.translation(in: self).x > 60 { husk_java_back() }
    }

    private func keyboardMoved(_ note: Notification) {
        guard engine == .java, let window, let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let hiding = note.name == UIResponder.keyboardWillHideNotification
        let mine = convert(bounds, to: window)
        let covered = hiding ? 0 : max(0, mine.maxY - window.convert(end, from: nil).minY)
        let k = contentScaleFactor
        pushJavaInsets(ime: Int32((covered * k).rounded()))
        if hiding, isFirstResponder == false { husk_java_keyboard_closed() }
    }

    /// Note's 3.6.0 : insets système envoyés au moteur Java (pixels). En portrait, les côtés
    /// sont forcés à 0 : un inset latéral périmé (paysage) rétrécissait le contenu de l'app
    /// et laissait le fond de fenêtre blanc visible au bord (barre blanche au bord droit ou
    /// gauche). Le journal garde une trace des valeurs envoyées.
    private var lastJavaInsets = ""
    private func pushJavaInsets(ime: Int32 = 0) {
        let k = contentScaleFactor
        var inset = window?.safeAreaInsets ?? UIEdgeInsets.zero
        if bounds.height > bounds.width { inset.left = 0; inset.right = 0 }
        let l = Int32((inset.left * k).rounded()), t = Int32((inset.top * k).rounded())
        let r = Int32((inset.right * k).rounded()), b = Int32((inset.bottom * k).rounded())
        husk_java_set_insets(l, t, r, b, ime)
        let key = "\(l)/\(t)/\(r)/\(b)/\(ime)"
        if key != lastJavaInsets {
            lastJavaInsets = key
            LogManager.shared.addInfoLog("\(AndroidTranslationEngine.logMarker) : insets système à l'app Java \(l)/\(t)/\(r)/\(b) px, clavier \(ime) px (côtés à 0 en portrait).")
        }
    }

    deinit { statsTimer?.invalidate(); NotificationCenter.default.removeObserver(self) }

    // MARK: Statistiques et mise en page

    private func updateStats() {
        var p = TLUnityPerf()
        husk_unity_perf_snapshot(&p)
        let text = p.fps > 0
            ? String(format: "%.0f fps · %.1f ms · max %.0f", p.fps, p.mean_ms, p.max_ms)
            : "démarrage"
        stats.text = text
        onStats?(text)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        stats.frame = CGRect(x: bounds.width - 148, y: bounds.height - 22, width: 142, height: 16)
        if let webHost, webHost.frame != frame { webHost.frame = frame }
        guard bounds.width > 0, bounds.height > 0 else { return }
        let w = Int((bounds.width * contentScaleFactor).rounded())
        let h = Int((bounds.height * contentScaleFactor).rounded())
        // Unreal (MoltenVK) dimensionne lui-même la couche sur son swapchain.
        if !(engine == .ue4 && launched) { (layer as? CAMetalLayer)?.drawableSize = CGSize(width: w, height: h) }
        if engine == .java {
            pushJavaInsets()
            // Note's 2.10.1 : le compositeur du moteur Java dessine toujours dans la
            // taille réelle de la vue (pixels). Si l'écran Java a été lancé avec une
            // autre taille, le guest est mis à l'échelle de la vue au lieu de laisser
            // une bande jamais peinte au bord.
            husk_java_set_view(Int32(w), Int32(h))
            if launched, w != launchWidth || h != launchHeight {
                logViewSizeChange(w, h)
            }
        }
        // Un jeu paysage doit démarrer une fois l'écran tourné ; passé 2 s on démarre quand même.
        if firstLayout == nil, window != nil {
            firstLayout = Date()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.1) { [weak self] in self?.setNeedsLayout() }
        }
        // Note's 2.8.8 : on ne lance le premier rendu qu'avec une taille STABLE
        // (2 passes de layout identiques). Lancer sur des bounds d'installation
        // pas encore finalisées laissait une bande jamais peinte au bord droit
        // (le guest gardait la largeur d'avant), corrigeable seulement en
        // changeant d'écran. Le démarrage forcé à 2,1 s reste la garde anti-blocage.
        // Note's 2.10.1 : la vue doit aussi remplir toute la fenêtre : une taille
        // transitoire (présentation, rotation) peut être identique sur 2 passes
        // sans être la taille finale. La 2.8.8 ne vérifiait que la stabilité.
        let windowSize = window?.bounds.size
        let fillsWindow = windowSize.map { abs($0.width - bounds.width) < 1 && abs($0.height - bounds.height) < 1 } ?? false
        if w == lastLayoutWidth, h == lastLayoutHeight { stableSizes += 1 } else { stableSizes = 0; lastLayoutWidth = w; lastLayoutHeight = h }
        let settled = stableSizes >= 1
        let waited = firstLayout.map { Date().timeIntervalSince($0) > 2 } ?? false
        let ready = ((portrait ? h > w : w > h) && settled && fillsWindow) || waited
        if !launched, window != nil, ready { launch(width: w, height: h) }
    }

    private var firstLayout: Date?

    // Note's 2.8.8 : taille de l'écran vue à la passe de layout précédente +
    // compteur de passes identiques consécutives (stabilité du premier rendu).
    private var lastLayoutWidth = -1
    private var lastLayoutHeight = -1
    private var stableSizes = 0

    // Note's 2.10.1 : taille (pixels) du lancement du moteur Java + trace unique
    // si la vue change de taille ensuite (diagnostic dans le journal).
    private var launchWidth = -1
    private var launchHeight = -1
    private var loggedSizeChange = false

    private func logViewSizeChange(_ w: Int, _ h: Int) {
        guard !loggedSizeChange else { return }
        loggedSizeChange = true
        LogManager.shared.addInfoLog("\(AndroidTranslationEngine.logMarker) : taille de l'écran changée après le lancement (\(launchWidth)x\(launchHeight) → \(w)x\(h)) — le moteur adapte l'affichage (notes.tl.view.v3).")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        statsTimer?.invalidate()
        statsTimer = nil
        if window != nil {
            husk_unity_set_paused(false)
            statsTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in self?.updateStats() }
        } else {
            husk_unity_set_paused(true)
            if isFirstResponder { resignFirstResponder() }
        }
        setNeedsLayout()
    }

    // MARK: Lancement

    private func launch(width: Int, height: Int) {
        launched = true
        let frameworks = Bundle.main.privateFrameworksPath ?? (Bundle.main.bundlePath + "/Frameworks")
        let angle = frameworks + "/libANGLE-shared.dylib"
        let ca = Bundle.main.path(forResource: "cacert", ofType: "pem") ?? ""
        let resources = Bundle.main.resourcePath ?? Bundle.main.bundlePath
        try? FileManager.default.createDirectory(atPath: dataDir, withIntermediateDirectories: true)
        let layerPtr = Unmanaged.passUnretained(layer).toOpaque()

        let loaded = husk_native_loaded_apk().map { String(cString: $0) }
        let st = husk_unity_state()
        if st != TLUnityState.idle {
            if loaded == apk, st == TLUnityState.running {
                LogManager.shared.addInfoLog("\(AndroidTranslationEngine.logMarker) : \(apk) déjà lancé, reprise de l'écran.")
                if engine == .java {
                    attachWebHost(fresh: false)
                    husk_java_set_view(Int32(width), Int32(height))
                }
                return
            }
            LogManager.shared.addErrorLog("\(AndroidTranslationEngine.logMarker) : \(loaded ?? "une autre app") est encore chargé dans ce processus — un seul moteur par processus, redémarre Note's.")
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try? session.setActive(true)
        }
        launchWidth = width
        launchHeight = height
        let winPx = window.map { "\(Int(($0.bounds.width * contentScaleFactor).rounded()))x\(Int(($0.bounds.height * contentScaleFactor).rounded()))" } ?? "?"
        LogManager.shared.addInfoLog("\(AndroidTranslationEngine.logMarker) : lancement à taille finale \(apk) en \(width)x\(height) (fenêtre \(winPx)) — moteur \(engine.rawValue).")

        // Splits et packs d'assets de la même app.
        for extra in extraApks.prefix(3) { extra.withCString { husk_native_add_package($0) } }
        AndroidTranslationEngine.sharedStorage.path.withCString { husk_native_set_shared_storage($0) }
        let sys = resources + "/android-system"
        if FileManager.default.fileExists(atPath: sys) {
            (sys + "/cacerts").withCString { cac in sys.withCString { root in husk_native_set_system_files(cac, root) } }
        }

        let k = contentScaleFactor
        let inset = window?.safeAreaInsets ?? UIEdgeInsets.zero
        var started = false
        if engine == .java { pushJavaInsets() }
        apk.withCString { apkC in
            dataDir.withCString { dataC in
                angle.withCString { angleC in
                    ca.withCString { caC in
                        switch engine {
                        case .sdl:
                            husk_sdl_set_safe_insets(Int32(inset.left * k), Int32(inset.top * k), Int32(inset.right * k), Int32(inset.bottom * k))
                            (frameworks + "/MoltenVK.framework/MoltenVK").withCString { husk_ue4_set_vulkan($0) }
                            started = husk_sdl_launch(apkC, dataC, layerPtr, Int32(width), Int32(height), angleC, caC)
                        case .gta:
                            started = husk_gta_launch(apkC, dataC, layerPtr, Int32(width), Int32(height), angleC, caC)
                        case .godot:
                            started = husk_godot_launch(apkC, dataC, layerPtr, Int32(width), Int32(height), angleC, caC)
                        case .nativeactivity:
                            started = husk_ue4_launch(apkC, dataC, layerPtr, Int32(width), Int32(height), angleC, caC)
                        case .ue4:
                            (frameworks + "/MoltenVK.framework/MoltenVK").withCString { husk_ue4_set_vulkan($0) }
                            started = husk_ue4_launch(apkC, dataC, layerPtr, Int32(width), Int32(height), angleC, caC)
                        case .cocos:
                            husk_cocos_set_geode(nil, nil)
                            started = husk_cocos_launch(apkC, dataC, layerPtr, Int32(width), Int32(height), angleC, caC)
                        case .java:
                            (resources + "/java-runtime").withCString { husk_java_set_runtime($0, Float(k)) }
                            husk_java_set_night_mode(traitCollection.userInterfaceStyle == .dark ? 1 : 0)
                            husk_java_set_view(Int32(width), Int32(height))
                            attachWebHost(fresh: true)
                            started = husk_java_launch(apkC, dataC, layerPtr, Int32(width), Int32(height), angleC, caC)
                        case .gamemaker:
                            started = husk_gamemaker_launch(apkC, dataC, layerPtr, Int32(width), Int32(height), angleC, caC)
                        case .flutter:
                            husk_flutter_set_pixel_ratio(Float(k))
                            husk_flutter_set_insets(Int32(inset.top * k), Int32(inset.right * k), Int32(inset.bottom * k), Int32(inset.left * k))
                            started = husk_flutter_launch(apkC, dataC, layerPtr, Int32(width), Int32(height), angleC, caC)
                        case .minecraft:
                            started = husk_gameactivity_launch(apkC, dataC, layerPtr, Int32(width), Int32(height), angleC, caC)
                        case .unity:
                            started = husk_unity_launch(apkC, dataC, layerPtr, Int32(width), Int32(height), angleC, caC)
                        }
                    }
                }
            }
        }
        if !started {
            LogManager.shared.addErrorLog("\(AndroidTranslationEngine.logMarker) : lancement refusé par le runtime natif (\(engine.rawValue)).")
        }
        // Note's 2.8.8 (moteur Java) : resynchronisation automatique peu après
        // le lancement — chaque passe relance layoutSubviews, qui renvoie les
        // insets au guest et resynchronise la drawable + le hôte WebView. Le
        // guest repeint ainsi tout l'écran même s'il a démarré avec une largeur
        // périmée (bande blanche au bord droit, avant seulement corrigée en
        // changeant d'écran). Note's 2.10.1 : aussi à +2,2 s (les apps Flutter
        // traduites mettent plus longtemps à faire leur premier rendu).
        if engine == .java {
            for delay in [0.5, 1.2, 2.2] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self, self.window != nil else { return }
                    self.setNeedsLayout()
                }
            }
        }
    }

    // MARK: Clavier et texte

    override var canBecomeFirstResponder: Bool {
        engine == .cocos || engine == .sdl || engine == .minecraft || engine == .java || engine == .unity
    }
    var hasText: Bool { true }
    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
    var keyboardType: UIKeyboardType = .default
    var keyboardAppearance: UIKeyboardAppearance = .dark
    var returnKeyType: UIReturnKeyType = .done
    var isSecureTextEntry = false

    private var typed = ""
    private lazy var typedLabel: UILabel = {
        let l = UILabel()
        l.font = .systemFont(ofSize: 17, weight: .medium)
        l.textColor = .white
        l.lineBreakMode = .byTruncatingHead
        return l
    }()
    private lazy var keyboardBar: UIView = {
        let bar = UIView(frame: CGRect(x: 0, y: 0, width: 100, height: 44))
        bar.backgroundColor = UIColor(white: 0.12, alpha: 1)
        bar.autoresizingMask = [.flexibleWidth]
        typedLabel.frame = CGRect(x: 16, y: 0, width: 100, height: 44)
        typedLabel.autoresizingMask = [.flexibleWidth]
        bar.addSubview(typedLabel)
        let done = UIButton(type: .system)
        done.setTitle("OK", for: .normal)
        done.titleLabel?.font = .systemFont(ofSize: 17, weight: .semibold)
        done.frame = CGRect(x: 100, y: 0, width: 80, height: 44)
        done.autoresizingMask = [.flexibleLeftMargin]
        done.addAction(UIAction { [weak self] _ in self?.finishTyping() }, for: .touchUpInside)
        bar.addSubview(done)
        return bar
    }()
    override var inputAccessoryView: UIView? {
        engine == .cocos || engine == .sdl || engine == .minecraft || engine == .unity ? keyboardBar : nil
    }

    var openedByHand = false
    var offersKeyboardButton: Bool { canBecomeFirstResponder }

    func toggleKeyboardByHand() {
        if isFirstResponder { _ = resignFirstResponder(); return }
        openedByHand = true
        keyboardType = .default
        isSecureTextEntry = false
        returnKeyType = .default
        setTyped("")
        if !becomeFirstResponder() { openedByHand = false }
    }

    private static func androidKey(_ ch: Character) -> (code: Int32, shift: Bool)? {
        if let a = ch.asciiValue {
            switch a {
            case 97...122: return (29 + Int32(a - 97), false)
            case 65...90: return (29 + Int32(a - 65), true)
            case 48...57: return (7 + Int32(a - 48), false)
            default: break
            }
        }
        let shifted: [Character: Int32] = ["!": 8, "@": 9, "#": 10, "$": 11, "%": 12, "^": 13, "&": 14, "*": 15, "(": 16, ")": 7,
                                           "<": 55, ">": 56, "~": 68, "_": 69, "+": 70, "{": 71, "}": 72, "|": 73, ":": 74, "\"": 75, "?": 76]
        let plain: [Character: Int32] = [",": 55, ".": 56, "\t": 61, " ": 62, "\n": 66, "`": 68, "-": 69, "=": 70, "[": 71, "]": 72,
                                         "\\": 73, ";": 74, "'": 75, "/": 76]
        if let c = plain[ch] { return (c, false) }
        if let c = shifted[ch] { return (c, true) }
        return nil
    }

    private func pressSDLKeys(_ text: String) {
        for ch in text {
            guard let key = Self.androidKey(ch) else { continue }
            if key.shift { husk_sdl_key(59, 1) }
            husk_sdl_key(key.code, 1); husk_sdl_key(key.code, 0)
            if key.shift { husk_sdl_key(59, 0) }
        }
    }

    func insertText(_ text: String) {
        if openedByHand, engine == .sdl { pressSDLKeys(text); return }
        if engine == .java {
            if text == "\n" { husk_java_text_action() } else { text.withCString { husk_java_insert_text($0) } }
            return
        }
        if text == "\n", !(engine == .unity && unityMultiline) { finishTyping(); return }
        if engine == .unity {
            text.withCString { husk_unity_insert_text($0) }
            var buf = [CChar](repeating: 0, count: 4096)
            husk_unity_text(&buf, UInt(buf.count))
            let field = String(cString: buf)
            setTyped(isSecureTextEntry ? String(repeating: "•", count: field.count) : field)
            return
        }
        typed += text
        typedLabel.text = typed
        if engine == .sdl { text.withCString { husk_sdl_commit_text($0) } }
        else if engine == .minecraft { text.withCString { husk_ga_insert_text($0) } }
        else { text.withCString { husk_cocos_insert_text($0) } }
    }

    func deleteBackward() {
        if openedByHand, engine == .sdl { husk_sdl_key(67, 1); husk_sdl_key(67, 0); return }
        if engine == .java { husk_java_delete_backward(); return }
        if engine == .unity { husk_unity_delete_backward() }
        if !typed.isEmpty { typed.removeLast() }
        typedLabel.text = typed
        if engine == .sdl { husk_sdl_key(67, 1); husk_sdl_key(67, 0) }
        else if engine == .minecraft { husk_ga_delete_backward() }
        else if engine != .unity { husk_cocos_delete_backward() }
    }

    private func setTyped(_ text: String) { typed = text; typedLabel.text = text }

    private func finishTyping() {
        if engine == .unity { husk_unity_finish_text(1) }
        else if engine == .sdl { husk_sdl_key(66, 1); husk_sdl_key(66, 0) }
        else if engine == .minecraft { husk_ga_editor_action() }
        else { husk_cocos_insert_text("\n") }
        resignFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        openedByHand = false
        if engine == .unity { husk_unity_finish_text(0) }
        return super.resignFirstResponder()
    }

    private var unityMultiline = false

    /// Demande de clavier d'un jeu Unity (TouchScreenKeyboard) : 1 affiche, 2 cache.
    static func installUnityKeyboardHandler() {
        husk_unity_set_keyboard_handler { action, kind in
            DispatchQueue.main.async {
                guard let view = AndroidTLView.activeView, view.engine == .unity else { return }
                if action == 1 {
                    switch kind & 0xFF {
                    case 2: view.keyboardType = .numbersAndPunctuation
                    case 3: view.keyboardType = .URL
                    case 4: view.keyboardType = .numberPad
                    case 5: view.keyboardType = .phonePad
                    case 6: view.keyboardType = .namePhonePad
                    case 7: view.keyboardType = .emailAddress
                    case 8: view.keyboardType = .twitter
                    case 9: view.keyboardType = .webSearch
                    case 10: view.keyboardType = .decimalPad
                    case 1: view.keyboardType = .asciiCapable
                    default: view.keyboardType = .default
                    }
                    view.isSecureTextEntry = kind & 0x100 != 0
                    view.unityMultiline = kind & 0x200 != 0
                    var buf = [CChar](repeating: 0, count: 4096)
                    husk_unity_text(&buf, UInt(buf.count))
                    view.setTyped(view.isSecureTextEntry ? "" : String(cString: buf))
                    view.openedByHand = false
                    if view.isFirstResponder { view.reloadInputViews() } else { view.becomeFirstResponder() }
                } else {
                    view.resignFirstResponder()
                }
            }
        }
    }

    /// Demandes d'un jeu cocos2d-x : 0 bascule, 1 affiche, 2 cache.
    static func installCocosHandlers() {
        husk_cocos_set_open_url_handler { url in
            guard let url, let link = URL(string: String(cString: url)) else { return }
            DispatchQueue.main.async { UIApplication.shared.open(link) }
        }
        husk_cocos_set_keyboard_handler { action in
            DispatchQueue.main.async {
                guard let view = AndroidTLView.activeView else { return }
                let show = action == 1 || (action == 0 && !view.isFirstResponder)
                if show {
                    husk_cocos_request_text { text in
                        let seed = text.map { String(cString: $0) } ?? ""
                        DispatchQueue.main.async { AndroidTLView.activeView?.setTyped(seed) }
                    }
                    view.becomeFirstResponder()
                } else {
                    _ = view.resignFirstResponder()
                }
            }
        }
    }

    /// Demandes d'un jeu GameActivity (Minecraft) : 1 affiche, 2 cache.
    static func installGameActivityKeyboardHandler() {
        husk_ga_set_keyboard_handler { action in
            DispatchQueue.main.async {
                guard let view = AndroidTLView.activeView else { return }
                if action == 1 {
                    var buf = [CChar](repeating: 0, count: 16384)
                    husk_ga_text(&buf, UInt(buf.count))
                    view.setTyped(String(cString: buf))
                    view.openedByHand = false
                    view.becomeFirstResponder()
                } else {
                    view.resignFirstResponder()
                }
            }
        }
    }

    /// Demandes d'un jeu SDL3 : 1 affiche, 2 cache.
    static func installSDLKeyboardHandler() {
        husk_sdl_set_keyboard_handler { action in
            DispatchQueue.main.async {
                guard let view = AndroidTLView.activeView else { return }
                if action == 1 { view.openedByHand = false; view.setTyped(""); _ = view.becomeFirstResponder() }
                else { _ = view.resignFirstResponder() }
            }
        }
    }

    /// Une app Java : champ de texte (type et options Android), presse-papiers,
    /// partage. Adapté de TLUnityUIView.installJavaHandlers (Husk 3.4).
    static func installJavaHandlers() {
        husk_java_set_host({ show, inputType, imeOptions in
            DispatchQueue.main.async {
                guard let view = AndroidTLView.activeView, view.engine == .java else { return }
                guard show != 0 else { view.resignFirstResponder(); return }
                let cls = inputType & 0xF, variation = inputType & 0xFF0
                switch cls {
                case 2: view.keyboardType = variation == 0x10 ? .numberPad : .decimalPad
                case 3: view.keyboardType = .phonePad
                case 4: view.keyboardType = .numbersAndPunctuation
                default: view.keyboardType = variation == 0x20 || variation == 0xD0 ? .emailAddress : variation == 0x10 ? .URL : .default
                }
                view.isSecureTextEntry = (cls == 1 && (variation == 0x80 || variation == 0xE0)) || (cls == 2 && variation == 0x10)
                let multiLine = cls == 1 && inputType & 0x20000 != 0
                switch imeOptions & 0xFF {
                case 2: view.returnKeyType = .go
                case 3: view.returnKeyType = .search
                case 4: view.returnKeyType = .send
                case 5: view.returnKeyType = .next
                default: view.returnKeyType = multiLine ? .default : .done
                }
                let caps = inputType & 0x7000
                view.autocapitalizationType = cls != 1 || view.isSecureTextEntry ? .none : caps & 0x1000 != 0 ? .allCharacters : caps & 0x2000 != 0 ? .words : caps & 0x4000 != 0 ? .sentences : .none
                view.autocorrectionType = cls == 1 && inputType & 0x8000 != 0 ? .yes : .no
                view.openedByHand = false
                if view.isFirstResponder { view.reloadInputViews() } else { view.becomeFirstResponder() }
            }
        }, { text in
            guard let text else { return }
            let s = String(cString: text)
            DispatchQueue.main.async { UIPasteboard.general.string = s }
        }, {
            guard let s = UIPasteboard.general.string else { return nil }
            return strdup(s)
        }, { text in
            guard let text else { return }
            let s = String(cString: text)
            DispatchQueue.main.async {
                guard let view = AndroidTLView.activeView, let root = view.window?.rootViewController else { return }
                var top = root
                while let p = top.presentedViewController { top = p }
                let sheet = UIActivityViewController(activityItems: [s], applicationActivities: nil)
                sheet.popoverPresentationController?.sourceView = view
                sheet.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
                top.present(sheet, animated: true)
            }
        }, { orientation in
            LogManager.shared.addInfoLog("\(AndroidTranslationEngine.logMarker) : l'app Java demande l'orientation \(orientation).")
        })
    }

    /// Une app Flutter fermée d'elle-même (retour sur son premier écran).
    static let appClosedItself = Notification.Name("notes.android.translation.closed")

    // MARK: Tactiles

    private func id(for touch: UITouch) -> Int32 {
        let key = ObjectIdentifier(touch)
        if let existing = pointers[key] { return existing }
        var next: Int32 = 0
        while pointers.values.contains(next) { next += 1 }
        pointers[key] = next
        return next
    }

    private func send(_ touches: Set<UITouch>, phase: Int32) {
        for t in touches {
            let p = t.location(in: self)
            let pid = id(for: t)
            husk_unity_touch(phase, pid, Float(p.x * contentScaleFactor), Float(p.y * contentScaleFactor))
            if phase == 2 || phase == 3 { pointers[ObjectIdentifier(t)] = nil }
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { send(touches, phase: 0) }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { send(touches, phase: 1) }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { send(touches, phase: 2) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        send(touches, phase: 2)
        pointers.removeAll()
    }
}

// MARK: - Représentable SwiftUI

struct AndroidTLViewRepresentable: UIViewRepresentable {
    let apk: String
    var extraApks: [String] = []
    let dataDir: String
    var engine: TLNativeEngine = .unity
    var portrait = false
    var scale: CGFloat = 2
    var onStats: ((String) -> Void)? = nil
    var onThreeFingerTap: (() -> Void)? = nil

    /// Une seule vue par app pour la vie du processus : la surface GPU
    /// appartient à cette vue et un moteur ne démarre pas deux fois.
    private static var shared: [String: AndroidTLView] = [:]

    func makeUIView(context: Context) -> AndroidTLView {
        if let view = Self.shared[apk] {
            view.onStats = onStats
            view.onThreeFingerTap = onThreeFingerTap
            return view
        }
        let view = AndroidTLView(apk: apk, extraApks: extraApks, dataDir: dataDir, engine: engine, portrait: portrait, scale: scale)
        view.onStats = onStats
        view.onThreeFingerTap = onThreeFingerTap
        Self.shared[apk] = view
        return view
    }

    func updateUIView(_ view: AndroidTLView, context: Context) {
        view.onStats = onStats
        view.onThreeFingerTap = onThreeFingerTap
    }
}

// MARK: - Modèle d'état (interroge le runtime)

@MainActor
final class AndroidTLRunModel: ObservableObject {
    @Published var state: Int32 = TLUnityState.idle
    @Published var frames: UInt = 0
    @Published var logText = ""
    private var timer: Timer?
    private var ticks = 0

    func start() {
        timer?.invalidate()
        poll()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func poll() {
        ticks += 1
        state = husk_unity_state()
        frames = husk_unity_frames()
        if ticks % 4 == 0, let c = husk_tl_attempt_log() {
            let text = String(cString: c)
            free(c)
            if text != logText { logText = text }
        }
    }

    var statusText: String {
        switch state {
        case TLUnityState.starting: return "Chargement du moteur…"
        case TLUnityState.running: return "En cours"
        case TLUnityState.failed: return "Échec du démarrage — voir le journal"
        case TLUnityState.ended: return "L'app s'est arrêtée"
        default: return "Démarrage"
        }
    }

    var statusIsRunning: Bool { state == TLUnityState.running }
    var statusIsFailed: Bool { state == TLUnityState.failed }
}

// MARK: - Écran plein écran du translation layer

struct AndroidTranslationScreen: View {
    let plan: AndroidTranslationPlan
    let title: String
    @Environment(\.presentationMode) private var presentationMode
    @StateObject private var model = AndroidTLRunModel()
    @State private var stats = "démarrage"
    @State private var barHidden = false
    @State private var showLog = false
    /// Qualité de rendu (résolution) : native par défaut depuis la 2.8.6.
    @State private var quality: TLRenderQuality = TLRenderQuality.current

    /// Échelle transmise à la vue du runtime (la vue est créée une fois par app
    /// et gardée pour la vie du processus : un changement s'applique au prochain lancement).
    private var renderScale: CGFloat {
        quality.scale(screenScale: UIScreen.main.scale)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            AndroidTLViewRepresentable(apk: plan.apk, extraApks: plan.extraApks, dataDir: plan.dataDir,
                                       engine: plan.engine, portrait: plan.portrait, scale: renderScale,
                                       onStats: { stats = $0 },
                                       onThreeFingerTap: { withAnimation(.easeInOut(duration: 0.15)) { barHidden.toggle() } })
                .ignoresSafeArea()
            VStack(spacing: 0) {
                if !barHidden { bar }
                Spacer()
                if !barHidden, model.statusIsFailed { failureCard }
            }
        }
        .statusBar(hidden: true)
        .onAppear {
            AndroidTLOrientation.set(plan.portrait ? .portrait : .landscape)
            UIApplication.shared.isIdleTimerDisabled = true
            model.start()
            LogManager.shared.addInfoLog("\(TLRenderQuality.logMarker) : \(quality.rawValue) (\(renderScale)×).")
            LogManager.shared.addInfoLog("\(AndroidTranslationEngine.logMarker) : écran ouvert — \(title) (\(plan.engineName)).")
        }
        .onDisappear {
            model.stop()
            UIApplication.shared.isIdleTimerDisabled = false
            AndroidTLOrientation.set(AndroidTLOrientation.standard)
        }
        .onReceive(NotificationCenter.default.publisher(for: AndroidTLView.appClosedItself)) { _ in
            presentationMode.wrappedValue.dismiss()
        }
        .sheet(isPresented: $showLog) { logSheet }
    }

    private var bar: some View {
        HStack(spacing: 10) {
            Button {
                model.stop()
                presentationMode.wrappedValue.dismiss()
            } label: {
                Label("Fermer", systemImage: "xmark").font(.system(size: 13, weight: .semibold))
            }
            .tint(.white)
            Circle()
                .fill(model.statusIsRunning ? Color.green : (model.statusIsFailed ? Color.red : Color.orange))
                .frame(width: 7, height: 7)
            Text(model.statusIsRunning ? title : model.statusText)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.white.opacity(0.85))
                .lineLimit(1)
            Spacer()
            Menu {
                ForEach(TLRenderQuality.allCases) { option in
                    Button {
                        quality = option
                        option.save()
                    } label: {
                        if quality == option {
                            Label("\(option.title) — \(option.detail(screenScale: UIScreen.main.scale))", systemImage: "checkmark")
                        } else {
                            Text("\(option.title) — \(option.detail(screenScale: UIScreen.main.scale))")
                        }
                    }
                }
                Divider()
                Text("Pris en compte au prochain lancement (redémarre Note's si une app tourne déjà).")
            } label: {
                Label("Qualité", systemImage: "rectangle.on.rectangle")
                    .font(.system(size: 12, weight: .semibold))
            }
            .tint(.white)
            if AndroidTLView.activeView?.offersKeyboardButton == true, model.statusIsRunning {
                Button {
                    AndroidTLView.activeView?.toggleKeyboardByHand()
                } label: {
                    Label("Clavier", systemImage: "keyboard").font(.system(size: 12, weight: .semibold))
                }
                .tint(.white)
            }
            if model.statusIsRunning {
                Text(stats)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.white.opacity(0.7))
                    .lineLimit(1)
            }
            Button {
                showLog = true
            } label: {
                Label("Journal", systemImage: "doc.text").font(.system(size: 12, weight: .semibold))
            }
            .tint(.white)
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { barHidden = true }
            } label: {
                Label("Masquer", systemImage: "eye.slash").font(.system(size: 12, weight: .semibold))
            }
            .tint(.white)
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
        .background(Color(white: 0.08).opacity(0.92))
    }

    private var failureCard: some View {
        VStack(spacing: 8) {
            Text("Le moteur n'a pas pu démarrer")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.white)
            Text("\(plan.engineName) · \(title). Ouvre le journal pour voir la cause.")
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.8))
                .multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button("Voir le journal") { showLog = true }
                Button("Fermer") { presentationMode.wrappedValue.dismiss() }
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(16)
        .background(Color.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.bottom, 24)
    }

    private var logSheet: some View {
        NavigationView {
            ScrollView {
                Text(model.logText.isEmpty ? "Aucune sortie pour le moment." : model.logText)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .textSelection(.enabled)
            }
            .navigationTitle("Journal — \(plan.engineName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarLeading) {
                    Button("Copier") { DiagnosticExport.copy(model.logText) }
                        .disabled(model.logText.isEmpty)
                    Button("Exporter") {
                        DiagnosticExport.share(model.logText, name: "journal-\(plan.engineName)")
                    }
                    .disabled(model.logText.isEmpty)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("OK") { showLog = false }
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}
