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
        /// Sonde d'exécution hors TXM : nil = non testée.
        let probeResult: Bool?
        /// Substrat self-JIT TXM (brk #0xf00d) : statut lisible, nil = sans objet.
        let substrate: String?
        /// Fin des journaux du script JS (diagnostic TXM), nil = sans objet.
        let scriptTrace: String?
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

    /// Résultat du thread qui réclame la région self-JIT pendant la session.
    private final class SubstrateResultBox {
        private let lock = NSLock()
        private let semaphore = DispatchSemaphore(value: 0)
        private var stored: SelfJIT.SubstrateOutcome?

        func set(_ outcome: SelfJIT.SubstrateOutcome) {
            lock.lock()
            stored = outcome
            lock.unlock()
            semaphore.signal()
        }

        func wait(timeout: TimeInterval) -> SelfJIT.SubstrateOutcome? {
            _ = semaphore.wait(timeout: .now() + timeout)
            lock.lock()
            defer { lock.unlock() }
            return stored
        }
    }

    /// Conserve la fin des journaux du script (thread du script) pour le diagnostic.
    private final class ScriptLogBox {
        private let lock = NSLock()
        private var lines: [String] = []

        func set(_ newLines: [String]) {
            lock.lock()
            lines = newLines
            lock.unlock()
        }

        func summary() -> String? {
            lock.lock()
            defer { lock.unlock() }
            let cleaned = lines.map { line -> String in
                let collapsed = line.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                return String(collapsed.prefix(110))
            }.filter { !$0.isEmpty }
            guard !cleaned.isEmpty else { return nil }
            return String(cleaned.suffix(5).joined(separator: " | ").prefix(420))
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

        // Substrat self-JIT (TXM) : région RX 256 Mio via brk #0xf00d + alias RW
        // + auto-test d'exécution (M2). Une seule allocation par vie de processus :
        // si la région est déjà prête, un simple vAttach + D suffit.
        let substrateAlreadyReady = isSelfTarget && hasTXM && SelfJIT.substrateReady
        let wantsSubstrate = isSelfTarget && hasTXM && !substrateAlreadyReady && mode != .forceLegacy
        let substrateBox = SubstrateResultBox()
        let scriptLogBox = ScriptLogBox()
        let attachSemaphore = DispatchSemaphore(value: 0)
        var substrateStarted = false

        do {
            let configuration = try waitForDevice()
            let script = resolveScript(bundleID: bundleID, scriptData: scriptData,
                                       scriptName: scriptName, mode: mode,
                                       isSelfTarget: isSelfTarget, hasTXM: hasTXM)
            // Le thread du substrat n'attend la confirmation d'attache qu'à partir
            // d'ici (tunnel déjà prêt) : l'attente de 45 s ne consomme plus le
            // temps de connexion du tunnel / RSD, sinon le sémaphore expirait
            // avant même le vAttach (faux « attache non confirmée » constaté
            // sur appareil en 2.5.7).
            if wantsSubstrate, script != nil {
                substrateStarted = true
                let box = substrateBox
                let sem = attachSemaphore
                DispatchQueue(label: "notes.selfjit.substrate", qos: .userInitiated).async {
                    box.set(SelfJIT.claimSubstrate(afterAttach: sem))
                }
            }
            // Un script n'est utilisé que sur TXM/SPTM (iOS 26+). En mode Auto
            // (défaut), le script n'est choisi que pour Note's sur TXM (substrat
            // self-JIT, universal.js) et pour les apps qui implémentent
            // brk #0xf00d (scriptData explicite ou script assigné/auto). Les
            // modes « Forcer … » envoient quand même un script sur TXM pour
            // trancher sur appareil (réglage avancé R2).
            let callback: DebugAppCallback?
            if let script, hasTXM {
                let box = DetachConfirmationBox()
                confirmationBox = box
                scriptPath = script.origin
                scriptAttached = true
                // Ne jamais « relancer » Note's lui-même (resumeBundleID nil) :
                // seul le PID d'une autre app est ramené au premier plan.
                let resumeBundleID: String? = (pid != nil && bundleID != nil
                    && bundleID != Bundle.main.bundleIdentifier) ? bundleID : nil
                callback = scriptCallback(data: script.data, name: script.name,
                                          resumeBundleID: resumeBundleID,
                                          keepAlive: keepAlive, confirmBox: box,
                                          logBox: scriptLogBox,
                                          onAttachConfirmed: wantsSubstrate ? { attachSemaphore.signal() } : nil,
                                          onScriptReady: onScriptReady)
            } else {
                if let script, !hasTXM {
                    scriptPath = "attacher/détacher (script \(script.name) ignoré : TXM absent)"
                } else if substrateAlreadyReady, !wantsSubstrate {
                    scriptPath = "attacher/détacher (JIT déjà prouvé, région self-JIT prête)"
                } else if isSelfTarget, hasTXM, mode == .forceLegacy {
                    scriptPath = "attacher/détacher (legacy.js : substrat non testé)"
                }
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
        // Mesure réelle du drapeau après la session (critère de LCBootstrap).
        let flagAfter: Bool? = isSelfTarget ? SelfJIT.pollDebuggedFlag(timeout: 2.0, interval: 0.2) : nil
        var probeResult: Bool? = nil
        var substrateOutcome: SelfJIT.SubstrateOutcome? = nil
        let isDetachFailure = (finalError as? DebugSessionFailure)?.isDetachFailure ?? false

        if substrateStarted, finalError == nil || isDetachFailure {
            substrateOutcome = substrateBox.wait(timeout: 15.0)
        }
        // Hors TXM, la sonde fonctionnelle n'est lancée que si CS_DEBUGGED est posé.
        if isSelfTarget, !hasTXM, flagAfter == true {
            probeResult = SelfJIT.probeExecutableMemory()
        }

        if isSelfTarget, hasTXM {
            // --- TXM : la seule preuve réelle est l'auto-test du substrat brk #0xf00d ---
            if wantsSubstrate {
                if let sub = substrateOutcome, sub.ok {
                    // L'auto-test est la preuve réelle : le code généré s'est exécuté
                    // via la région RX préparée par le débogueur. CS_DEBUGGED et la
                    // confirmation de détachement sont des indices secondaires : sur
                    // une session de Note's sur lui-même, D peut finir en socket reset
                    // alors que le détachement a bien eu lieu et que la région reste
                    // exécutable.
                    let flagAfterText: String = flagAfter == true ? "oui" : (flagAfter == false ? "non" : "?")
                    let attachedText: String = sub.attachedFlag == true ? "oui" : (sub.attachedFlag == false ? "non" : "?")
                    if isDetachFailure {
                        finalError = nil
                        verdict = "succès avec avertissement (JIT prouvé : auto-test brk #0xf00d OK ; CS_DEBUGGED en session \(attachedText), après \(flagAfterText) ; D ≠ OK)"
                        LogManager.shared.addInfoLog("JIT : détachement non confirmé (detach=\(JITDiagnostics.responseText(trace.detach))) mais auto-test OK → JIT prouvé.")
                    } else if let error = finalError {
                        verdict = "échec (\(error.localizedDescription))"
                    } else if flagAfter == true {
                        verdict = "succès (JIT prouvé : auto-test brk #0xf00d OK ; CS_DEBUGGED oui ; \(sub.status))"
                    } else {
                        verdict = "succès (JIT prouvé : auto-test brk #0xf00d OK ; CS_DEBUGGED \(flagAfterText) — non requis sur TXM ; \(sub.status))"
                    }
                } else {
                    // Le substrat n'a pas donné de preuve d'exécution. On distingue :
                    // - vraie erreur de session (attache refusée…) → échec honnête ;
                    // - échec fonctionnel du substrat (région refusée, alias RW
                    //   refusé, auto-test raté) → échec explicite SANS l'erreur de
                    //   détachement qui masquait la cause ;
                    // - substrat non exécuté (attache non confirmée, sonde non
                    //   servie) avec CS_DEBUGGED posé en session ou après → spec
                    //   mediateur.md §8(d)(3) : « succès avec avertissement »,
                    //   jamais le bloc d'erreur « could not confirm detach ».
                    let subStatus = substrateOutcome?.status
                        ?? (substrateStarted ? "non confirmé" : "non lancé (script absent)")
                    let sessionFailed = finalError != nil && !isDetachFailure
                    let autoTestFailed = subStatus.contains("auto-test")
                        || subStatus.contains("région RX refusée")
                        || subStatus.contains("alias RW refusé")
                    let flagSet = flagAfter == true || substrateOutcome?.attachedFlag == true
                    let attachedText: String = substrateOutcome?.attachedFlag == true ? "oui"
                        : (substrateOutcome?.attachedFlag == false ? "non" : "?")
                    let flagAfterText: String = flagAfter == true ? "oui" : (flagAfter == false ? "non" : "?")
                    if sessionFailed, let error = finalError {
                        verdict = "échec (\(error.localizedDescription) ; substrat JIT : \(subStatus))"
                    } else if autoTestFailed {
                        finalError = NSError(domain: "Notes", code: -4, userInfo: [
                            NSLocalizedDescriptionKey: "Substrat JIT : \(subStatus)"
                        ])
                        verdict = "échec (substrat JIT : \(subStatus))"
                    } else if flagSet {
                        finalError = nil
                        verdict = "succès avec avertissement (CS_DEBUGGED posé : en session \(attachedText), après \(flagAfterText) ; auto-test du substrat non exécuté : \(subStatus))"
                    } else if flagAfter == false {
                        finalError = NSError(domain: "Notes", code: -3, userInfo: [
                            NSLocalizedDescriptionKey: "Le drapeau CS_DEBUGGED n'est pas posé après la session : JIT non actif."
                        ])
                        verdict = "échec (CS_DEBUGGED non posé ; substrat JIT : \(subStatus))"
                    } else if let error = finalError {
                        verdict = "échec (substrat JIT : \(subStatus) ; \(error.localizedDescription))"
                    } else {
                        finalError = NSError(domain: "Notes", code: -4, userInfo: [
                            NSLocalizedDescriptionKey: "Substrat JIT : \(subStatus)"
                        ])
                        verdict = "échec (substrat JIT : \(subStatus))"
                    }
                }
            } else if substrateAlreadyReady {
                // La région self-JIT est déjà allouée et prouvée par un auto-test
                // précédent : c'est la preuve fonctionnelle, CS_DEBUGGED n'est
                // plus requis pour les activations suivantes.
                if let error = finalError {
                    if isDetachFailure {
                        finalError = nil
                        verdict = "succès avec avertissement (D ≠ OK mais région self-JIT déjà prête : \(SelfJIT.substrateSize >> 20) Mio)"
                    } else {
                        verdict = "échec (\(error.localizedDescription))"
                    }
                } else {
                    verdict = "succès (JIT déjà prouvé : région self-JIT prête \(SelfJIT.substrateSize >> 20) Mio)"
                }
            } else {
                // legacy.js forcé (diagnostic) : sert brk #0x69, pas le substrat.
                if let error = finalError {
                    verdict = "échec (\(error.localizedDescription))"
                } else if flagAfter == false {
                    finalError = NSError(domain: "Notes", code: -3, userInfo: [
                        NSLocalizedDescriptionKey: "Le drapeau CS_DEBUGGED n'est pas posé après la session : JIT non actif."
                    ])
                    verdict = "échec (CS_DEBUGGED non posé)"
                } else {
                    let detachText = boxedDetach == true ? "oui" : "non"
                    verdict = "succès avec avertissement (script legacy.js, détachement confirmé : \(detachText) ; substrat JIT non testé : legacy.js ne sert pas brk #0xf00d)"
                }
            }
        } else if isSelfTarget {
            // --- Hors TXM : drapeau CS_DEBUGGED + sonde fonctionnelle RWX ---
            if let detachFailure = finalError as? DebugSessionFailure, detachFailure.isDetachFailure {
                if flagAfter == true, probeResult != false {
                    finalError = nil
                    let proof = probeResult == true ? "CS_DEBUGGED posé + sonde RWX OK" : "CS_DEBUGGED posé ; sonde non testable"
                    verdict = "succès avec avertissement (D ≠ OK mais JIT prouvé : \(proof))"
                    LogManager.shared.addInfoLog("JIT : détachement non confirmé (detach=\(JITDiagnostics.responseText(trace.detach))) mais JIT prouvé → succès avec avertissement.")
                } else if flagAfter == true, probeResult == false {
                    verdict = "échec (détachement non confirmé ; CS_DEBUGGED posé mais sonde d'exécution en échec : JIT non prouvé)"
                } else if flagAfter == false {
                    verdict = "échec (détachement non confirmé et CS_DEBUGGED non posé)"
                } else {
                    verdict = "échec (\(detachFailure.localizedDescription))"
                }
            } else if let error = finalError {
                verdict = "échec (\(error.localizedDescription))"
            } else if flagAfter == false {
                finalError = NSError(domain: "Notes", code: -3, userInfo: [
                    NSLocalizedDescriptionKey: "Le drapeau CS_DEBUGGED n'est pas posé après la session : JIT non actif."
                ])
                verdict = "échec (CS_DEBUGGED non posé)"
            } else if flagAfter == true, probeResult == false {
                finalError = NSError(domain: "Notes", code: -3, userInfo: [
                    NSLocalizedDescriptionKey: "CS_DEBUGGED est posé mais la sonde d'exécution a échoué : JIT non prouvé."
                ])
                verdict = "échec (sonde d'exécution en échec)"
            } else if probeResult == true {
                verdict = "succès (JIT prouvé : CS_DEBUGGED + sonde d'exécution OK)"
            } else {
                verdict = "succès avec avertissement (CS_DEBUGGED posé ; sonde non testable)"
            }
        } else {
            // --- Autre app ---
            if let error = finalError {
                verdict = "échec (\(error.localizedDescription))"
            } else if scriptAttached {
                verdict = "succès (script, détachement confirmé : \(boxedDetach == true ? "oui" : "non"))"
            } else {
                verdict = "succès (attacher/détacher confirmé)"
            }
        }

        let substrateText: String? = {
            guard isSelfTarget, hasTXM else { return nil }
            if substrateAlreadyReady {
                return "déjà prêt (\(SelfJIT.substrateSize >> 20) Mio, prouvé à l'essai précédent)"
            }
            if wantsSubstrate {
                return substrateOutcome?.status ?? "non confirmé"
            }
            return "non testé (legacy.js)"
        }()

        let scriptTrace: String? = isSelfTarget ? scriptLogBox.summary() : nil
        JITDiagnostics.record(path: scriptPath, attachResponse: trace.attach, detachResponse: trace.detach,
                              flagBefore: flagBefore, flagAfter: flagAfter, probe: probeResult,
                              substrate: substrateText, scriptTrace: scriptTrace,
                              verdict: verdict, error: finalError)
        let (work, activityEnd) = keepAlive.complete(error: finalError)
        let outcome = Outcome(work: work, error: finalError, activityEnd: activityEnd,
                              scriptPath: scriptPath, attachResponse: trace.attach, detachResponse: trace.detach,
                              flagBefore: flagBefore, flagAfter: flagAfter, probeResult: probeResult,
                              substrate: substrateText, scriptTrace: scriptTrace, verdict: verdict)
        LogManager.shared.addInfoLog("JIT : \(JITDiagnostics.summary(outcome))")
        return outcome
    }

    /// Choisit le script selon le mode : explicite (`scriptData`), forcé
    /// (universal.js / legacy.js), ou Auto (Note's TXM → universal.js pour le
    /// substrat self-JIT ; autre app → script assigné / auto de l'app).
    private static func resolveScript(
        bundleID: String?,
        scriptData: Data?,
        scriptName: String?,
        mode: JITScriptMode,
        isSelfTarget: Bool,
        hasTXM: Bool
    ) -> (data: Data, name: String, origin: String)? {
        if let scriptData {
            let name = scriptName ?? bundleID ?? "Script"
            return (scriptData, name, "script \(name) (fourni)")
        }
        if isSelfTarget, hasTXM {
            switch mode {
            case .forceLegacy:
                guard let script = ScriptStore.script(named: "legacy.js") else { return nil }
                return (script.data, script.name, "script legacy.js (forcé)")
            case .forceUniversal:
                guard let script = ScriptStore.script(named: "universal.js") else { return nil }
                return (script.data, script.name, "script universal.js (forcé, substrat JIT)")
            case .auto:
                if SelfJIT.substrateReady { return nil }
                guard let script = ScriptStore.script(named: "universal.js") else { return nil }
                return (script.data, script.name, "script universal.js (auto, substrat JIT)")
            }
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
                                       logBox: ScriptLogBox? = nil,
                                       onAttachConfirmed: (() -> Void)? = nil,
                                       onScriptReady: @escaping (RunJSViewModel) -> Void) -> DebugAppCallback {
        { pid, debugProxy, remoteServer, semaphore in
            let model = RunJSViewModel(pid: Int(pid), debugProxy: debugProxy, remoteServer: remoteServer,
                                       semaphore: semaphore, resumeBundleID: resumeBundleID)
            model.onAttachConfirmed = onAttachConfirmed
            var succeeded = false
            var confirmed = false
            keepAlive.scriptDidStart(model, name: name)
            defer {
                confirmBox.set(confirmed)
                logBox?.set(model.traceSnapshot())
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
