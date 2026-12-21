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
        if substrateAlreadyReady {
            // La région self-JIT est déjà allouée et prouvée par un auto-test
            // précédent : aucune session débogueur n'est nécessaire (et sur TXM
            // un processus ne peut pas s'attacher lui-même).
            let flagAfterEarly = SelfJIT.readDebuggedFlag()
            let size = SelfJIT.substrateSize >> 20
            let path = "attacher/détacher (JIT déjà prouvé, région self-JIT prête)"
            let substrateText = "déjà prêt (\(size) Mio, prouvé à l'essai précédent)"
            let verdict = "succès (JIT déjà prouvé : \(size) Mio prêts, région self-JIT prête)"
            JITDiagnostics.record(path: path, attachResponse: nil, detachResponse: nil,
                                  flagBefore: flagBefore, flagAfter: flagAfterEarly, probe: nil,
                                  substrate: substrateText, scriptTrace: nil,
                                  verdict: verdict, error: nil)
            let (work, activityEnd) = keepAlive.complete(error: nil)
            let outcome = Outcome(work: work, error: nil, activityEnd: activityEnd,
                                  scriptPath: path, attachResponse: nil, detachResponse: nil,
                                  flagBefore: flagBefore, flagAfter: flagAfterEarly, probeResult: nil,
                                  substrate: substrateText, scriptTrace: nil, verdict: verdict)
            LogManager.shared.addInfoLog("JIT : \(JITDiagnostics.summary(outcome))")
            return outcome
        }
        let substrateBox = SubstrateResultBox()
        let scriptLogBox = ScriptLogBox()
        var helperLaunch: SelfJITHelper.Launch?
        var substrateStarted = false

        do {
            let configuration = try waitForDevice()
            let script = resolveScript(bundleID: bundleID, scriptData: scriptData,
                                       scriptName: scriptName, mode: mode,
                                       isSelfTarget: isSelfTarget, hasTXM: hasTXM)
            // Note's sur TXM : l'aide JIT (processus séparé) fait tout le travail
            // de débogueur — un processus ne peut pas s'attacher à lui-même
            // (deadlock). Elle attache, sert le script, accorde la région 256 Mio
            // puis se détache ; Note's ne lance aucune session sur lui-même.
            // Hors TXM et pour les autres apps : session StikKit inchangée.
            let usesHelper = isSelfTarget && hasTXM
            let callback: DebugAppCallback?
            if usesHelper {
                guard let script else {
                    throw NSError(domain: "Notes", code: -5, userInfo: [
                        NSLocalizedDescriptionKey: "Aide JIT : script JIT introuvable dans l'application (universal.js)."
                    ])
                }
                guard let scriptText = String(data: script.data, encoding: .utf8), !scriptText.isEmpty else {
                    throw NSError(domain: "Notes", code: -5, userInfo: [
                        NSLocalizedDescriptionKey: "Aide JIT : script JIT illisible (\(script.name))."
                    ])
                }
                guard let pairingData = try? Data(contentsOf: configuration.pairingFileURL), !pairingData.isEmpty else {
                    throw NSError(domain: "Notes", code: -5, userInfo: [
                        NSLocalizedDescriptionKey: "Aide JIT : fichier d'appairage illisible (\(configuration.pairingFileURL.lastPathComponent))."
                    ])
                }
                // Tunnel et disque développeur déjà prêts (waitForDevice) : même
                // adresse et même résolution de port RemotePairing que StikKit.
                let deviceHost = configuration.targetIPAddress
                let port = RemotePairingPortResolver.resolve(targetIPAddress: deviceHost,
                                                             portOverride: configuration.portOverride)
                scriptPath = "aide JIT (JITHelper) + \(script.origin)"
                let launch = try SelfJITHelper.launch(pid: Int32(getpid()), script: scriptText,
                                                      pairingData: pairingData, host: deviceHost,
                                                      port: port, hostname: "StikDebug")
                if let startError = launch.waitForStart(timeout: 15.0) {
                    throw NSError(domain: "Notes", code: -6, userInfo: [
                        NSLocalizedDescriptionKey: startError
                    ])
                }
                helperLaunch = launch
                LogManager.shared.addInfoLog("Aide JIT : processus séparé démarré (pid \(launch.helperProcessID)) — attache du débogueur à Note's en cours.")
                if wantsSubstrate {
                    substrateStarted = true
                    let box = substrateBox
                    let helper = launch
                    DispatchQueue(label: "notes.selfjit.substrate", qos: .userInitiated).async {
                        // L'attente de CS_DEBUGGED ne commence qu'ici (aide déjà
                        // lancée) et s'arrête si l'aide échoue avant l'attache.
                        box.set(SelfJIT.claimSubstrate(waitingForDebugger: SelfJIT.attachConfirmationTimeout,
                                                       shouldContinue: { !helper.failedEarly }))
                    }
                } else if mode == .forceLegacy {
                    // legacy.js (diagnostic) : un brk #0x69 neutre puis D.
                    let helper = launch
                    DispatchQueue(label: "notes.selfjit.legacy", qos: .userInitiated).async {
                        _ = SelfJIT.legacyRoundtrip(waitingForDebugger: SelfJIT.attachConfirmationTimeout,
                                                    shouldContinue: { !helper.failedEarly })
                    }
                }
                callback = nil
            } else if let script, hasTXM {
                // Un script n'est utilisé que sur TXM/SPTM (iOS 26+). En mode Auto
                // (défaut), le script n'est choisi que pour les apps qui implémentent
                // brk #0xf00d (scriptData explicite ou script assigné/auto). Les
                // modes « Forcer … » envoient quand même un script sur TXM pour
                // trancher sur appareil (réglage avancé R2).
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
                                          onScriptReady: onScriptReady)
            } else {
                if let script, !hasTXM {
                    scriptPath = "attacher/détacher (script \(script.name) ignoré : TXM absent)"
                }
                callback = nil
            }
            let logger: LogFunc = { message in
                if let message { LogManager.shared.addInfoLog(message) }
            }
            if usesHelper {
                // Rien d'autre à faire : l'aide JIT agit dans son processus.
                thrown = nil
            } else if let pid {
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
        var probeResult: Bool? = nil
        var substrateOutcome: SelfJIT.SubstrateOutcome? = nil
        let isDetachFailure = (finalError as? DebugSessionFailure)?.isDetachFailure ?? false

        if substrateStarted, finalError == nil || isDetachFailure {
            // L'aide JIT attache puis sert les brk : jusqu'à 45 s d'attente de
            // CS_DEBUGGED + allocation 256 Mio (pages préparées par le débogueur).
            substrateOutcome = substrateBox.wait(timeout: helperLaunch != nil ? 75.0 : 15.0)
        }
        // Réponse finale de l'aide JIT (après le détachement D) : réponses
        // brutes vAttach / D et fin des journaux du script, pour le diagnostic.
        let helperResponse = helperLaunch?.waitForResponse(timeout: 15.0)
        let attachText = helperResponse?.attachResponse ?? trace.attach
        let detachText = helperResponse?.detachResponse ?? trace.detach
        // Mesure réelle du drapeau après la session (critère de LCBootstrap) :
        // après la réponse de l'aide JIT (attache + détachement terminés), pas
        // pendant l'attente de l'attache.
        let flagAfter: Bool? = isSelfTarget ? SelfJIT.pollDebuggedFlag(timeout: 2.0, interval: 0.2) : nil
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
                    let sizeMio = SelfJIT.substrateSize >> 20
                    if isDetachFailure {
                        finalError = nil
                        verdict = "succès avec avertissement (JIT prouvé : \(sizeMio) Mio prêts ; auto-test brk #0xf00d OK ; CS_DEBUGGED en session \(attachedText), après \(flagAfterText) ; D ≠ OK)"
                        LogManager.shared.addInfoLog("JIT : détachement non confirmé (detach=\(JITDiagnostics.responseText(detachText))) mais auto-test OK → JIT prouvé.")
                    } else if let error = finalError {
                        verdict = "échec (\(error.localizedDescription))"
                    } else if flagAfter == true {
                        verdict = "succès (JIT prouvé : \(sizeMio) Mio prêts ; auto-test brk #0xf00d OK ; CS_DEBUGGED oui ; \(sub.status))"
                    } else {
                        verdict = "succès (JIT prouvé : \(sizeMio) Mio prêts ; auto-test brk #0xf00d OK ; CS_DEBUGGED \(flagAfterText) — non requis sur TXM ; \(sub.status))"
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
                    let helperDetail: String? = helperResponse.flatMap { $0.ok ? nil : $0.message }
                        ?? helperLaunch?.errorText
                    let subStatus: String
                    if let outcomeStatus = substrateOutcome?.status,
                       !(outcomeStatus.contains("interrompue") && helperDetail != nil) {
                        subStatus = outcomeStatus
                    } else if let helperDetail {
                        subStatus = "aide JIT : \(helperDetail)"
                    } else {
                        subStatus = substrateStarted ? "non confirmé"
                            : (isSelfTarget && hasTXM ? "non lancé (aide JIT indisponible)" : "non lancé (script absent)")
                    }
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
                } else if let response = helperResponse, response.ok {
                    if response.detachResponse == "OK" {
                        verdict = "succès avec avertissement (script legacy.js, détachement confirmé : oui ; substrat JIT non testé : legacy.js ne sert pas brk #0xf00d)"
                    } else {
                        let error = NSError(domain: "Notes", code: -4, userInfo: [
                            NSLocalizedDescriptionKey: "Aide JIT : détachement non confirmé (D = \(JITDiagnostics.responseText(response.detachResponse)))."
                        ])
                        finalError = error
                        verdict = "échec (\(error.localizedDescription))"
                    }
                } else if let helperError = helperLaunch?.errorText {
                    let error = NSError(domain: "Notes", code: -4, userInfo: [
                        NSLocalizedDescriptionKey: helperError
                    ])
                    finalError = error
                    verdict = "échec (\(helperError))"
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
                return substrateOutcome?.status
                    ?? helperLaunch?.errorText.map { "aide JIT : \($0)" }
                    ?? "non confirmé"
            }
            return "non testé (legacy.js)"
        }()

        let scriptTrace: String? = isSelfTarget
            ? (helperResponse?.scriptTrace ?? scriptLogBox.summary())
            : nil
        JITDiagnostics.record(path: scriptPath, attachResponse: attachText, detachResponse: detachText,
                              flagBefore: flagBefore, flagAfter: flagAfter, probe: probeResult,
                              substrate: substrateText, scriptTrace: scriptTrace,
                              verdict: verdict, error: finalError)
        let (work, activityEnd) = keepAlive.complete(error: finalError)
        let outcome = Outcome(work: work, error: finalError, activityEnd: activityEnd,
                              scriptPath: scriptPath, attachResponse: attachText, detachResponse: detachText,
                              flagBefore: flagBefore, flagAfter: flagAfter, probeResult: probeResult,
                              substrate: substrateText, scriptTrace: scriptTrace, verdict: verdict)
        LogManager.shared.addInfoLog("JIT : \(JITDiagnostics.summary(outcome))")
        return outcome
    }

    struct TranslationPrewarmOutcome {
        let ok: Bool
        let message: String
        /// Vrai si husk_ios_jit_prewarm() a été appelé : la région ne peut être
        /// demandée qu'une seule fois par vie de processus (husk_prewarm_done
        /// reste posé même après un échec).
        let prewarmed: Bool
    }

    /// Prépare la région JIT du translation layer (256 Mio = tb-size) pendant
    /// une session de l'aide JIT : attend que l'aide réponde à la sonde
    /// brk #0x69 (CS_DEBUGGED n'est pas fiable : il reste posé après un premier
    /// attachement), installe le garde-trap de la bibliothèque, appelle
    /// husk_ios_jit_prewarm() (brk #0xf00d x16=1 servi par universal.js), puis
    /// husk_ios_jit_detach() (D). Ne réclame pas la région self-JIT de Note's
    /// (région distincte).
    static func runTranslationPrewarm(installTrapGuard: () -> Void,
                                      prewarm: (Int) -> Bool,
                                      detach: () -> Void,
                                      bytes: Int) -> TranslationPrewarmOutcome {
        do {
            let configuration = try waitForDevice()
            guard let script = ScriptStore.script(named: "universal.js") else {
                return TranslationPrewarmOutcome(ok: false, message: "script universal.js introuvable dans l'application", prewarmed: false)
            }
            guard let scriptText = String(data: script.data, encoding: .utf8), !scriptText.isEmpty else {
                return TranslationPrewarmOutcome(ok: false, message: "script universal.js illisible", prewarmed: false)
            }
            guard let pairingData = try? Data(contentsOf: configuration.pairingFileURL), !pairingData.isEmpty else {
                return TranslationPrewarmOutcome(ok: false, message: "fichier d'appairage illisible (\(configuration.pairingFileURL.lastPathComponent))", prewarmed: false)
            }
            let deviceHost = configuration.targetIPAddress
            let port = RemotePairingPortResolver.resolve(targetIPAddress: deviceHost,
                                                         portOverride: configuration.portOverride)
            let launch = try SelfJITHelper.launch(pid: Int32(getpid()), script: scriptText,
                                                  pairingData: pairingData, host: deviceHost,
                                                  port: port, hostname: "StikDebug")
            if let startError = launch.waitForStart(timeout: 15.0) {
                return TranslationPrewarmOutcome(ok: false, message: startError, prewarmed: false)
            }
            LogManager.shared.addInfoLog("Translation layer (notes.android.translation.jit) : aide JIT démarrée (pid \(launch.helperProcessID)) — attache du débogueur à Note's en cours.")
            // Attache réelle : sonde brk #0x69 servie par le script de l'aide.
            // CS_DEBUGGED reste posé pour toute la vie du processus après un
            // premier attachement (JIT des outils, lancement avec JIT, essai
            // précédent) : l'attendre renvoyait tout de suite, la région était
            // demandée avant l'attache de l'aide et husk_ios_jit_prewarm
            // échouait pour toujours dans ce processus (husk_prewarm_done).
            let attached = SelfJIT.waitForTrapService(timeout: SelfJIT.attachConfirmationTimeout,
                                                      shouldContinue: { !launch.failedEarly })
            guard attached else {
                let detail = launch.errorText ?? "sonde brk #0x69 non servie (aide JIT non attachée)"
                _ = launch.waitForResponse(timeout: 5.0)
                LogManager.shared.addErrorLog("Translation layer (notes.android.translation.jit) : sonde d'attache JIT non servie — \(detail)")
                return TranslationPrewarmOutcome(ok: false, message: "attache du débogueur impossible : \(detail)", prewarmed: false)
            }
            LogManager.shared.addInfoLog("Translation layer (notes.android.translation.jit) : sonde d'attache JIT servie (brk #0x69) — demande de la région de \(bytes >> 20) Mio.")
            installTrapGuard()
            let ok = prewarm(bytes)
            detach()
            let response = launch.waitForResponse(timeout: ok ? 180.0 : 8.0)
            let helperDetail = response?.message ?? launch.errorText ?? "pas de réponse de l'aide JIT"
            if ok {
                let message = "région JIT translation layer prête (\(bytes >> 20) Mio) — \(helperDetail)"
                LogManager.shared.addInfoLog("Translation layer (notes.android.translation.jit) : \(message)")
                return TranslationPrewarmOutcome(ok: true, message: message, prewarmed: true)
            }
            let failure = "husk_ios_jit_prewarm a échoué — \(helperDetail). Redémarre Note's puis réessaie."
            LogManager.shared.addErrorLog("Translation layer (notes.android.translation.jit) : \(failure)")
            return TranslationPrewarmOutcome(ok: false, message: failure, prewarmed: true)
        } catch {
            return TranslationPrewarmOutcome(ok: false, message: error.localizedDescription, prewarmed: false)
        }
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
