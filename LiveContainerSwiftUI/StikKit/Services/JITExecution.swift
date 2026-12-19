import Foundation

enum JITExecution {
    struct Outcome {
        let work: KeepAliveLiveActivity.Work
        let error: Error?
        let activityEnd: Task<Void, Never>?
        /// Chemin réellement utilisé : « attacher/détacher (aucun script) » ou
        /// « script <nom> (auto / forcé / fourni) ».
        let scriptPath: String
        /// Réponses brutes de debugserver (ou message d'erreur FFI) pour Attach / Detach.
        let attachResponse: String?
        let detachResponse: String?
        /// CS_DEBUGGED (csops) avant / après la session, pour le processus Note's.
        let flagBefore: Bool?
        let flagAfter: Bool?
        /// Sonde RWX (TXM uniquement) : nil = non testée.
        let probeResult: Bool?
        /// Verdict lisible : succès, succès avec avertissement, ou échec + raison.
        let verdict: String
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
        let mode = JITScriptMode.current
        let selfPID = Int(getpid())
        let isSelfTarget = (pid.map { $0 == selfPID } ?? false)
            || (bundleID != nil && bundleID == Bundle.main.bundleIdentifier)
        let hasTXM = ProcessInfo.processInfo.hasTXM
        JITResponseTrace.shared.reset()
        let flagBefore: Bool? = isSelfTarget ? SelfJIT.readDebuggedFlag() : nil
        var scriptPath = "attacher/détacher (aucun script)"
        var scriptAttached = false
        var confirmationBox: DetachConfirmationBox?
        var thrown: Error?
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
                if hasTXM {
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
            thrown = nil
        } catch is CancellationError {
            thrown = NSError(domain: "Notes", code: -1, userInfo: [
                NSLocalizedDescriptionKey: "Les réglages de connexion ont changé. Réessaie."
            ])
        } catch {
            LogManager.shared.addErrorLog(error.localizedDescription)
            thrown = error
        }

        let trace = JITResponseTrace.shared.snapshot()
        let boxedDetach = confirmationBox?.get()
        var finalError = thrown
        var verdict: String
        var flagAfter: Bool? = nil
        var probeResult: Bool? = nil

        // Verdict fondé sur le résultat réel (mediateur.md §8(d)) : le drapeau
        // CS_DEBUGGED (critère de LCBootstrap.checkJITEnabled) et, hors TXM, une
        // sonde fonctionnelle RWX. Sur TXM (iOS 26+), une page anonyme rendue
        // exécutable n'est pas exécutable (SIGKILL) : la sonde n'y est jamais
        // lancée ; le verdict reste fondé sur CS_DEBUGGED en attendant le substrat
        // self-JIT brk #0xf00d (M2). Une réponse « D » différente de OK n'est plus
        // un échec à elle seule si le JIT est prouvé actif ; un vrai échec n'est
        // jamais masqué.
        let jitActive: Bool?
        if let flagAfter {
            if !flagAfter {
                jitActive = false
            } else if hasTXM {
                jitActive = probeResult
            } else {
                jitActive = probeResult ?? true
            }
        } else {
            jitActive = nil
        }

        if let detachFailure = finalError as? DebugSessionFailure, detachFailure.isDetachFailure {
            if isSelfTarget, flagAfter == true, probeResult != false {
                finalError = nil
                var proof = "CS_DEBUGGED posé"
                if hasTXM {
                    proof += " ; sonde TXM non testable"
                } else if probeResult == true {
                    proof += " + sonde RWX OK"
                }
                verdict = "succès avec avertissement (D ≠ OK mais JIT prouvé : \(proof))"
                LogManager.shared.addInfoLog("JIT : détachement non confirmé (detach=\(JITDiagnostics.responseText(trace.detach))) mais JIT prouvé → succès avec avertissement.")
            } else if isSelfTarget, flagAfter == true, probeResult == false {
                verdict = "échec (détachement non confirmé ; CS_DEBUGGED posé mais sonde d'exécution en échec : JIT non prouvé)"
            } else if isSelfTarget, flagAfter == false {
                verdict = "échec (détachement non confirmé et CS_DEBUGGED non posé)"
            } else {
                verdict = "échec (\(detachFailure.localizedDescription))"
            }
        } else if let finalError {
            verdict = "échec (\(finalError.localizedDescription))"
        } else if isSelfTarget, jitActive == false {
            if flagAfter == true, probeResult == false {
                finalError = NSError(domain: "Notes", code: -3, userInfo: [
                    NSLocalizedDescriptionKey: "CS_DEBUGGED est posé mais la sonde d'exécution a échoué : JIT non prouvé."
                ])
                verdict = "échec (sonde d'exécution en échec)"
            } else {
                finalError = NSError(domain: "Notes", code: -3, userInfo: [
                    NSLocalizedDescriptionKey: "Le drapeau CS_DEBUGGED n'est pas posé après la session : JIT non actif."
                ])
                verdict = "échec (CS_DEBUGGED non posé)"
            }
        } else if scriptAttached {
            verdict = "succès (script, détachement confirmé : \(boxedDetach == true ? "oui" : "non"))"
        } else if isSelfTarget, jitActive == nil {
            verdict = hasTXM
                ? "succès avec avertissement (CS_DEBUGGED posé ; sonde TXM non testable tant que le protocole brk #0xf00d n'est pas en place)"
                : "succès non vérifié (session sans erreur, CS_DEBUGGED illisible)"
        } else {
            verdict = "succès (attacher/détacher confirmé)"
        }

        JITDiagnostics.record(path: scriptPath, attachResponse: trace.attach, detachResponse: trace.detach,
                              flagBefore: flagBefore, flagAfter: flagAfter, probe: probeResult,
                              verdict: verdict, error: finalError)
        let (work, activityEnd) = keepAlive.complete(error: finalError)
        let outcome = Outcome(work: work, error: finalError, activityEnd: activityEnd,
                              scriptPath: scriptPath, attachResponse: trace.attach, detachResponse: trace.detach,
                              flagBefore: flagBefore, flagAfter: flagAfter, probeResult: probeResult,
                              verdict: verdict)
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
