//
//  SelfJITHelper.swift
//  Note's (StikKit)
//
//  Lance l'aide JIT : extension cachée JITHelper.appex (PlugIns/JITHelper.appex)
//  qui tourne dans un processus séparé. Un processus ne peut pas s'attacher un
//  débogueur à lui-même (deadlock) : l'aide attache le débogueur à Note's, sert
//  le script JIT26 (universal.js), puis se détache.
//
//  Architecture et API privées identiques à Henge (ios/Henge/JIT/JITBuiltIn.swift,
//  GPL-2.0-or-later) et Husk (docs/06-built-in-jit.md) : NSExtension de
//  Foundation/ExtensionFoundation (les mêmes appels que LiveContainer pour
//  LiveProcess), requête JSON dans NSExtensionItem.userInfo, réponse JSON dans
//  l'item de fin de requête. L'identifiant du helper est lu dans son propre
//  Info.plist : un sideloader qui renomme le bundle (SideStore, AltStore, Plume)
//  renomme aussi le helper, donc la recherche reste valable.
//

import Darwin
import Foundation

@objc private protocol NSExtensionClassShim {
    @objc(extensionWithIdentifier:error:)
    func `extension`(withIdentifier identifier: String) throws -> AnyObject
}

@objc private protocol NSExtensionShim {
    @objc(beginExtensionRequestWithInputItems:completion:)
    func beginExtensionRequest(withInputItems items: [Any], completion: @escaping (NSUUID?) -> Void)
    @objc(pidForRequestIdentifier:)
    func pid(forRequestIdentifier identifier: NSUUID) -> Int32
    @objc(setRequestCompletionBlock:)
    func setRequestCompletionBlock(_ block: @escaping (NSUUID?, [Any]?) -> Void)
    @objc(setRequestCancellationBlock:)
    func setRequestCancellationBlock(_ block: @escaping (NSUUID?, NSError?) -> Void)
    @objc(setRequestInterruptionBlock:)
    func setRequestInterruptionBlock(_ block: @escaping (NSUUID?) -> Void)
}

enum SelfJITHelper {
    static let helperFile = "JITHelper.appex"
    static let requestKey = "notes.jit.request"
    static let responseKey = "notes.jit.response"

    struct Request: Codable {
        let pid: Int32
        let script: String
        let pairingData: Data
        let host: String
        let port: UInt16
        let hostname: String
    }

    struct Response: Codable {
        let ok: Bool
        let message: String
        let attachResponse: String?
        let detachResponse: String?
        let scriptTrace: String?
    }

    /// Identifiant du helper dans cette installation (nil si le sideloader a
    /// retiré les extensions).
    static var helperIdentifier: String? {
        guard let url = Bundle.main.builtInPlugInsURL?.appendingPathComponent(helperFile) else { return nil }
        return Bundle(url: url)?.bundleIdentifier
    }

    static func makeError(_ message: String, code: Int = -6) -> NSError {
        NSError(domain: "Notes", code: code, userInfo: [NSLocalizedDescriptionKey: message])
    }

    /// Démarre une requête vers l'aide JIT. Retourne dès que l'extension est
    /// lancée (ou lève une erreur lisible) ; `Launch.waitForStart` attend la
    /// confirmation de démarrage, `Launch.waitForResponse` la réponse finale.
    static func launch(pid: Int32, script: String, pairingData: Data,
                       host: String, port: UInt16, hostname: String = "StikDebug") throws -> Launch {
        guard let identifier = helperIdentifier else {
            throw makeError("Aide JIT : \(helperFile) absent de l'installation. Réinstalle Note's en gardant ses extensions.")
        }
        if NSClassFromString("NSExtension") == nil {
            dlopen("/System/Library/Frameworks/ExtensionFoundation.framework/ExtensionFoundation", RTLD_NOW)
        }
        guard let extensionClass = NSClassFromString("NSExtension") else {
            throw makeError("Aide JIT : l'API d'extension d'iOS est indisponible.")
        }
        let factory = unsafeBitCast(extensionClass as AnyObject, to: NSExtensionClassShim.self)
        let found: AnyObject
        do {
            found = try factory.extension(withIdentifier: identifier)
        } catch {
            throw makeError("Aide JIT : extension \(identifier) introuvable (\(error.localizedDescription)). Réinstalle Note's en gardant ses extensions.")
        }
        let request = Request(pid: pid, script: script, pairingData: pairingData,
                              host: host, port: port, hostname: hostname)
        let data: Data
        do {
            data = try JSONEncoder().encode(request)
        } catch {
            throw makeError("Aide JIT : requête non encodable (\(error.localizedDescription)).")
        }
        let launch = Launch(extensionObject: found, identifier: identifier)
        launch.begin(data: data)
        return launch
    }

    /// Une requête vers l'aide JIT, de son démarrage à sa réponse. Les blocs
    /// d'ExtensionKit peuvent arriver sur n'importe quelle file : tout est
    /// protégé par un verrou et signalé par sémaphores.
    final class Launch {
        private let extensionObject: AnyObject
        private let shim: NSExtensionShim
        private let identifier: String
        private let lock = NSLock()
        private let startSemaphore = DispatchSemaphore(value: 0)
        private let endSemaphore = DispatchSemaphore(value: 0)
        private var startSignaled = false
        private var startError: String?
        private var endError: String?
        private var completed = false
        private var responseValue: Response?
        private var helperPID: Int32 = 0

        init(extensionObject: AnyObject, identifier: String) {
            self.extensionObject = extensionObject
            self.identifier = identifier
            self.shim = unsafeBitCast(extensionObject, to: NSExtensionShim.self)
        }

        /// PID du processus de l'aide JIT (0 tant qu'il n'a pas démarré).
        var helperProcessID: Int32 {
            lock.lock()
            defer { lock.unlock() }
            return helperPID
        }

        /// Réponse finale du helper, nil tant qu'il n'a pas fini.
        var response: Response? {
            lock.lock()
            defer { lock.unlock() }
            return responseValue
        }

        /// Vrai si l'aide a échoué avant le détachement (démarrage impossible,
        /// interruption, réponse en échec) : permet d'arrêter l'attente de
        /// CS_DEBUGGED sans attendre les 45 s.
        var failedEarly: Bool {
            lock.lock()
            defer { lock.unlock() }
            if startError != nil { return true }
            if let responseValue, !responseValue.ok { return true }
            if completed, responseValue == nil { return true }
            return false
        }

        /// Message d'erreur lisible du helper : erreur de démarrage, message
        /// d'échec du script, ou fin sans réponse. Nil si le helper a réussi ou
        /// travaille encore.
        var errorText: String? {
            lock.lock()
            defer { lock.unlock() }
            if let startError { return startError }
            if let responseValue {
                return responseValue.ok ? nil : responseValue.message
            }
            return endError
        }

        func begin(data: Data) {
            shim.setRequestCompletionBlock { [weak self] _, items in
                let info = (items?.first as? NSExtensionItem)?.userInfo
                let payload = info?[SelfJITHelper.responseKey] as? Data
                self?.finish(payload: payload)
            }
            shim.setRequestCancellationBlock { [weak self] _, error in
                let detail = error?.localizedDescription ?? "inconnue"
                self?.abort("Aide JIT : requête annulée (\(detail)).")
            }
            shim.setRequestInterruptionBlock { [weak self] _ in
                self?.abort("Aide JIT : le processus d'aide s'est arrêté de façon inattendue.")
            }
            let item = NSExtensionItem()
            item.userInfo = [SelfJITHelper.requestKey: data]
            shim.beginExtensionRequest(withInputItems: [item]) { [weak self] uuid in
                guard let self else { return }
                var error: String?
                if let uuid {
                    let pid = self.shim.pid(forRequestIdentifier: uuid)
                    self.lock.lock()
                    self.helperPID = pid
                    self.lock.unlock()
                    NSLog("[Notes] Aide JIT démarrée : %@ (pid %d)", self.identifier, pid)
                } else {
                    error = "Aide JIT : l'extension n'a pas démarré. Réinstalle Note's en gardant ses extensions."
                }
                self.signalStart(error: error)
            }
        }

        /// Attend la confirmation de démarrage. Retourne nil si l'extension
        /// tourne, sinon le message d'erreur.
        func waitForStart(timeout: TimeInterval) -> String? {
            if startSemaphore.wait(timeout: .now() + timeout) == .timedOut {
                return "Aide JIT : l'extension n'a pas démarré après \(Int(timeout)) s."
            }
            lock.lock()
            defer { lock.unlock() }
            return startError
        }

        /// Attend la réponse finale du helper (après le détachement).
        func waitForResponse(timeout: TimeInterval) -> Response? {
            _ = endSemaphore.wait(timeout: .now() + timeout)
            lock.lock()
            defer { lock.unlock() }
            return responseValue
        }

        // MARK: - Callbacks

        private func signalStart(error: String?) {
            lock.lock()
            if let error, startError == nil { startError = error }
            let shouldSignal = !startSignaled
            startSignaled = true
            lock.unlock()
            if shouldSignal { startSemaphore.signal() }
        }

        private func finish(payload: Data?) {
            lock.lock()
            let alreadyCompleted = completed
            lock.unlock()
            if alreadyCompleted { return }
            guard let payload, let response = try? JSONDecoder().decode(Response.self, from: payload) else {
                abort("Aide JIT : réponse illisible du processus d'aide.")
                return
            }
            lock.lock()
            responseValue = response
            completed = true
            lock.unlock()
            signalStart(error: nil)
            endSemaphore.signal()
        }

        private func abort(_ message: String) {
            lock.lock()
            if completed {
                lock.unlock()
                return
            }
            completed = true
            endError = message
            lock.unlock()
            signalStart(error: message)
            endSemaphore.signal()
        }
    }
}
