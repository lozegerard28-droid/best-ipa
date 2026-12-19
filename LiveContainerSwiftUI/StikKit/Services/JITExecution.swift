import Foundation

enum JITExecution {
    struct Outcome {
        let work: KeepAliveLiveActivity.Work
        let error: Error?
        let activityEnd: Task<Void, Never>?
        /// Chemin réellement utilisé : « attacher/détacher (aucun script) » ou
        /// « script <nom> (auto / forcé / fourni) ».
        let scriptPath: String
        /// Détachement confirmé : true = oui, false = non confirmé, nil = non testé.
        let detachConfirmed: Bool?
    }

    /// Boîte thread-safe : le callback du script tourne sur un autre thread que
    /// l'appel `debugApp`.
    private final class DetachConfirmationBox {
        private let lock = NSLock()
        private var stored: Bool?

        func set(_ value: Bool) {
            lock.lock()
            stored = value
            lock.unlock()
        }

        func get() -> Bool? {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }
    }

    static func run(
        bundleID: String?,
        pid: Int? = nil,
        scriptData: Data? = nil,
        scriptName: String? = nil,
        usesBackgroundRuntime: Bool = true,
        onScriptReady: @escaping (RunJSViewModel) -> Void
    ) -> Outcome {
        let keepAlive = DebugKeepAliveLease(usesBackgroundRuntime: usesBackgroundRuntime)
        defer { keepAlive.invalidate() }
        let failure: Error?
        let mode = JITScriptMode.current
        var scriptPath = "attacher/détacher (aucun script)"
        var scriptAttached = false
        var confirmationBox: DetachConfirmationBox?
        do {
            let configuration = try waitForDevice()
            let script = resolveScript(bundleID: bundleID, scriptData: scriptData,
                                       scriptName: scriptName, mode: mode)
            // Un script n'est utilisé que sur TXM/SPTM (iOS 26+). En mode Auto
            // (défaut), le script n'est choisi que pour les apps qui implémentent
            // brk #0xf00d (scriptData explicite ou script assigné/auto) : Note's
            // et une app ordinaire utilisent un simple vAttach + D, comme
            // StikDebug upstream. Les modes « Forcer … » envoient quand même un
            // script sur TXM pour trancher sur appareil (réglage avancé R2).
            let callback: DebugAppCallback?
            if let script {
                if ProcessInfo.processInfo.hasTXM {
                    let box = DetachConfirmationBox()
                    confirmationBox = box
                    scriptPath = script.origin
                    scriptAttached = true
                    callback = scriptCallback(data: script.data, name: script.name,
                                              resumeBundleID: pid == nil ? nil : bundleID,
                                              keepAlive: keepAlive, confirmBox: box,
                                              onScriptReady: onScriptReady)
                } else {
                    scriptPath = "attacher/détacher (script \(script.name) ignoré : TXM absent)"
                    callback = nil
                }
            } else {
                callback = nil
            }
            let logger: LogFunc = { message in
                if let message { LogManager.shared.addInfoLog(message) }
            }
            if let pid {
                guard let targetPID = Int32(exactly: pid), targetPID > 0 else {
                    throw NSError(domain: "Notes", code: -1, userInfo: [
                        NSLocalizedDescriptionKey: "Saisis un PID valide."
                    ])
                }
                try JITEnableContext.shared.debugApp(withPID: targetPID, configuration: configuration,
                                                     logger: logger, jsCallback: callback)
            } else if let bundleID {
                try JITEnableContext.shared.debugApp(withBundleID: bundleID, configuration: configuration,
                                                     logger: logger, jsCallback: callback)
            } else {
                throw NSError(domain: "Notes", code: -1, userInfo: [
                    NSLocalizedDescriptionKey: "Choisis une app ou saisis un PID valide."
                ])
            }
            failure = nil
        } catch is CancellationError {
            failure = NSError(domain: "Notes", code: -1, userInfo: [
                NSLocalizedDescriptionKey: "Les réglages de connexion ont changé. Réessaie."
            ])
        } catch {
            LogManager.shared.addErrorLog(error.localizedDescription)
            failure = error
        }
        let detachConfirmed: Bool?
        if let boxed = confirmationBox?.get() {
            detachConfirmed = boxed
        } else if failure != nil {
            detachConfirmed = false
        } else if scriptAttached {
            detachConfirmed = nil
        } else {
            // Attacher/détacher simple terminé sans erreur.
            detachConfirmed = true
        }
        JITDiagnostics.record(path: scriptPath, detachConfirmed: detachConfirmed, error: failure)
        let (work, activityEnd) = keepAlive.complete(error: failure)
        let outcome = Outcome(work: work, error: failure, activityEnd: activityEnd,
                              scriptPath: scriptPath, detachConfirmed: detachConfirmed)
        LogManager.shared.addInfoLog("JIT : \(JITDiagnostics.summary(outcome))")
        return outcome
    }

    /// Choisit le script selon le mode : explicite (`scriptData`), forcé
    /// (universal.js / legacy.js), ou Auto (script assigné / auto de l'app).
    private static func resolveScript(
        bundleID: String?,
        scriptData: Data?,
        scriptName: String?,
        mode: JITScriptMode
    ) -> (data: Data, name: String, origin: String)? {
        if let scriptData {
            let name = scriptName ?? bundleID ?? "Script"
            return (scriptData, name, "script \(name) (fourni)")
        }
        switch mode {
        case .forceUniversal:
            guard let script = ScriptStore.script(named: "universal.js") else { return nil }
            return (script.data, script.name, "script universal.js (forcé)")
        case .forceLegacy:
            guard let script = ScriptStore.script(named: "legacy.js") else { return nil }
            return (script.data, script.name, "script legacy.js (forcé)")
        case .auto:
            break
        }
        guard let bundleID, let script = ScriptStore.preferredScript(for: bundleID) else { return nil }
        return (script.data, script.name, "script \(script.name) (auto)")
    }

    private static func scriptCallback(data: Data, name: String, resumeBundleID: String?,
                                       keepAlive: DebugKeepAliveLease,
                                       confirmBox: DetachConfirmationBox,
                                       onScriptReady: @escaping (RunJSViewModel) -> Void) -> DebugAppCallback {
        { pid, debugProxy, remoteServer, semaphore in
            let model = RunJSViewModel(pid: Int(pid), debugProxy: debugProxy, remoteServer: remoteServer,
                                       semaphore: semaphore, resumeBundleID: resumeBundleID)
            var succeeded = false
            var confirmed = false
            keepAlive.scriptDidStart(model, name: name)
            defer {
                confirmBox.set(confirmed)
                keepAlive.scriptDidFinish(succeeded: succeeded, output: model.activityOutput,
                                           attachUnconfirmed: model.attachUnconfirmed)
            }
            DispatchQueue.main.async { onScriptReady(model) }
            do {
                succeeded = try model.runScript(data: data, name: name,
                                               onOutput: KeepAliveLiveActivity.isEnabled ? keepAlive.scriptDidLog : nil)
            } catch {
                semaphore.signal()
                LogManager.shared.addErrorLog("Script error: \(error.localizedDescription)")
            }
            confirmed = model.didConfirmDetach
            return confirmed
        }
    }

    private static func waitForDevice() throws -> DeviceConnectionContext.Configuration {
        let configuration = DispatchQueue.main.sync {
            let configuration = DeviceConnectionContext.Configuration()
            startTunnelInBackground(showErrorUI: false)
            return configuration
        }
        let deadline = Date().addingTimeInterval(20)
        repeat {
            let state = DispatchQueue.main.sync {
                let tunnel = TunnelManager.shared
                return (ready: MountingProgress.shared.coolisMounted && tunnel.connectedConfiguration == configuration,
                        error: tunnel.lastError)
            }
            guard configuration == .init() else { throw CancellationError() }
            if let error = state.error { throw error }
            if state.ready { return configuration }
            Thread.sleep(forTimeInterval: 0.25)
        } while Date() < deadline
        throw NSError(domain: "Notes", code: -2, userInfo: [
            NSLocalizedDescriptionKey: "Connexion à l'appareil trop longue — vérifie le VPN Note's et l'appairage."
        ])
    }
}
