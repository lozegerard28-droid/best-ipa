//
//  AutomationServer.swift
//  Note's (StikKit)
//
//  Serveur JSON-RPC local du moteur iCTRL — écoute sur 127.0.0.1 (cet iPhone)
//  et, avec « Accès depuis le réseau local (Wi-Fi) » (3.5.3, activé par
//  défaut), sur le Wi-Fi pour un ordinateur du même réseau. Un jeton aléatoire
//  est exigé sur toutes les routes sauf /, /remote, /favicon.ico et /health
//  (en-tête X-Notes-Token ou ?token=…).
//
//  Port : 8201 par défaut (Note's), 8211 (Note's 2), 8221 (Note's 3), 8231
//  (Note's bundle LiveContainer), +1…+7 si le port est déjà pris — 8200 reste
//  libre pour le runner iCTRL, et chaque variante a son propre port pour que
//  deux Note's lancés en même temps restent joignables.
//
//  Routes :
//  - GET  /              → redirection vers /remote
//  - GET  /remote        → interface web (HTML autonome, RemoteWebUI)
//  - GET  /health        → état du serveur (sans jeton)
//  - GET  /schema        → liste des méthodes
//  - GET  /screenshot.png → capture d'écran PNG
//  - GET  /ictrl/runner.ipa → IPA du runner iCTRL embarquée (3.2.0), sans jeton
//                        (127.0.0.1 seulement) : c'est SideStore qui la télécharge
//                        pour signer et installer le moteur (ictrl.install)
//  - POST /rpc           → { "id": …, "method": "…", "params": { … } }
//
//  2.11.0 : démarre tout seul au lancement de Note's (AppDelegate) et garde
//  Note's éveillé (audio silencieux) tant qu'il écoute, pour rester joignable
//  quand tu passes dans Safari (/remote).
//  3.1.0 : relais vers le moteur iCTRL (runner XCUITest installé à côté) :
//  ictrl.status / ictrl.pair / ictrl.start / ictrl.call (touchers, glissements,
//  saisie, arbre d'accessibilité, apps…).
//  3.2.0 : runner embarqué — GET /ictrl/runner.ipa sert l'IPA incluse dans
//  Note's ; ictrl.install ouvre SideStore (sidestore://install?url=…) qui la
//  signe et l'installe ; ictrl.mount monte la DDI (tunnel StikKit).
//  3.3.0 : démarrage et arrêt fiables — un seul écouteur à la fois (essai en
//  cours `pending` + écouteur actif `listener`) : fini le doublon créé par
//  AppDelegate + l'écran Outils qui laissait le serveur répondre après
//  « Arrêter le serveur local ». stop() annule l'essai en cours et les
//  connexions ouvertes ; start(completion:) prévient quand le port écoute.
//  3.5.3 : accès depuis le réseau local (Wi-Fi) — /remote joignable depuis un
//  ordinateur du même réseau (http://<ip de l'iPhone>:<port>/remote) ; écouteur
//  recréé au changement du réglage ; jeton toujours exigé pour les actions.
//

import Combine
import Darwin
import Foundation
import Network
import Security
import UIKit

struct AutomationHTTPRequest {
    let method: String
    let path: String
    let query: [String: String]
    let headers: [String: String]
    let body: Data
}

struct AutomationHTTPResponse {
    var status: Int = 200
    var reason: String = "OK"
    var contentType: String = "application/json; charset=utf-8"
    var body: Data = Data()
    var extraHeaders: [String: String] = [:]

    func serialized() -> Data {
        var head = "HTTP/1.1 \(status) \(reason)\r\n"
        head += "Content-Type: \(contentType)\r\n"
        head += "Content-Length: \(body.count)\r\n"
        head += "Connection: close\r\n"
        head += "Access-Control-Allow-Origin: *\r\n"
        head += "Access-Control-Allow-Headers: X-Notes-Token, Content-Type\r\n"
        head += "Access-Control-Allow-Methods: GET, POST, OPTIONS\r\n"
        for (name, value) in extraHeaders {
            head += "\(name): \(value)\r\n"
        }
        head += "\r\n"
        var data = Data(head.utf8)
        data.append(body)
        return data
    }
}

final class AutomationServer: ObservableObject {
    static let shared = AutomationServer()
    private static let tokenKey = "notes.automation.serverToken"
    private static let lanDefaultsKey = "notes.automation.allowLAN"
    private static let portAttempts = 8

    /// Version courte de l'app (Info.plist), lue sans dépendre du module principal.
    static var appVersionShort: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? ""
    }

    /// Fournisseur du transfert direct entre instances (jeton partagé + racines
    /// de données), injecté par le module principal au lancement (AppDelegate).
    static var transferSourceProvider: (() -> AutomationTransferSource)?

    /// Identifiant de la variante courante (dérivé du bundle id). Tolère un
    /// bundle id re-signé (suffixe/préfixe ajouté par un autre outil de signature).
    static var variantID: String {
        let bundleID = Bundle.main.bundleIdentifier ?? ""
        if bundleID.contains(".note-s2") { return "notes2" }
        if bundleID.contains(".note-s3") { return "notes3" }
        if bundleID == "com.kdt.livecontainer" || bundleID.hasPrefix("com.kdt.livecontainer.") { return "livecontainer" }
        return "notes"
    }

    /// Nom lisible de la variante courante.
    static var variantLabel: String {
        switch variantID {
        case "notes2": return "Note's 2"
        case "notes3": return "Note's 3"
        case "livecontainer": return "Note's (LiveContainer)"
        default: return "Note's"
        }
    }

    /// Port préféré de cette variante (8200 est laissé au runner iCTRL).
    static var preferredPort: UInt16 {
        switch variantID {
        case "notes2": return 8211
        case "notes3": return 8221
        case "livecontainer": return 8231
        default: return 8201
        }
    }

    @Published private(set) var isRunning = false
    @Published private(set) var lastError: String?
    @Published private(set) var port: UInt16 = AutomationServer.preferredPort
    @Published private(set) var requestCount = 0
    /// Accès depuis le réseau local (Wi-Fi) : l'écouteur accepte alors aussi
    /// les connexions des autres appareils du même réseau (le jeton reste
    /// exigé pour agir). Activé par défaut ; réglable dans Contrôle à distance.
    @Published private(set) var lanEnabled: Bool = true

    /// Jeton local (persisté) : à fournir dans `X-Notes-Token` ou `?token=`.
    let token: String

    private let queue = DispatchQueue(label: "com.notes.automation.server", qos: .userInitiated)
    /// Écouteur actif (état .ready). Un seul à la fois.
    private var listener: NWListener?
    /// Écouteur en cours d'essai (avant .ready). Non nil tant que le port
    /// n'a pas répondu : empêche un second start() de créer un doublon.
    private var pending: NWListener?
    /// Connexions HTTP en cours, annulées par stop().
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    /// Traitement des requêtes lentes (RPC iCTRL, capture) hors de la file
    /// réseau : un geste qui attend l'autorisation iOS (code de l'iPhone) ou
    /// une lecture d'arbre ne bloque plus /remote ni les autres requêtes.
    private let workQueue = DispatchQueue(label: "com.notes.automation.work", qos: .userInitiated, attributes: .concurrent)
    /// Appelants de start(completion:) en attente du résultat.
    private var startWaiters: [(Bool) -> Void] = []
    private var holdsKeepAlive = false
    /// Miroir de `lanEnabled`, lu uniquement sur `queue`.
    private var allowLAN = true
    /// Génération d'écoute : annule un redémarrage différé devenu caduc.
    private var restartGeneration = 0

    private init() {
        let lan = (UserDefaults.standard.object(forKey: Self.lanDefaultsKey) as? Bool) ?? true
        lanEnabled = lan
        allowLAN = lan
        if let stored = UserDefaults.standard.string(forKey: Self.tokenKey), stored.count >= 16 {
            token = stored
        } else {
            var bytes = [UInt8](repeating: 0, count: 16)
            _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
            let generated = bytes.map { String(format: "%02x", $0) }.joined()
            UserDefaults.standard.set(generated, forKey: Self.tokenKey)
            token = generated
        }
    }

    var baseURL: String { "http://127.0.0.1:\(port)" }

    /// Première adresse IPv4 Wi-Fi / Ethernet de cet iPhone (ex. 192.168.1.87).
    var lanAddress: String? { Self.lanIPv4Addresses().first }

    /// Lien /remote complet (avec jeton) à ouvrir depuis un ordinateur du même
    /// réseau, ou nil si l'iPhone n'a pas d'adresse locale.
    var lanRemoteURL: URL? {
        guard let ip = lanAddress else { return nil }
        return URL(string: "http://\(ip):\(port)/remote?token=\(token)")
    }

    /// Adresses IPv4 du Wi-Fi / Ethernet (en0 en premier), hors loopback,
    /// cellulaire (pdp_ip) et tunnels VPN (utun).
    static func lanIPv4Addresses() -> [String] {
        var addresses: [String] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return addresses }
        defer { freeifaddrs(first) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            let flags = Int32(bitPattern: entry.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0,
                  let sock = entry.pointee.ifa_addr,
                  sock.pointee.sa_family == sa_family_t(AF_INET) else { continue }
            let name = String(cString: entry.pointee.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("bridge") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(sock, socklen_t(sock.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: host)
            guard !ip.isEmpty, !addresses.contains(ip) else { continue }
            if name == "en0" {
                addresses.insert(ip, at: 0)
            } else {
                addresses.append(ip)
            }
        }
        return addresses
    }

    /// Démarre le serveur (sans effet s'il écoute déjà ou s'il démarre).
    /// `completion` est appelé sur le fil principal avec true quand le port
    /// écoute vraiment (false si aucun port n'a pu être ouvert ou si stop()
    /// est arrivé entre-temps).
    func start(completion: ((Bool) -> Void)? = nil) {
        queue.async { [weak self] in
            guard let self else {
                if let completion { DispatchQueue.main.async { completion(false) } }
                return
            }
            if let completion { self.startWaiters.append(completion) }
            self.startLocked()
        }
    }

    func stop() {
        queue.async { [weak self] in
            self?.stopLocked()
        }
    }

    /// Active ou coupe l'accès depuis le réseau local (Wi-Fi). L'écouteur est
    /// recréé sur le même port s'il tournait déjà.
    func setLANEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: Self.lanDefaultsKey)
        DispatchQueue.main.async { [weak self] in
            self?.lanEnabled = enabled
        }
        queue.async { [weak self] in
            guard let self, self.allowLAN != enabled else { return }
            self.allowLAN = enabled
            if self.listener != nil || self.pending != nil {
                self.restartLocked()
            }
        }
    }

    private func startLocked() {
        if listener != nil {
            flushStartWaiters(true)
            return
        }
        // Un essai est déjà en cours : ses appelants sont dans startWaiters.
        guard pending == nil else { return }
        restartGeneration += 1
        attemptStart(index: 0)
    }

    private func flushStartWaiters(_ ok: Bool) {
        let waiters = startWaiters
        startWaiters.removeAll()
        guard !waiters.isEmpty else { return }
        DispatchQueue.main.async {
            waiters.forEach { $0(ok) }
        }
    }

    /// Essaie le port préféré puis les suivants (+1…+7) jusqu'à en trouver un libre.
    private func attemptStart(index: Int) {
        let base = Self.preferredPort
        guard index < Self.portAttempts, let portNumber = NWEndpoint.Port(rawValue: base + UInt16(index)) else {
            let last = base + UInt16(Self.portAttempts - 1)
            let scope = allowLAN ? "127.0.0.1 et réseau local" : "127.0.0.1"
            pending = nil
            DispatchQueue.main.async { [weak self] in
                self?.isRunning = false
                self?.lastError = "Aucun port libre entre \(base) et \(last) (\(scope))."
            }
            setKeepAlive(false)
            flushStartWaiters(false)
            return
        }
        let candidatePort = base + UInt16(index)
        do {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            let candidate: NWListener
            if allowLAN {
                // Toutes les interfaces (Wi-Fi + 127.0.0.1) : un ordinateur du
                // même réseau ouvre /remote ; le jeton reste exigé pour agir.
                candidate = try NWListener(using: parameters, on: portNumber)
            } else {
                parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: portNumber)
                candidate = try NWListener(using: parameters)
            }
            pending = candidate
            candidate.stateUpdateHandler = { [weak self, weak candidate] state in
                guard let self, let candidate, self.pending === candidate else {
                    // Événement d'un essai abandonné (stop() ou essai suivant).
                    candidate?.cancel()
                    return
                }
                switch state {
                case .ready:
                    self.pending = nil
                    self.listener = candidate
                    DispatchQueue.main.async {
                        self.isRunning = true
                        self.lastError = nil
                        self.port = candidatePort
                    }
                    self.setKeepAlive(true)
                    self.flushStartWaiters(true)
                case .failed(let error):
                    candidate.cancel()
                    self.pending = nil
                    if index + 1 < Self.portAttempts {
                        // Port déjà pris (runner iCTRL, autre app…) : on essaie le suivant.
                        self.attemptStart(index: index + 1)
                    } else {
                        let scope = self.allowLAN ? "le réseau local (0.0.0.0)" : "127.0.0.1"
                        DispatchQueue.main.async {
                            self.isRunning = false
                            self.lastError = "Écoute impossible sur \(scope):\(candidatePort) — \(error.localizedDescription)"
                        }
                        self.setKeepAlive(false)
                        self.flushStartWaiters(false)
                    }
                case .cancelled:
                    // Annulé par stop() : pending a déjà été remis à nil.
                    break
                default:
                    break
                }
            }
            candidate.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }
            candidate.start(queue: queue)
        } catch {
            pending = nil
            attemptStart(index: index + 1)
        }
    }

    private func stopLocked() {
        restartGeneration += 1
        pending?.cancel()
        pending = nil
        listener?.cancel()
        listener = nil
        let open = Array(connections.values)
        connections.removeAll()
        for connection in open {
            connection.cancel()
        }
        DispatchQueue.main.async { [weak self] in
            self?.isRunning = false
            self?.lastError = nil
        }
        setKeepAlive(false)
        flushStartWaiters(false)
    }

    /// Recrée l'écouteur (changement d'accès réseau local) sur le même port,
    /// sans couper l'audio de fond. L'ancien écouteur peut mettre un instant à
    /// libérer le port : le nouvel essai est différé de 0,4 s.
    private func restartLocked() {
        restartGeneration += 1
        let generation = restartGeneration
        pending?.cancel()
        pending = nil
        listener?.cancel()
        listener = nil
        let open = Array(connections.values)
        connections.removeAll()
        for connection in open {
            connection.cancel()
        }
        queue.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, self.restartGeneration == generation else { return }
            guard self.listener == nil, self.pending == nil else { return }
            self.attemptStart(index: 0)
        }
    }

    /// Garde Note's éveillé (audio silencieux) tant que le serveur écoute : il
    /// reste joignable quand tu passes dans Safari pour ouvrir /remote.
    private func setKeepAlive(_ on: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if on, !self.holdsKeepAlive {
                self.holdsKeepAlive = true
                BackgroundAudioManager.shared.requestStart()
            } else if !on, self.holdsKeepAlive {
                self.holdsKeepAlive = false
                BackgroundAudioManager.shared.requestStop()
            }
        }
    }

    // MARK: - Connexions HTTP

    private func accept(_ connection: NWConnection) {
        connections[ObjectIdentifier(connection)] = connection
        connection.start(queue: queue)
        receive(on: connection, buffer: Data())
    }

    /// Retire la connexion de la liste et la ferme (toujours sur la file réseau).
    private func close(_ connection: NWConnection) {
        connections.removeValue(forKey: ObjectIdentifier(connection))
        connection.cancel()
    }

    /// Envoie une réponse préparée sur la file de travail puis ferme la
    /// connexion sur la file réseau (qui seule modifie `connections`).
    private func sendFromWorkQueue(_ response: AutomationHTTPResponse, on connection: NWConnection) {
        connection.send(content: response.serialized(), completion: .contentProcessed { [weak self] _ in
            guard let self else { connection.cancel(); return }
            self.queue.async { self.close(connection) }
        })
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            var current = buffer
            if let data {
                current.append(data)
            }
            if error != nil {
                self.close(connection)
                return
            }
            if let request = Self.parseRequest(current) {
                self.respond(to: request, on: connection)
            } else if isComplete || current.count > 2_000_000 {
                self.close(connection)
            } else {
                self.receive(on: connection, buffer: current)
            }
        }
    }

    static func parseRequest(_ data: Data) -> AutomationHTTPRequest? {
        let separator = Data("\r\n\r\n".utf8)
        guard let headerRange = data.range(of: separator) else { return nil }
        guard let headerText = String(data: data.subdata(in: 0..<headerRange.lowerBound), encoding: .utf8) else { return nil }
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else { return nil }
        let method = String(parts[0]).uppercased()
        let target = String(parts[1])
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }
        let contentLength = Int(headers["content-length"] ?? "0") ?? 0
        guard contentLength >= 0, contentLength <= 1_500_000 else { return nil }
        let bodyStart = headerRange.upperBound
        guard data.count >= bodyStart + contentLength else { return nil }
        let body = data.subdata(in: bodyStart..<(bodyStart + contentLength))

        var path = target
        var query: [String: String] = [:]
        if let queryStart = target.firstIndex(of: "?") {
            path = String(target[..<queryStart])
            let queryText = String(target[target.index(after: queryStart)...])
            for pair in queryText.split(separator: "&") {
                let pieces = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                let name = String(pieces[0]).removingPercentEncoding ?? String(pieces[0])
                let value = pieces.count > 1 ? (String(pieces[1]).removingPercentEncoding ?? String(pieces[1])) : ""
                query[name.lowercased()] = value
            }
        }
        return AutomationHTTPRequest(method: method, path: path, query: query, headers: headers, body: body)
    }

    private func authorized(_ request: AutomationHTTPRequest) -> Bool {
        if let header = request.headers["x-notes-token"], header == token { return true }
        if let queryToken = request.query["token"], queryToken == token { return true }
        return false
    }

    private func unauthorized() -> AutomationHTTPResponse {
        Self.jsonResponse(
            ["error": "Jeton manquant ou invalide (en-tête X-Notes-Token ou ?token=…)."],
            status: 401,
            reason: "Unauthorized"
        )
    }

    private func respond(to request: AutomationHTTPRequest, on connection: NWConnection) {
        let response: AutomationHTTPResponse
        switch (request.method, request.path) {
        case ("OPTIONS", _):
            response = AutomationHTTPResponse(status: 204, reason: "No Content", contentType: "text/plain", body: Data())
        case ("GET", "/"):
            var redirect = AutomationHTTPResponse(status: 302, reason: "Found", contentType: "text/plain", body: Data("Redirection vers /remote\n".utf8))
            redirect.extraHeaders["Location"] = "/remote"
            response = redirect
        case ("GET", "/remote"), ("GET", "/remote/"):
            let html = RemoteWebUI.html.replacingOccurrences(of: "__NOTES_SCHEME__", with: PairingFileStore.callbackScheme + "://")
            var page = AutomationHTTPResponse(contentType: "text/html; charset=utf-8", body: Data(html.utf8))
            page.extraHeaders["Cache-Control"] = "no-store"
            response = page
        case ("GET", "/favicon.ico"):
            response = AutomationHTTPResponse(status: 204, reason: "No Content", contentType: "image/x-icon", body: Data())
        case ("GET", "/health"):
            response = Self.jsonResponse([
                "ok": true,
                "app": "Note's",
                "variant": Self.variantID,
                "version": Self.appVersionShort,
                "server_port": Int(port),
                "remote": "/remote",
                "lan_enabled": allowLAN,
                "transfer": Self.transferSourceProvider != nil,
            ])
        case ("GET", "/transfer/manifest"):
            if let source = Self.transferSourceProvider?() {
                switch transferAuthorization(request, on: connection, source: source) {
                case .allowed:
                    streamTransferManifest(on: connection, source: source)
                    DispatchQueue.main.async { [weak self] in self?.requestCount += 1 }
                    return
                case .pairingRequired(let clientID, let label):
                    source.requestClientApproval(clientID, label)
                    response = pairingRequired()
                case .unauthorized:
                    response = unauthorized()
                }
            } else {
                response = unauthorized()
            }
        case ("GET", "/transfer/file"):
            if let source = Self.transferSourceProvider?() {
                switch transferAuthorization(request, on: connection, source: source) {
                case .allowed:
                    streamTransferFile(request, on: connection, source: source)
                    DispatchQueue.main.async { [weak self] in self?.requestCount += 1 }
                    return
                case .pairingRequired(let clientID, let label):
                    source.requestClientApproval(clientID, label)
                    response = pairingRequired()
                case .unauthorized:
                    response = unauthorized()
                }
            } else {
                response = unauthorized()
            }
        case ("GET", "/schema"):
            response = authorized(request) ? Self.jsonResponse(schema()) : unauthorized()
        case ("POST", "/rpc"):
            if authorized(request) {
                DispatchQueue.main.async { [weak self] in self?.requestCount += 1 }
                workQueue.async { [weak self] in
                    guard let self else { return }
                    let rpcResponse = self.handleRPC(request)
                    self.sendFromWorkQueue(rpcResponse, on: connection)
                }
                return
            } else {
                response = unauthorized()
            }
        case ("GET", "/ictrl/runner.ipa"):
            if let url = ICTRLEngine.shared.runnerIPAURL(), let data = try? Data(contentsOf: url) {
                var file = AutomationHTTPResponse(contentType: "application/octet-stream", body: data)
                file.extraHeaders["Content-Disposition"] = "attachment; filename=\"iCTRLUITests-Runner.ipa\""
                file.extraHeaders["Cache-Control"] = "no-store"
                response = file
            } else {
                response = Self.jsonResponse(["error": "IPA du moteur iCTRL absente du bundle de Note's."], status: 404, reason: "Not Found")
            }
        case ("GET", "/screenshot.png"):
            if authorized(request) {
                DispatchQueue.main.async { [weak self] in self?.requestCount += 1 }
                workQueue.async { [weak self] in
                    guard let self else { return }
                    let shotResponse: AutomationHTTPResponse
                    do {
                        let data = try AutomationEngine.shared.queue.sync { try AutomationEngine.shared.screenshotPNG() }
                        var shot = AutomationHTTPResponse(contentType: "image/png", body: data)
                        shot.extraHeaders["Cache-Control"] = "no-store"
                        shotResponse = shot
                    } catch {
                        shotResponse = Self.jsonResponse(["error": error.localizedDescription], status: 500, reason: "Internal Server Error")
                    }
                    self.sendFromWorkQueue(shotResponse, on: connection)
                }
                return
            } else {
                response = unauthorized()
            }
        default:
            response = Self.jsonResponse(["error": "Route inconnue — voir GET /schema."], status: 404, reason: "Not Found")
        }
        connection.send(content: response.serialized(), completion: .contentProcessed { [weak self] _ in
            self?.close(connection)
        })
        DispatchQueue.main.async { [weak self] in
            self?.requestCount += 1
        }
    }

    // MARK: - Transfert direct entre instances (Note's / LiveContainer)

    private enum TransferAuthorization {
        case allowed
        case unauthorized
        case pairingRequired(clientID: String, label: String)
    }

    /// Autorise une route de transfert, toujours depuis 127.0.0.1 uniquement
    /// (un appareil du même Wi-Fi ne doit jamais pouvoir lire les données) :
    /// - jeton partagé de l'App Group (même Apple ID) ;
    /// - ou instance déjà approuvée par l'utilisateur dans cette app (autre
    ///   Apple ID : chaque équipe de signature a son propre dossier de groupe,
    ///   donc pas de jeton commun) ;
    /// - sinon « autorisation nécessaire » : l'autre instance demandera
    ///   l'accord de l'utilisateur, mémorisé ensuite pour ce client.
    private func transferAuthorization(_ request: AutomationHTTPRequest, on connection: NWConnection, source: AutomationTransferSource) -> TransferAuthorization {
        if let remote = connection.currentPath?.remoteEndpoint {
            let text = "\(remote)"
            if !(text.contains("127.0.0.1") || text.contains("::1") || text.contains("localhost")) { return .unauthorized }
        }
        let supplied = request.headers["x-notes-token"] ?? request.query["token"] ?? ""
        let expected = source.token
        if expected.count >= 16, supplied == expected { return .allowed }
        if let client = request.headers["x-notes-client"], Self.isValidTransferClientID(client) {
            if source.isClientApproved(client) { return .allowed }
            let label = Self.sanitizedTransferLabel(request.headers["x-notes-instance"] ?? "")
            return .pairingRequired(clientID: client, label: label)
        }
        return .unauthorized
    }

    /// Client ID : 16 à 80 caractères hexadécimaux minuscules (ou « - »).
    private static func isValidTransferClientID(_ client: String) -> Bool {
        guard client.count >= 16, client.count <= 80 else { return false }
        let hex = CharacterSet(charactersIn: "0123456789abcdef-")
        return client.unicodeScalars.allSatisfy { hex.contains($0) }
    }

    /// Nom lisible de l'instance demandeuse (ASCII simple, 60 caractères max).
    private static func sanitizedTransferLabel(_ raw: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 '().-")
        var scalars = String.UnicodeScalarView()
        for scalar in raw.unicodeScalars where allowed.contains(scalar) {
            scalars.append(scalar)
        }
        let text = String(scalars).trimmingCharacters(in: .whitespaces)
        let clipped = String(text.prefix(60))
        return clipped.isEmpty ? "Une autre Note's" : clipped
    }

    /// Réponse 403 : l'autre Note's (autre Apple ID) doit faire accepter
    /// l'import par l'utilisateur dans son alerte « Autoriser l'import des données ? ».
    private func pairingRequired() -> AutomationHTTPResponse {
        Self.jsonResponse(
            ["error": "Autorisation nécessaire dans l'autre instance (autre Apple ID).", "pairing_required": true],
            status: 403,
            reason: "Forbidden"
        )
    }

    /// Manifeste JSONL : une ligne par entrée à copier (dossier, fichier, lien
    /// symbolique) pour les mêmes racines et exclusions que l'export .zip.
    private static func buildTransferManifest(source: AutomationTransferSource) -> Data {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        let keySet = Set(keys)
        var out = Data()
        for root in source.roots {
            guard let enumerator = fm.enumerator(at: root.url, includingPropertiesForKeys: keys, options: [], errorHandler: nil) else { continue }
            while true {
                let finished = autoreleasepool { () -> Bool in
                    guard let any = enumerator.nextObject() else { return true }
                    guard let itemURL = any as? URL else { return false }
                    let values = try? itemURL.resourceValues(forKeys: keySet)
                    let isLink = values?.isSymbolicLink == true
                    let isDir = (values?.isDirectory == true) && !isLink
                    guard let rel = source.relativePath(of: itemURL, under: root.url), !rel.isEmpty else {
                        if isDir { enumerator.skipDescendants() }
                        return false
                    }
                    if source.isExcluded(rel) {
                        if isDir { enumerator.skipDescendants() }
                        return false
                    }
                    var line: [String: Any] = ["p": root.prefix + "/" + rel]
                    if isLink {
                        line["t"] = "l"
                        line["k"] = (try? fm.destinationOfSymbolicLink(atPath: itemURL.path)) ?? ""
                        enumerator.skipDescendants()
                    } else if isDir {
                        line["t"] = "d"
                    } else {
                        line["t"] = "f"
                        line["s"] = values?.fileSize ?? 0
                        line["m"] = Int64((values?.contentModificationDate ?? Date.distantPast).timeIntervalSince1970)
                    }
                    if let data = try? JSONSerialization.data(withJSONObject: line, options: []),
                       let text = String(data: data, encoding: .utf8) {
                        out.append(Data((text + "\n").utf8))
                    }
                    return false
                }
                if finished { break }
            }
        }
        return out
    }

    private func sendTransferJSON(_ object: Any, status: Int, reason: String, on connection: NWConnection) {
        let response = Self.jsonResponse(object, status: status, reason: reason)
        connection.send(content: response.serialized(), completion: .contentProcessed { [weak self] _ in
            self?.close(connection)
        })
    }

    private func streamTransferManifest(on connection: NWConnection, source: AutomationTransferSource) {
        let body = Self.buildTransferManifest(source: source)
        let head = "HTTP/1.1 200 OK\r\nContent-Type: application/x-ndjson; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\nCache-Control: no-store\r\n\r\n"
        var payload = Data(head.utf8)
        payload.append(body)
        connection.send(content: payload, completion: .contentProcessed { [weak self] _ in
            self?.close(connection)
        })
    }

    /// Chemin local correspondant à une entrée du manifeste, nil si hors des
    /// racines connues ou si le chemin contient « .. ».
    private static func resolveTransferPath(_ entry: String, source: AutomationTransferSource) -> URL? {
        for root in source.roots {
            let prefix = root.prefix + "/"
            guard entry.hasPrefix(prefix) else { continue }
            let rel = String(entry.dropFirst(prefix.count))
            if rel.isEmpty { return nil }
            let comps = rel.split(separator: "/", omittingEmptySubsequences: false)
            if comps.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) { return nil }
            if source.isExcluded(rel) { return nil }
            return root.url.appendingPathComponent(rel)
        }
        return nil
    }

    /// Sert un fichier en flux (morceaux de 512 Ko) sans le charger en mémoire.
    private func streamTransferFile(_ request: AutomationHTTPRequest, on connection: NWConnection, source: AutomationTransferSource) {
        guard let entry = request.query["path"], !entry.isEmpty else {
            sendTransferJSON(["error": "Chemin manquant."], status: 400, reason: "Bad Request", on: connection)
            return
        }
        guard let url = Self.resolveTransferPath(entry, source: source) else {
            sendTransferJSON(["error": "Chemin interdit."], status: 403, reason: "Forbidden", on: connection)
            return
        }
        var st = stat()
        guard lstat(url.path, &st) == 0 else {
            sendTransferJSON(["error": "Fichier introuvable."], status: 404, reason: "Not Found", on: connection)
            return
        }
        // Uniquement un vrai fichier (pas un lien symbolique ni un dossier).
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        guard (attrs?[.type] as? FileAttributeType) == .typeRegular else {
            sendTransferJSON(["error": "Fichier introuvable."], status: 404, reason: "Not Found", on: connection)
            return
        }
        let size = Int64(st.st_size)
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else {
            sendTransferJSON(["error": "Fichier illisible."], status: 404, reason: "Not Found", on: connection)
            return
        }
        let head = "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nContent-Length: \(size)\r\nConnection: close\r\nCache-Control: no-store\r\n\r\n"
        connection.send(content: Data(head.utf8), completion: .contentProcessed { [weak self] error in
            if error != nil {
                Darwin.close(fd)
                if let self { self.close(connection) } else { connection.cancel() }
                return
            }
            guard let self else {
                Darwin.close(fd)
                connection.cancel()
                return
            }
            let buffer = UnsafeMutableRawPointer.allocate(byteCount: 512 * 1024, alignment: MemoryLayout<UInt8>.alignment)
            self.sendTransferChunk(fd: fd, remaining: size, buffer: buffer, connection: connection)
        })
    }

    private func sendTransferChunk(fd: Int32, remaining: Int64, buffer: UnsafeMutableRawPointer, connection: NWConnection) {
        if remaining <= 0 {
            buffer.deallocate()
            Darwin.close(fd)
            self.close(connection)
            return
        }
        let want = Int(min(Int64(512 * 1024), remaining))
        let n = read(fd, buffer, want)
        if n < 0 {
            if errno == EINTR {
                self.sendTransferChunk(fd: fd, remaining: remaining, buffer: buffer, connection: connection)
                return
            }
            buffer.deallocate()
            Darwin.close(fd)
            self.close(connection)
            return
        }
        if n == 0 {
            // Fichier tronqué depuis le manifeste : on coupe (le client verra une taille différente).
            buffer.deallocate()
            Darwin.close(fd)
            self.close(connection)
            return
        }
        let chunk = Data(bytes: buffer, count: n)
        connection.send(content: chunk, completion: .contentProcessed { [weak self] error in
            if error != nil {
                Darwin.close(fd)
                buffer.deallocate()
                if let self { self.close(connection) } else { connection.cancel() }
                return
            }
            guard let self else {
                Darwin.close(fd)
                buffer.deallocate()
                connection.cancel()
                return
            }
            self.sendTransferChunk(fd: fd, remaining: remaining - Int64(n), buffer: buffer, connection: connection)
        })
    }

    // MARK: - JSON

    private static func jsonResponse(_ object: Any, status: Int = 200, reason: String = "OK") -> AutomationHTTPResponse {
        let body = (try? JSONSerialization.data(withJSONObject: object, options: [])) ?? Data("{}".utf8)
        return AutomationHTTPResponse(status: status, reason: reason, contentType: "application/json; charset=utf-8", body: body)
    }

    private func schema() -> [String: Any] {
        [
            "name": "notes-ictrl",
            "app": "Note's",
            "variant": Self.variantID,
            "transport": "HTTP local 127.0.0.1:\(port) et réseau local (Wi-Fi, si activé) — interface /remote",
            "auth": "en-tête X-Notes-Token ou ?token=… (sauf GET /, /remote, /favicon.ico, /health, /ictrl/runner.ipa)",
            "endpoints": ["GET /", "GET /remote", "GET /health", "GET /schema", "GET /screenshot.png", "GET /ictrl/runner.ipa", "POST /rpc"],
            "methods": [
                ["name": "device.status", "params": [String: Any]()],
                ["name": "screenshot", "params": [String: Any]()],
                ["name": "orientation.get", "params": [String: Any]()],
                ["name": "apps.list", "params": [String: Any]()],
                ["name": "processes.list", "params": [String: Any]()],
                ["name": "app.launch", "params": ["bundle_id": "String", "kill_existing": "Bool (optionnel)"]],
                ["name": "app.terminate", "params": ["pid": "Int"]],
                ["name": "macro.list", "params": [String: Any]()],
                ["name": "macro.get", "params": ["name": "String"]],
                ["name": "macro.save", "params": ["macro": "objet notes.macro/1"]],
                ["name": "macro.delete", "params": ["name": "String"]],
                ["name": "macro.run", "params": ["name": "String"]],
                ["name": "macro.stop", "params": [String: Any]()],
                ["name": "macro.status", "params": [String: Any]()],
                ["name": "ictrl.status", "params": [String: Any]()],
                ["name": "ictrl.install", "params": [String: Any]()],
                ["name": "ictrl.mount", "params": [String: Any]()],
                ["name": "ictrl.pair", "params": ["client_name": "String (optionnel)"]],
                ["name": "ictrl.start", "params": [String: Any]()],
                ["name": "ictrl.call", "params": ["method": "String (tap, double_tap, drag, swipe, scroll, page, type, page_source, home, launch_app…)", "params": "objet de paramètres iCTRL"]],
            ],
            "ictrl": [
                "runner": "iCTRLUITests-Runner (OpenMinis/iCTRL) sur 127.0.0.1:8200 (ou 8201…8205)",
                "bundled": "l'IPA du runner (v1.98.16) est incluse dans Note's 3.2.0 : GET /ictrl/runner.ipa la sert sur 127.0.0.1 ; ictrl.install ouvre SideStore (sidestore://install?url=…) qui la signe et l'installe ; ictrl.mount monte la DDI (tunnel StikKit) requise par testmanagerd.",
                "note": "3.9.1 : les touchers, la saisie et l'arbre d'accessibilité sont exécutés par le moteur intégré de Note's lui-même (aucune app séparée à installer) ; ictrl.call les déclenche, ictrl.start démarre le moteur intégré.",
            ],
        ]
    }

    private func handleRPC(_ request: AutomationHTTPRequest) -> AutomationHTTPResponse {
        guard let object = try? JSONSerialization.jsonObject(with: request.body),
              let dict = object as? [String: Any],
              let method = dict["method"] as? String else {
            return Self.jsonResponse(
                ["error": "Corps JSON invalide — attendu : {\"id\": 1, \"method\": \"…\", \"params\": {…}}."],
                status: 400,
                reason: "Bad Request"
            )
        }
        let id = dict["id"] ?? NSNull()
        let params = dict["params"] as? [String: Any] ?? [:]
        do {
            let result = try dispatch(method: method, params: params)
            return Self.jsonResponse(["jsonrpc": "2.0", "id": id, "result": result])
        } catch {
            return Self.jsonResponse([
                "jsonrpc": "2.0",
                "id": id,
                "error": ["code": -32000, "message": error.localizedDescription],
            ])
        }
    }

    private func dispatch(method: String, params: [String: Any]) throws -> Any {
        let engine = AutomationEngine.shared
        switch method {
        case "device.status":
            let info = Bundle.main.infoDictionary ?? [:]
            return [
                "app": "Note's",
                "variant": Self.variantID,
                "variant_label": Self.variantLabel,
                "bundle_id": Bundle.main.bundleIdentifier ?? "",
                "version": info["CFBundleShortVersionString"] as? String ?? "",
                "build": info["CFBundleVersion"] as? String ?? "",
                "server_port": Int(port),
                "remote": "/remote",
            ]
        case "orientation.get":
            let value = try AutomationEngine.shared.queue.sync { try engine.orientation() }
            return ["orientation": Int(value), "label": AutomationEngine.orientationLabel(value)]
        case "screenshot":
            let data = try AutomationEngine.shared.queue.sync { try engine.screenshotPNG() }
            let image = UIImage(data: data)
            return [
                "bytes": data.count,
                "width": Int(image?.size.width ?? 0),
                "height": Int(image?.size.height ?? 0),
                "png_base64": data.base64EncodedString(),
            ]
        case "apps.list":
            let apps = try AutomationEngine.shared.queue.sync { try engine.listApps() }
            return [
                "count": apps.count,
                "apps": apps.map {
                    ["bundle_id": $0.bundleID, "name": $0.name, "version": $0.version, "system": $0.isSystem] as [String: Any]
                },
            ]
        case "processes.list":
            let processes = try AutomationEngine.shared.queue.sync { try engine.listProcesses() }
            return [
                "count": processes.count,
                "processes": processes.map {
                    ["pid": Int($0.pid), "executable": $0.executable] as [String: Any]
                },
            ]
        case "app.launch":
            guard let bundleId = (params["bundle_id"] as? String) ?? (params["bundleId"] as? String), !bundleId.isEmpty else {
                throw AutomationFfiError(code: -32602, message: "Paramètre bundle_id requis.")
            }
            let killExisting = (params["kill_existing"] as? Bool) ?? false
            let pid = try AutomationEngine.shared.queue.sync { try engine.launchApp(bundleID: bundleId, killExisting: killExisting) }
            return ["pid": Int(pid), "bundle_id": bundleId]
        case "app.terminate":
            guard let pidNumber = params["pid"] as? NSNumber else {
                throw AutomationFfiError(code: -32602, message: "Paramètre pid requis.")
            }
            try AutomationEngine.shared.queue.sync { try engine.terminateApp(pid: pidNumber.uint32Value) }
            return ["ok": true, "pid": pidNumber.intValue]
        case "macro.list":
            let macros = AutomationMacroStore.shared.snapshot()
            return [
                "count": macros.count,
                "macros": macros.map {
                    ["name": $0.name, "steps": $0.steps.count, "repeat": $0.effectiveRepeatCount, "loop": $0.isLooping] as [String: Any]
                },
            ]
        case "macro.get":
            guard let name = params["name"] as? String else {
                throw AutomationFfiError(code: -32602, message: "Paramètre name requis.")
            }
            guard let macro = AutomationMacroStore.shared.macro(named: name) else {
                throw AutomationMacroError.notFound(name)
            }
            let data = try JSONEncoder().encode(macro)
            let json: Any = (try? JSONSerialization.jsonObject(with: data)) ?? [String: Any]()
            return ["macro": json]
        case "macro.save":
            guard let raw = params["macro"] else {
                throw AutomationFfiError(code: -32602, message: "Paramètre macro requis (objet JSON notes.macro/1).")
            }
            let rawData = try JSONSerialization.data(withJSONObject: raw)
            let macro = try JSONDecoder().decode(AutomationMacro.self, from: rawData)
            let saved = try AutomationMacroStore.shared.save(macro)
            return ["saved": saved.name]
        case "macro.delete":
            guard let name = params["name"] as? String else {
                throw AutomationFfiError(code: -32602, message: "Paramètre name requis.")
            }
            AutomationMacroStore.shared.delete(named: name)
            return ["deleted": name]
        case "macro.run":
            guard let name = params["name"] as? String else {
                throw AutomationFfiError(code: -32602, message: "Paramètre name requis.")
            }
            guard let macro = AutomationMacroStore.shared.macro(named: name) else {
                throw AutomationMacroError.notFound(name)
            }
            try AutomationMacroRunner.shared.run(macro)
            return ["started": macro.name]
        case "macro.stop":
            AutomationMacroRunner.shared.stop()
            return ["stopping": true]
        case "macro.status":
            return AutomationMacroRunner.shared.statusSnapshot()
        case "ictrl.status":
            return ICTRLEngine.shared.status()
        case "ictrl.install":
            let engine = ICTRLEngine.shared
            let opened = engine.beginInstall(serverPort: port)
            let note = engine.installMessage
            if !opened {
                throw AutomationFfiError(code: -32000, message: note.isEmpty ? "Installation du moteur iCTRL impossible : SideStore introuvable ou IPA absente." : note)
            }
            return [
                "requested": true,
                "served_at": "http://127.0.0.1:\(port)/ictrl/runner.ipa",
                "installer": engine.installerScheme() ?? "",
                "message": note,
            ]
        case "ictrl.mount":
            let ready = ICTRLEngine.shared.prepareDDI()
            return [
                "requested": true,
                "ddi_mounted": ready,
                "message": ready ? "DDI déjà montée — le moteur iCTRL peut démarrer." : "Tunnel et montage de la DDI lancés (LocalDevVPN doit être connecté) — suis ictrl.status (tunnel_connected, ddi_mounted).",
            ]
        case "ictrl.pair":
            let engine = ICTRLEngine.shared
            let clientName = (params["client_name"] as? String) ?? "Note's"
            guard let info = engine.probe() else { throw ICTRLError.runnerNotFound }
            engine.beginPairing(clientName: clientName)
            return [
                "pairing": true,
                "runner_port": Int(info.port),
                "message": "Demande d'association envoyée — sur l'iPhone, tire la notification du moteur iCTRL et appuie sur « Autoriser ».",
            ]
        case "ictrl.start":
            // 3.9.1 : moteur intégré (tout dans Note's, aucune app séparée).
            NotesUIAutomation.shared.start()
            return [
                "requested": true,
                "integrated": true,
                "message": "Démarrage du moteur intégré Note's (aucune app séparée) — réponds au code de l'iPhone s'il est demandé.",
            ]
        case "ictrl.call":
            guard let subMethod = params["method"] as? String, !subMethod.isEmpty else {
                throw AutomationFfiError(code: -32602, message: "Paramètre method requis (ex. « tap », « drag », « type », « page_source »).")
            }
            let subParams = params["params"] as? [String: Any] ?? [:]
            let result = try ICTRLEngine.shared.call(method: subMethod, params: subParams)
            return ["result": result]
        default:
            throw AutomationFfiError(code: -32601, message: "Méthode inconnue : \(method)")
        }
    }
}

/// Fournisseur du transfert direct entre instances : jeton partagé (App
/// Group) et racines de données, fournis par le module principal via
/// `AutomationServer.transferSourceProvider`.
struct AutomationTransferSource {
    let token: String
    /// (préfixe du manifeste, dossier local) : « Documents », « Group/Documents », « AppSupport ».
    let roots: [(prefix: String, url: URL)]
    /// Vrai si cette instance (client ID) a déjà été approuvée par
    /// l'utilisateur dans cette app (import entre deux Apple ID différents).
    var isClientApproved: (String) -> Bool = { _ in false }
    /// Demande l'accord de l'utilisateur dans cette app (appelé depuis le
    /// serveur local, sur un fil de fond ; client ID, nom de l'instance).
    var requestClientApproval: (String, String) -> Void = { _, _ in }

    /// Chemin relatif de `fileURL` sous `root` (NSDirectoryEnumerator peut
    /// renvoyer « /private/var/… » alors que la racine est « /var/… »).
    func relativePath(of fileURL: URL, under root: URL) -> String? {
        let filePath = fileURL.path
        var bases = [root.path]
        let standardized = root.standardizedFileURL.path
        if !bases.contains(standardized) { bases.append(standardized) }
        let resolved = root.resolvingSymlinksInPath().path
        if !bases.contains(resolved) { bases.append(resolved) }
        for rawBase in bases {
            let base = rawBase.hasSuffix("/") ? String(rawBase.dropLast()) : rawBase
            if filePath == base { return "" }
            if filePath.hasPrefix(base + "/") { return String(filePath.dropFirst(base.count + 1)) }
        }
        let resolvedFile = fileURL.resolvingSymlinksInPath().path
        for rawBase in bases {
            let base = rawBase.hasSuffix("/") ? String(rawBase.dropLast()) : rawBase
            if resolvedFile == base { return "" }
            if resolvedFile.hasPrefix(base + "/") { return String(resolvedFile.dropFirst(base.count + 1)) }
        }
        return nil
    }

    /// Mêmes exclusions que l'export .zip : caches / fichiers temporaires,
    /// corbeille et dossier des sauvegardes.
    func isExcluded(_ rel: String) -> Bool {
        let components = (rel as NSString).pathComponents
        guard let first = components.first else { return false }
        if first == "Sauvegardes" || first == ".Trash" { return true }
        for component in components {
            if component == "Caches" || component == "tmp" || component == ".DS_Store" { return true }
        }
        return false
    }
}
