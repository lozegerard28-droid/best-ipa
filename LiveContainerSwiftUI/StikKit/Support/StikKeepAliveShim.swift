//
//  StikKeepAliveShim.swift
//  Note's (StikKit)
//
//  Shim de compatibilité : les modules portés de StikDebug utilisent la pile
//  Keep-alive de StikDebug (Live Activities, audio silencieux, VPN guidé) pour
//  survivre en arrière-plan. Note's l'implémentera à sa façon (phase B) : ce
//  shim fournit des types no-op avec la MÊME API, de sorte que les fichiers
//  portés restent PRISTINES (re-synchronisables depuis StikDebug upstream).
//  + helpers iOS 15 (partage, API documentsDirectory, LoopbackVPNSetupView).
//

import AVFoundation
import Foundation
import CoreLocation
import MapKit
import SwiftUI
import UIKit

// MARK: - KeepAliveActivityAttributes (attributs de Live Activity — no-op ici)

enum KeepAliveActivityAttributes {
    struct RouteMetrics {
        let distance: CLLocationDistance
        let duration: TimeInterval

        init(distance: CLLocationDistance, duration: TimeInterval) {
            self.distance = distance
            self.duration = duration
        }
    }
}

// MARK: - KeepAliveMethod (méthode de survie en arrière-plan)

enum KeepAliveMethod: String {
    case silentAudio, backgroundLocation, liveActivities

    private static let storageKey = "notes.keepAliveMethod"

    static var defaultMethod: Self { .silentAudio }

    static var current: Self {
        // Note's n'utilise pas encore les Live Activities : l'audio silencieux
        // et la localisation sont les deux méthodes de survie actives.
        let stored = UserDefaults.standard.string(forKey: storageKey).flatMap(Self.init(rawValue:)) ?? defaultMethod
        return stored == .liveActivities ? .silentAudio : stored
    }

    static func select(_ method: KeepAliveMethod) {
        let target: KeepAliveMethod = method == .liveActivities ? .silentAudio : method
        let previous = current
        guard target != previous else { return }
        UserDefaults.standard.set(target.rawValue, forKey: storageKey)
        BackgroundAudioManager.shared.configurationDidChange()
        BackgroundLocationManager.shared.configurationDidChange()
        if target == .backgroundLocation {
            BackgroundLocationManager.shared.requestAuthorizationIfNeeded()
        }
    }

    static func migrateSelection() {}
}

// MARK: - KeepAliveLiveActivity (Live Activities — no-op)

enum KeepAliveLiveActivity {
    final class Session {
        let id = String()
    }

    enum Work: String, Equatable {
        case location
        case route
        case pairingConfirmation
        case pairingSetup
        case paired
        case vpnConnect
        case vpnSetup
        case script
        case stoppingScript
        case scriptStopped
        case scriptFinished
        case scriptFailed
        case finishingJIT
        case attachFailed
        case detachFailed
        case jit
        case jitFailed
        case jitComplete
    }

    static var isAvailable: Bool { false }
    static var isEnabled: Bool { false }
    /// Note's tourne comme app autonome MAIS le rappel post-VPN doit revenir
    /// vers Note's : « false » donne le schéma enregistré (livecontainer/notes2/notes3).
    static var isStandalone: Bool { false }

    static func start(
        _ work: Work,
        detail: String? = nil,
        routeProgress: Double? = nil,
        routeMetrics: KeepAliveActivityAttributes.RouteMetrics? = nil
    ) -> Session? { nil }

    static func update(
        _ session: Session?,
        work: Work,
        detail: String? = nil,
        isPaused: Bool = false,
        routeProgress: Double? = nil,
        routeMetrics: KeepAliveActivityAttributes.RouteMetrics? = nil
    ) {}

    @discardableResult
    static func end(_ session: Session?, completion: Work? = nil, detail: String? = nil) -> Task<Void, Never>? { nil }

    static func requestFirstBackgroundAlert(_ session: Session?) {}
    static func requestHandoffAlert(_ session: Session?) {}

    /// Ouverture guidée des apps VPN (clashmi / localdevvpn / sing-box).
    /// Shim : on tente l'ouverture réelle de l'URL, puis on enchaîne la suite.
    static func openVPN(
        _ url: URL,
        work: Work,
        detail: String? = nil,
        completion: (() -> Void)? = nil
    ) {
        UIApplication.shared.open(url) { _ in
            completion?()
        }
    }
}

// MARK: - BackgroundAudioManager (audio silencieux réel)

/// Garde l'app éveillée en arrière-plan (JIT, appairage, GPS) en jouant un
/// buffer PCM silencieux en boucle, comme StikDebug. Repris de StikDebug
/// (`BackgroundAudioManager.swift`, GPL-3.0).
final class BackgroundAudioManager: NSObject {
    static let shared = BackgroundAudioManager()

    private var engine = AVAudioEngine()
    private var player = AVAudioPlayerNode()
    private var isRunning = false
    private var activityCount = 0
    private var liveActivityDebugCount = 0
    private var healthCheckTimer: Timer?
    private var isInBackground = UIApplication.shared.applicationState == .background

    private override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(didEnterBackground(_:)),
                                               name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(willEnterForeground(_:)),
                                               name: UIApplication.willEnterForegroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleInterruption),
                                               name: AVAudioSession.interruptionNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleMediaServicesReset),
                                               name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
    }

    func configurationDidChange() {
        refreshRunningState()
    }

    func requestStart() {
        activityCount += 1
        refreshRunningState()
    }

    func requestStop() {
        activityCount = max(activityCount - 1, 0)
        refreshRunningState()
    }

    func requestLiveActivityDebugAudio() {
        liveActivityDebugCount += 1
        refreshRunningState()
    }

    func releaseLiveActivityDebugAudio() {
        liveActivityDebugCount = max(liveActivityDebugCount - 1, 0)
        refreshRunningState()
    }

    private func refreshRunningState() {
        let method = KeepAliveMethod.current
        let shouldRun = isInBackground && (
            (activityCount > 0 && (method == .silentAudio || method == .liveActivities)) ||
            (liveActivityDebugCount > 0 && method == .liveActivities)
        )
        guard shouldRun != isRunning else {
            if shouldRun { recoverIfNeeded() }
            return
        }

        isRunning = shouldRun
        if shouldRun {
            startEngine()
            startHealthCheck()
        } else {
            healthCheckTimer?.invalidate()
            healthCheckTimer = nil
            player.stop()
            engine.stop()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    @objc private func didEnterBackground(_ notification: Notification) {
        isInBackground = true
        refreshRunningState()
    }

    @objc private func willEnterForeground(_ notification: Notification) {
        isInBackground = false
        refreshRunningState()
    }

    private func startEngine() {
        do {
            engine.stop()
            player.stop()
            engine = AVAudioEngine()
            player = AVAudioPlayerNode()

            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, options: .mixWithOthers)
            try session.setActive(true)

            engine.attach(player)
            let format = engine.mainMixerNode.outputFormat(forBus: 0)
            engine.connect(player, to: engine.mainMixerNode, format: format)

            scheduleSilence()
            try engine.start()
            player.play()
        } catch {
            LogManager.shared.addErrorLog("BackgroundAudioManager: \(error.localizedDescription)")
        }
    }

    private func scheduleSilence() {
        let format = engine.mainMixerNode.outputFormat(forBus: 0)
        let frameCount = AVAudioFrameCount(format.sampleRate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else { return }
        buffer.frameLength = frameCount
        // Signal inaudible (~-80 dBFS, sinusoïde très faible) au lieu de zéros
        // purs : iOS peut suspendre une app qui ne joue que du silence
        // numérique. Le son reste inaudible (cf. StikDebug #432).
        if let channels = buffer.floatChannelData {
            let amplitude: Float = 0.0001
            let frequency = 220.0
            let step = 2.0 * Double.pi * frequency / max(format.sampleRate, 1)
            for channel in 0..<Int(format.channelCount) {
                let samples = channels[channel]
                for frame in 0..<Int(frameCount) {
                    samples[frame] = amplitude * Float(sin(step * Double(frame)))
                }
            }
        }
        player.scheduleBuffer(buffer, at: nil, options: .loops)
    }

    private func startHealthCheck() {
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            self?.recoverIfNeeded()
        }
        RunLoop.main.add(timer, forMode: .common)
        healthCheckTimer = timer
    }

    private func recoverIfNeeded() {
        guard isRunning, !engine.isRunning || !player.isPlaying else { return }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            if !engine.isRunning {
                try engine.start()
            }
            player.play()
        } catch {
            // Session encore tenue par une autre app — nouvel essai au prochain tick.
        }
    }

    @objc private func handleInterruption(_ notification: Notification) {
        guard let typeValue = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue),
              type == .ended, isRunning else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        if !engine.isRunning { try? engine.start() }
        player.play()
    }

    @objc private func handleMediaServicesReset() {
        guard isRunning else { return }
        engine = AVAudioEngine()
        player = AVAudioPlayerNode()
        startEngine()
    }
}

// MARK: - LoopbackVPNSetupView (assistant boucle locale : LocalDevVPN d'abord)

struct LoopbackVPNSetupView: View {
    @Environment(\.presentationMode) private var presentationMode
    @StateObject private var vpn = LocalDevVPNManager.shared

    private let clashMiAppStoreURL = URL(string: "https://apps.apple.com/app/clash-mi/id6744321968")!
    private let clashMiProfileURL = URL(string: "clashmi://install-config?url=https%3A%2F%2Fraw.githubusercontent.com%2FStikDebug%2FStikDebug%2Frefs%2Fheads%2Fmain%2Floopback.yaml&name=loopback.yaml")!

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("Méthode principale — LocalDevVPN"),
                        footer: Text("La méthode de la spec : installe LocalDevVPN depuis l'App Store si besoin, puis touche « Activer LocalDevVPN et revenir ». Note's revient tout seul et le VPN est actif.")) {
                    if vpn.appInstalled {
                        Button {
                            vpn.openAndEnable()
                        } label: {
                            Label("Activer LocalDevVPN et revenir", systemImage: "play.circle.fill")
                        }
                    } else {
                        Link(destination: vpn.appStoreURL) {
                            Label("Installer LocalDevVPN (App Store)", systemImage: "arrow.down.app")
                        }
                    }
                    Button {
                        vpn.openApp()
                    } label: {
                        Label("Ouvrir LocalDevVPN", systemImage: "shield.lefthalf.filled")
                    }
                }

                Section(header: Text("Solution de repli — Clash Mi (loopback.yaml)"),
                        footer: Text("Importe le profil une seule fois. Dans Clash Mi, sélectionne loopback.yaml et active le VPN, puis reviens dans Note's.")) {
                    Link(destination: clashMiAppStoreURL) {
                        Label("Télécharger Clash Mi", systemImage: "arrow.down.app")
                    }
                    Button {
                        KeepAliveLiveActivity.openVPN(clashMiProfileURL, work: .vpnSetup) {
                            UIApplication.shared.open(clashMiAppStoreURL)
                        }
                    } label: {
                        Label("Importer le profil de boucle", systemImage: "square.and.arrow.down")
                    }
                    Button {
                        if let bundled = Bundle(for: LocalDevVPNManager.self).url(forResource: "loopback", withExtension: "yaml") {
                            stikPresentShareSheet(items: [bundled])
                        }
                    } label: {
                        Label("Exporter le profil (fichier)", systemImage: "doc.on.doc")
                    }
                }

                Section(header: Text("Autres apps VPN compatibles")) {
                    Button {
                        if let url = URL(string: "sing-box://") {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        Label("Ouvrir sing-box", systemImage: "box.stack")
                    }
                }
            }
            .navigationTitle("Boucle locale")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("OK") { presentationMode.wrappedValue.dismiss() }
                }
            }
            .onAppear {
                vpn.refresh()
            }
        }
        .navigationViewStyle(.stack)
    }
}

// MARK: - Helpers iOS 15 (partage système, documentsDirectory)

/// Partage via UIActivityViewController depuis le contrôleur le plus haut.
func stikPresentShareSheet(items: [Any]) {
    guard let scene = UIApplication.shared.connectedScenes
        .compactMap({ $0 as? UIWindowScene }).first,
          var top = scene.keyWindow?.rootViewController else { return }
    while let presented = top.presentedViewController { top = presented }
    let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
    if let pop = sheet.popoverPresentationController {
        pop.sourceView = top.view
        pop.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
    }
    top.present(sheet, animated: true)
}

extension URL {
    /// API iOS 16 `URL.documentsDirectory` — équivalent iOS 15 pour les fichiers portés.
    static var documentsDirectory15: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
}
