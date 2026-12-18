import Foundation

enum JITExecution {
    struct Outcome {
        let work: KeepAliveLiveActivity.Work
        let error: Error?
        let activityEnd: Task<Void, Never>?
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
        do {
            let configuration = try waitForDevice()
            let script: (data: Data, name: String)? = {
                if let scriptData {
                    return (data: scriptData, name: scriptName ?? bundleID ?? "Script")
                }
                if let preferred = bundleID.flatMap({ ScriptStore.preferredScript(for: $0) }) {
                    return (data: preferred.data, name: preferred.name)
                }
                return Self.defaultBundledScript()
            }()
            // Le script JS fait partie du protocole : c'est lui qui arme les points
            // d'arrêt JIT26 et CONFIRME le détachement du débogueur. Sans script,
            // le « D » renvoie autre chose que OK → « could not confirm detach ».
            let callback: DebugAppCallback? = if let script {
                scriptCallback(data: script.data, name: script.name, resumeBundleID: pid == nil ? nil : bundleID,
                               keepAlive: keepAlive, onScriptReady: onScriptReady)
            } else {
                nil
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
        let (work, activityEnd) = keepAlive.complete(error: failure)
        return Outcome(work: work, error: failure, activityEnd: activityEnd)
    }

    /// Script JIT par défaut embarqué : universal.js (TXM / protocole JIT26)
    /// ou legacy.js selon le matériel — les deux vivent dans Resources/.
    private static func defaultBundledScript() -> (data: Data, name: String)? {
        let fileName = ProcessInfo.processInfo.hasTXM ? "universal" : "legacy"
        // ScriptStore est un enum : son bundle est celui du framework, déjà couvert
        // par JITEnableContext. Bundle(for:) exige une classe.
        let bundles: [Bundle] = [Bundle.main, Bundle(for: JITEnableContext.self)]
        for bundle in bundles {
            if let url = bundle.url(forResource: fileName, withExtension: "js"),
               let data = try? Data(contentsOf: url) {
                return (data: data, name: "\(fileName).js")
            }
        }
        LogManager.shared.addErrorLog("Script JIT \(fileName).js introuvable dans le bundle.")
        return nil
    }

    private static func scriptCallback(data: Data, name: String, resumeBundleID: String?,
                                       keepAlive: DebugKeepAliveLease,
                                       onScriptReady: @escaping (RunJSViewModel) -> Void) -> DebugAppCallback {
        { pid, debugProxy, remoteServer, semaphore in
            let model = RunJSViewModel(pid: Int(pid), debugProxy: debugProxy, remoteServer: remoteServer,
                                       semaphore: semaphore, resumeBundleID: resumeBundleID)
            var succeeded = false
            keepAlive.scriptDidStart(model, name: name)
            defer {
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
            return model.didConfirmDetach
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
