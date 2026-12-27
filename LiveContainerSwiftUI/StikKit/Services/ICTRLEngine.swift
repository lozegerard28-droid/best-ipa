//
//  ICTRLEngine.swift
//  Note's (StikKit)
//
//  Client du moteur iCTRL (3.1.0) — parle au runner XCUITest « iCTRL »
//  (OpenMinis/iCTRL, Apache-2.0 : iCTRLKit + iCTRLUITests) installé à côté de
//  Note's sur le même iPhone. C'est le runner qui exécute les touchers HID
//  (XCPointerEventPath), l'arbre d'accessibilité (XCUIApplication) et la
//  saisie : iOS ne donne ces droits qu'à une app de test lancée par
//  testmanagerd (avec la DDI montée), jamais au processus d'une app normale
//  comme Note's. Note's ne réimplémente donc pas les gestes : il pilote le
//  runner par son protocole JSON-RPC v1 « enveloppe scellée » (HMAC-SHA256),
//  exactement comme le client de référence `Scripts/ictrl_rpc.py` :
//    POST /pair  {"client_name":"Note's","plain":true}  → {token} (après
//                « Autoriser » sur l'iPhone ; plain accepté depuis 127.0.0.1)
//    POST /rpc   {"v":1,"tok","ts","nonce","ct","tag"}   → {"ct","tag"}
//      k_enc = HMAC(key, "ictrl-v1|enc-req"  || nonce)
//      k_mac = HMAC(key, "ictrl-v1|mac"      || nonce)
//      ct    = JSON XOR flux(k_enc, nonce)   (flux_i = HMAC(k_enc, nonce||be32(i)))
//      tag   = HMAC(k_mac, "v1" || tok4 || ts_be64 || nonce || ct)
//      réponse : tag = HMAC(k_mac, "resp" || nonce || ct), chiffrée avec
//                k_enc_resp = HMAC(key, "ictrl-v1|enc-resp" || nonce)
//
//  Le runner écoute sur 127.0.0.1:8200 par défaut (port mémorisé côté runner).
//  Note's cherche le moteur sur 127.0.0.1 (GET /whoami, sans jeton) et ne
//  touche jamais à une autre adresse. La clé d'association est gardée dans
//  UserDefaults (notes.ictrl.key), liée à l'identifiant stable du runner.
//
//  3.2.0 : le runner est EMBARQUÉ dans Note's (Resources/iCTRLUITests-Runner.ipa,
//  v1.98.16, Apache-2.0, copié à la racine du bundle). Note's sert l'IPA sur
//  son serveur local (GET http://127.0.0.1:<port>/ictrl/runner.ipa) et ouvre
//  SideStore par le schéma sidestore://install?url=… : la dernière version de
//  SideStore signe le .xctest imbriqué et installe le runner. Une app normale
//  ne peut pas signer pour installd ni créer de profil de provisionnement
//  (iCTRL a retiré son signateur et son installateur intégrés pour ces
//  raisons — voir son NOTICE.md : anisette impossible sur iOS, .xctest au même
//  bundle id que le runner). Note's monte aussi la DDI (tunnel StikKit +
//  MountingProgress) avant de démarrer le runner : tout se fait depuis Note's.
//  3.4.0 : ICTRLAutoSetup enchaîne tout seul SideStore (1er lancement), la DDI,
//  le démarrage et l'association ; setInstallMessage() publie ses messages.
//

import Combine
import CryptoKit
import Foundation
import Security
import UIKit

struct ICTRLRunnerInfo: Equatable {
    let port: UInt16
    let deviceID: String
    let protocolVersion: Int
    let serverVersion: String
}

enum ICTRLError: LocalizedError {
    case runnerNotFound
    case notPaired
    case http(Int, String)
    case protocolError(String)
    case rpc(String)

    var errorDescription: String? {
        switch self {
        case .runnerNotFound:
            return "Moteur iCTRL introuvable sur 127.0.0.1 — installe-le avec « Installer le moteur iCTRL » puis démarre-le."
        case .notPaired:
            return "Note's n'est pas associé au moteur iCTRL — appuie sur « Associer » (puis Autoriser sur l'iPhone)."
        case .http(let status, let message):
            return "Le moteur iCTRL répond \(status)\(message.isEmpty ? "" : " : \(message)")"
        case .protocolError(let message):
            return "Réponse du moteur iCTRL invalide : \(message)"
        case .rpc(let message):
            return "iCTRL : \(message)"
        }
    }
}

final class ICTRLEngine: ObservableObject {
    static let shared = ICTRLEngine()

    /// Ports interrogés sur 127.0.0.1, dans l'ordre (le runner iCTRL écoute 8200 par défaut).
    static let probePorts: [UInt16] = [8200, 8201, 8202, 8203, 8204, 8205]

    private static let keyDefaultsKey = "notes.ictrl.key"
    private static let deviceDefaultsKey = "notes.ictrl.device"
    private static let labelMac = "ictrl-v1|mac"
    private static let labelEncReq = "ictrl-v1|enc-req"
    private static let labelEncResp = "ictrl-v1|enc-resp"

    @Published private(set) var runner: ICTRLRunnerInfo?
    @Published private(set) var isPaired = false
    @Published private(set) var isPairing = false
    @Published private(set) var lastError: String?
    @Published private(set) var pairMessage: String = ""
    @Published private(set) var installMessage: String = ""

    private let session: URLSession
    private let pairingQueue = DispatchQueue(label: "com.notes.ictrl.pairing", qos: .userInitiated)
    private let stateLock = NSLock()
    private var rpcCounter = 0

    private init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 150
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: configuration)
    }

    // MARK: - Aide (thread principal)

    private func publish(_ block: @escaping () -> Void) {
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.async(execute: block)
        }
    }

    private func onMain<T>(_ work: () -> T) -> T {
        if Thread.isMainThread { return work() }
        return DispatchQueue.main.sync(execute: work)
    }

    /// Message d'installation / de statut affiché dans l'écran « Contrôle à
    /// distance » et dans /remote (utilisé aussi par ICTRLAutoSetup, 3.4.0).
    func setInstallMessage(_ message: String) {
        publish { self.installMessage = message }
    }

    // MARK: - Clé d'association

    private func loadKey() -> Data? {
        guard let hex = UserDefaults.standard.string(forKey: Self.keyDefaultsKey),
              let data = Self.data(fromHex: hex), data.count == 32 else { return nil }
        return data
    }

    private func storedDeviceID() -> String? {
        UserDefaults.standard.string(forKey: Self.deviceDefaultsKey)
    }

    private func storeKey(_ key: Data, deviceID: String) {
        UserDefaults.standard.set(Self.hex(key), forKey: Self.keyDefaultsKey)
        UserDefaults.standard.set(deviceID, forKey: Self.deviceDefaultsKey)
    }

    private func clearKey() {
        UserDefaults.standard.removeObject(forKey: Self.keyDefaultsKey)
        UserDefaults.standard.removeObject(forKey: Self.deviceDefaultsKey)
    }

    private func keyMatches(_ info: ICTRLRunnerInfo) -> Bool {
        guard loadKey() != nil else { return false }
        if let stored = storedDeviceID(), stored != info.deviceID { return false }
        return true
    }

    // MARK: - Découverte du runner (GET /whoami)

    /// `GET /whoami` sur 127.0.0.1:<port> (sans jeton) : identifie le runner iCTRL.
    /// Renvoie nil si rien n'écoute, si la réponse n'est pas celle d'iCTRL, ou
    /// si c'est le serveur de Note's lui-même (`/health` a « ok »).
    private func whoami(port: UInt16) -> (deviceID: String, protocolVersion: Int, serverVersion: String)? {
        guard let url = URL(string: "http://127.0.0.1:\(port)/whoami") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 0.7
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let semaphore = DispatchSemaphore(value: 0)
        let box = NSMutableArray()
        let task = session.dataTask(with: request) { data, response, _ in
            defer { semaphore.signal() }
            guard let http = response as? HTTPURLResponse, http.statusCode == 200, let data,
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  object["ok"] == nil,
                  let deviceID = object["device_id"] as? String, !deviceID.isEmpty else { return }
            let proto = (object["protocol_version"] as? NSNumber)?.intValue ?? 0
            let version = object["server_version"] as? String ?? ""
            box.add([deviceID, String(proto), version])
        }
        task.resume()
        if semaphore.wait(timeout: .now() + 1.0) == .timedOut {
            task.cancel()
            return nil
        }
        guard let entry = box.firstObject as? [String], entry.count == 3 else { return nil }
        return (entry[0], Int(entry[1]) ?? 0, entry[2])
    }

    /// Cherche le runner iCTRL sur 127.0.0.1 (thread appelant bloqué ≤ ~1 s par port muet).
    @discardableResult
    func probe() -> ICTRLRunnerInfo? {
        var found: ICTRLRunnerInfo?
        for port in Self.probePorts {
            if let info = whoami(port: port) {
                found = ICTRLRunnerInfo(port: port, deviceID: info.deviceID,
                                        protocolVersion: info.protocolVersion,
                                        serverVersion: info.serverVersion)
                break
            }
        }
        let paired = found.map { keyMatches($0) } ?? false
        publish {
            self.runner = found
            self.isPaired = paired
        }
        return found
    }

    /// Le runner iCTRL (schéma `ictrl://`) est-il installé sur l'iPhone ?
    func runnerAppInstalled() -> Bool {
        onMain {
            guard let url = URL(string: "ictrl://") else { return false }
            return UIApplication.shared.canOpenURL(url)
        }
    }

    /// Demande au runner installé de démarrer son serveur (`ictrl://start`) puis
    /// revient dans Note's par le schéma de cette variante (`notes://ictrl`).
    @discardableResult
    func openRunner() -> Bool {
        guard runnerAppInstalled() else { return false }
        let scheme = PairingFileStore.callbackScheme
        let target = URL(string: "ictrl://start?callback=\(scheme)://ictrl") ?? URL(string: "ictrl://start")
        guard let target else { return false }
        onMain {
            UIApplication.shared.open(target, options: [:], completionHandler: nil)
        }
        return true
    }

    // MARK: - Runner embarqué (3.2.0) : IPA incluse, servie en local, installée via SideStore

    /// IPA du runner iCTRL embarquée dans Note's : copiée à la racine du bundle
    /// par la phase « Run Script » du projet (Resources/iCTRLUITests-Runner.ipa).
    func runnerIPAURL() -> URL? {
        var candidates: [URL?] = [
            Bundle.main.url(forResource: "iCTRLUITests-Runner", withExtension: "ipa"),
            Bundle.main.bundleURL.appendingPathComponent("iCTRLUITests-Runner.ipa"),
            Bundle(for: ICTRLEngine.self).url(forResource: "iCTRLUITests-Runner", withExtension: "ipa"),
        ]
        if let resource = Bundle.main.resourceURL {
            candidates.append(resource.appendingPathComponent("iCTRLUITests-Runner.ipa"))
        }
        for case let url? in candidates {
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return nil
    }

    /// Le runner iCTRL est-il installé sur l'iPhone (schéma ictrl:// répondant) ?
    func runnerInstalled() -> Bool {
        runnerAppInstalled()
    }

    /// Gestionnaire d'installation présent : « sidestore » (ou « altstore »), sinon nil.
    func installerScheme() -> String? {
        onMain {
            for scheme in ["sidestore", "altstore"] {
                if let url = URL(string: "\(scheme)://"), UIApplication.shared.canOpenURL(url) { return scheme }
            }
            return nil
        }
    }

    /// URL d'installation du runner via SideStore/AltStore : le gestionnaire
    /// télécharge l'IPA embarquée depuis le serveur local de Note's (127.0.0.1),
    /// la signe avec le certificat Apple de l'utilisateur (y compris le .xctest
    /// imbriqué) puis l'installe.
    func installerURL(serverPort: UInt16, scheme: String? = nil) -> URL? {
        guard let handler = scheme ?? installerScheme() else { return nil }
        var components = URLComponents()
        components.scheme = handler
        components.host = "install"
        components.queryItems = [URLQueryItem(name: "url", value: "http://127.0.0.1:\(serverPort)/ictrl/runner.ipa")]
        return components.url
    }

    /// Ouvre SideStore sur l'installation du runner embarqué (une confirmation
    /// « Install » est demandée dans SideStore).
    @discardableResult
    func beginInstall(serverPort: UInt16) -> Bool {
        guard runnerIPAURL() != nil else {
            publish { self.installMessage = "IPA du moteur iCTRL absente de cette version de Note's." }
            return false
        }
        guard let url = installerURL(serverPort: serverPort) else {
            publish { self.installMessage = "SideStore (ou AltStore) introuvable sur cet iPhone : l'installation du moteur passe par SideStore (bouton « Partager l'IPA du moteur » pour l'envoyer à un autre gestionnaire)." }
            return false
        }
        let message = "Ouverture de SideStore : appuie sur « Install » pour signer et installer le moteur iCTRL (inclus dans Note's, servi sur 127.0.0.1:\(serverPort)). Reviens dans Note's après l'installation."
        publish { self.installMessage = message }
        onMain {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
        }
        return true
    }

    // MARK: - DDI (Developer Disk Image) : requise par testmanagerd donc par le runner

    /// Prépare la DDI : ouvre le tunnel de Note's (StikKit) si besoin — le
    /// montage de la DDI démarre tout seul dès que le tunnel est connecté
    /// (TunnelManager appelle MountingProgress.pubMount) — sinon relance le
    /// montage. Renvoie true si la DDI est déjà montée.
    @discardableResult
    func prepareDDI() -> Bool {
        onMain {
            let tunnel = TunnelManager.shared
            if tunnel.isConnected {
                if MountingProgress.shared.coolisMounted { return true }
                MountingProgress.shared.pubMount()
                return false
            }
            tunnel.start()
            return false
        }
    }

    // MARK: - État (pour le serveur local et l'interface)

    func status(probe: Bool = true) -> [String: Any] {
        // 3.9.1 : le moteur intégré (tout dans Note's) est le chemin normal.
        let automation = NotesUIAutomation.shared
        let integratedReady = automation.isReady
        let integratedPhase = automation.statusPhase
        let integratedTitle = automation.statusPhaseTitle
        let integratedError = automation.statusError
        let info = (probe && !integratedReady && loadKey() != nil) ? self.probe() : runner
        let paired = integratedReady || (info.map { keyMatches($0) } ?? (loadKey() != nil))
        let pairing = onMain { isPairing }
        let message = onMain { pairMessage }
        let error = onMain { lastError ?? "" }
        let installed = integratedReady || runnerAppInstalled()
        let bundled = runnerIPAURL() != nil
        let installer = installerScheme() ?? ""
        let installNote = onMain { installMessage }
        let tunnelConnected = onMain { TunnelManager.shared.isConnected }
        let tunnelStarting = onMain { TunnelManager.shared.isStarting }
        let tunnelError = onMain { TunnelManager.shared.lastError?.localizedDescription ?? "" }
        let ddiMounted = onMain { MountingProgress.shared.coolisMounted }
        let ddiMounting = onMain { MountingProgress.shared.isMounting }
        return [
            "integrated": true,
            "integrated_phase": integratedPhase,
            "integrated_phase_title": integratedTitle,
            "integrated_ready": integratedReady,
            "integrated_error": integratedError,
            "runner_app_installed": installed,
            "runner_found": integratedReady || info != nil,
            "port": info.map { Int($0.port) } ?? 0,
            "address": info.map { "127.0.0.1:\($0.port)" } ?? (integratedReady ? "moteur intégré Note's" : ""),
            "device_id": info?.deviceID ?? (integratedReady ? "notes-integrated" : ""),
            "server_version": info?.serverVersion ?? (integratedReady ? "Note's (intégré)" : ""),
            "protocol_version": info?.protocolVersion ?? (integratedReady ? 1 : 0),
            "paired": paired,
            "pairing": pairing,
            "message": message,
            "last_error": error,
            "bundled_runner": bundled,
            "installer": installer,
            "install_message": installNote,
            "tunnel_connected": tunnelConnected,
            "tunnel_starting": tunnelStarting,
            "tunnel_error": tunnelError,
            "ddi_mounted": ddiMounted,
            "ddi_mounting": ddiMounting,
        ]
    }

    // MARK: - Association (POST /pair, mode plain réservé à 127.0.0.1)

    /// Lance l'association en arrière-plan ; le résultat arrive dans `isPaired` /
    /// `pairMessage` (et `ictrl.status`). Bloque jusqu'à « Autoriser » sur l'iPhone.
    func beginPairing(clientName: String = "Note's") {
        let already = onMain { isPairing }
        guard !already else { return }
        publish {
            self.isPairing = true
            self.lastError = nil
            self.pairMessage = "Demande envoyée au moteur iCTRL — sur l'iPhone, tire la notification et appuie sur « Autoriser »."
        }
        pairingQueue.async { [weak self] in
            guard let self else { return }
            let result = self.performPairing(clientName: clientName)
            self.publish {
                self.isPairing = false
                switch result {
                case .success(let info):
                    self.runner = info
                    self.isPaired = true
                    self.lastError = nil
                    self.pairMessage = "Associé au moteur iCTRL (serveur \(info.serverVersion), 127.0.0.1:\(info.port))."
                case .failure(let error):
                    self.isPaired = false
                    self.lastError = error.localizedDescription
                    self.pairMessage = "Association impossible : \(error.localizedDescription)"
                }
            }
        }
    }

    private func performPairing(clientName: String) -> Result<ICTRLRunnerInfo, Error> {
        guard let info = probe() else { return .failure(ICTRLError.runnerNotFound) }
        let body: [String: Any] = ["client_name": clientName, "plain": true]
        let outcome: (Int, Data, [String: String])
        do {
            outcome = try post(port: info.port, path: "/pair", object: body, timeout: 100)
        } catch {
            if (error as? URLError)?.code == .timedOut {
                return .failure(ICTRLError.http(408, "délai dépassé — aucune autorisation reçue sur l'iPhone"))
            }
            if let ictrlError = error as? ICTRLError { return .failure(ictrlError) }
            return .failure(error)
        }
        let (status, data, _) = outcome
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if status == 200, let hex = object?["token"] as? String, let key = Self.data(fromHex: hex), key.count == 32 {
            storeKey(key, deviceID: info.deviceID)
            return .success(info)
        }
        let detail = ((object?["error"] as? [String: Any])?["message"] as? String) ?? ""
        if status == 403 {
            return .failure(ICTRLError.http(status, "association refusée ou délai dépassé sur l'iPhone"))
        }
        return .failure(ICTRLError.http(status, detail))
    }

    // MARK: - Appels JSON-RPC sous enveloppe scellée (POST /rpc)

    /// Appel synchrone (ne jamais appeler depuis le thread principal).
    /// 3.9.1 : le moteur intégré (tout dans Note's, aucune app séparée) exécute
    /// les gestes, la saisie et l'arbre directement dans le processus de Note's.
    /// L'ancien relais HTTP vers un runner séparé ne sert plus que de secours.
    func call(method: String, params: [String: Any] = [:], timeout: TimeInterval = 45) throws -> Any {
        let automation = NotesUIAutomation.shared
        if automation.handles(method) {
            do {
                return try automation.call(method: method, params: params, timeout: timeout)
            } catch let error as NotesUIAutomationError where error.kind == .unavailable {
                // Secours : ancien moteur séparé associé (s'il tourne encore).
                if let info = runner ?? probe(), loadKey() != nil, keyMatches(info) {
                    // continue vers le relais HTTP ci-dessous
                } else {
                    throw error
                }
            }
        }
        guard let info = runner ?? probe() else { throw ICTRLError.runnerNotFound }
        guard let key = loadKey() else { throw ICTRLError.notPaired }
        if let stored = storedDeviceID(), stored != info.deviceID {
            clearKey()
            publish { self.isPaired = false }
            throw ICTRLError.notPaired
        }
        let tok = Self.tokenID(for: key)
        guard let tokBytes = Self.data(fromHex: tok) else { throw ICTRLError.notPaired }
        stateLock.lock()
        rpcCounter += 1
        let rpcID = rpcCounter
        stateLock.unlock()
        let requestObject: [String: Any] = ["jsonrpc": "2.0", "method": method, "params": params, "id": rpcID]
        guard JSONSerialization.isValidJSONObject(requestObject),
              let plainBody = try? JSONSerialization.data(withJSONObject: requestObject, options: []) else {
            throw ICTRLError.protocolError("paramètres non JSON")
        }
        var nonce = Data(count: 16)
        let randomOK = nonce.withUnsafeMutableBytes { buffer -> Bool in
            guard let base = buffer.baseAddress else { return false }
            return SecRandomCopyBytes(kSecRandomDefault, 16, base) == errSecSuccess
        }
        guard randomOK else { throw ICTRLError.protocolError("aléa indisponible") }
        let now = Int(Date().timeIntervalSince1970)
        let kEnc = Self.hmac(key, Data(Self.labelEncReq.utf8) + nonce)
        let kMac = Self.hmac(key, Data(Self.labelMac.utf8) + nonce)
        let ciphertext = Self.xorKeystream(key: kEnc, nonce: nonce, data: plainBody)
        var signed = Data("v1".utf8)
        signed.append(tokBytes)
        signed.append(Self.bigEndian(now))
        signed.append(nonce)
        signed.append(ciphertext)
        let tag = Self.hmac(kMac, signed)
        let envelope: [String: Any] = [
            "v": 1,
            "tok": tok,
            "ts": now,
            "nonce": Self.hex(nonce),
            "ct": ciphertext.base64EncodedString(),
            "tag": Self.hex(tag),
        ]
        let (status, data, _) = try post(port: info.port, path: "/rpc", object: envelope, timeout: timeout)
        guard status == 200 else {
            if status == 401 {
                clearKey()
                publish { self.isPaired = false }
                throw ICTRLError.notPaired
            }
            let message = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])
                .flatMap { ($0["error"] as? [String: Any])?["message"] as? String } ?? ""
            throw ICTRLError.http(status, message)
        }
        guard let response = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let responseCTBase64 = response["ct"] as? String,
              let responseTagHex = response["tag"] as? String,
              let responseCT = Data(base64Encoded: responseCTBase64),
              let responseTag = Self.data(fromHex: responseTagHex) else {
            throw ICTRLError.protocolError("enveloppe de réponse illisible")
        }
        let expectedTag = Self.hmac(kMac, Data("resp".utf8) + nonce + responseCT)
        guard Self.constantTimeEqual(expectedTag, responseTag) else {
            throw ICTRLError.protocolError("signature de la réponse non vérifiée")
        }
        let kEncResp = Self.hmac(key, Data(Self.labelEncResp.utf8) + nonce)
        let plainResponse = Self.xorKeystream(key: kEncResp, nonce: nonce, data: responseCT)
        guard let object = (try? JSONSerialization.jsonObject(with: plainResponse)) as? [String: Any] else {
            throw ICTRLError.protocolError("réponse JSON illisible")
        }
        if let error = object["error"] as? [String: Any] {
            throw ICTRLError.rpc(error["message"] as? String ?? "erreur inconnue")
        }
        return object["result"] ?? NSNull()
    }

    // MARK: - HTTP local

    private func post(port: UInt16, path: String, object: [String: Any], timeout: TimeInterval) throws -> (Int, Data, [String: String]) {
        guard let url = URL(string: "http://127.0.0.1:\(port)\(path)"),
              let body = try? JSONSerialization.data(withJSONObject: object, options: []) else {
            throw ICTRLError.protocolError("requête invalide")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let semaphore = DispatchSemaphore(value: 0)
        var outcome: Result<(Int, Data, [String: String]), Error> = .failure(ICTRLError.protocolError("pas de réponse"))
        let task = session.dataTask(with: request) { data, response, error in
            defer { semaphore.signal() }
            if let error {
                outcome = .failure(error)
                return
            }
            let http = response as? HTTPURLResponse
            var headers: [String: String] = [:]
            if let raw = http?.allHeaderFields {
                for (name, value) in raw {
                    headers[String(describing: name).lowercased()] = String(describing: value)
                }
            }
            outcome = .success((http?.statusCode ?? 0, data ?? Data(), headers))
        }
        task.resume()
        if semaphore.wait(timeout: .now() + timeout + 5) == .timedOut {
            task.cancel()
            throw ICTRLError.protocolError("délai dépassé")
        }
        return try outcome.get()
    }

    // MARK: - Cryptographie (HMAC-SHA256, identique à iCTRLKit/SecureEnvelope.swift)

    static func hmac(_ key: Data, _ data: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: data, using: SymmetricKey(data: key)))
    }

    /// PRF-CTR : flux_i = HMAC(key, nonce || be32(i)), XOR avec les données.
    static func xorKeystream(key: Data, nonce: Data, data: Data) -> Data {
        guard !data.isEmpty else { return Data() }
        var output = Data()
        output.reserveCapacity(data.count)
        let bytes = [UInt8](data)
        var counter: UInt32 = 0
        var offset = 0
        while offset < bytes.count {
            var block = nonce
            block.append(contentsOf: [UInt8((counter >> 24) & 0xff), UInt8((counter >> 16) & 0xff),
                                      UInt8((counter >> 8) & 0xff), UInt8(counter & 0xff)])
            let stream = [UInt8](hmac(key, block))
            let chunk = min(stream.count, bytes.count - offset)
            for index in 0..<chunk {
                output.append(bytes[offset + index] ^ stream[index])
            }
            offset += chunk
            counter &+= 1
        }
        return output
    }

    /// Identifiant de jeton : 4 premiers octets de SHA-256(clé) en hexadécimal (8 caractères).
    static func tokenID(for key: Data) -> String {
        let digest = SHA256.hash(data: key)
        return hex(Data(digest.prefix(4)))
    }

    static func hex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    static func data(fromHex hex: String) -> Data? {
        let characters = Array(hex)
        guard characters.count % 2 == 0 else { return nil }
        var data = Data(capacity: characters.count / 2)
        var index = 0
        while index < characters.count {
            let pair = String(characters[index...index + 1])
            guard let byte = UInt8(pair, radix: 16) else { return nil }
            data.append(byte)
            index += 2
        }
        return data
    }

    static func bigEndian(_ value: Int) -> Data {
        let number = UInt64(max(0, value))
        var data = Data(count: 8)
        for index in 0..<8 {
            data[index] = UInt8((number >> UInt64(56 - 8 * index)) & 0xff)
        }
        return data
    }

    static func constantTimeEqual(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count else { return false }
        var difference: UInt8 = 0
        for index in 0..<lhs.count {
            difference |= lhs[index] ^ rhs[index]
        }
        return difference == 0
    }
}

