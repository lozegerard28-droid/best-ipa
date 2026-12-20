//
//  AutomationServer.swift
//  Note's (StikKit)
//
//  Serveur JSON-RPC local du moteur iCTRL — écoute UNIQUEMENT sur
//  127.0.0.1:8200 (cet iPhone uniquement). Un jeton aléatoire est exigé
//  sur toutes les routes sauf /, /remote, /favicon.ico et /health
//  (en-tête X-Notes-Token ou ?token=…).
//
//  Routes :
//  - GET  /              → redirection vers /remote
//  - GET  /remote        → interface web (HTML autonome, RemoteWebUI)
//  - GET  /health        → état du serveur (sans jeton)
//  - GET  /schema        → liste des méthodes
//  - GET  /screenshot.png → capture d'écran PNG
//  - POST /rpc           → { "id": …, "method": "…", "params": { … } }
//
//  2.11.0 : démarre tout seul au lancement de Note's (AppDelegate) et garde
//  Note's éveillé (audio silencieux) tant qu'il écoute, pour rester joignable
//  quand tu passes dans Safari (/remote).
//

import Combine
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
    static let defaultPort: UInt16 = 8200
    private static let tokenKey = "notes.automation.serverToken"

    @Published private(set) var isRunning = false
    @Published private(set) var lastError: String?
    @Published private(set) var port: UInt16 = AutomationServer.defaultPort
    @Published private(set) var requestCount = 0

    /// Jeton local (persisté) : à fournir dans `X-Notes-Token` ou `?token=`.
    let token: String

    private let queue = DispatchQueue(label: "com.notes.automation.server", qos: .userInitiated)
    private var listener: NWListener?
    private var holdsKeepAlive = false

    private init() {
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

    func start() {
        queue.async { [weak self] in
            self?.startLocked()
        }
    }

    func stop() {
        queue.async { [weak self] in
            self?.stopLocked()
        }
    }

    private func startLocked() {
        guard listener == nil else { return }
        guard let portNumber = NWEndpoint.Port(rawValue: Self.defaultPort) else {
            DispatchQueue.main.async { [weak self] in
                self?.lastError = "Port \(Self.defaultPort) invalide."
            }
            return
        }
        do {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: portNumber)
            let listener = try NWListener(using: parameters)
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    DispatchQueue.main.async {
                        self?.isRunning = true
                        self?.lastError = nil
                        self?.port = Self.defaultPort
                    }
                    self?.setKeepAlive(true)
                case .failed(let error):
                    DispatchQueue.main.async {
                        self?.isRunning = false
                        self?.lastError = "Écoute impossible sur 127.0.0.1:\(Self.defaultPort) — \(error.localizedDescription)"
                    }
                    self?.setKeepAlive(false)
                    self?.queue.async { self?.stopLocked() }
                case .cancelled:
                    DispatchQueue.main.async { self?.isRunning = false }
                    self?.setKeepAlive(false)
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            DispatchQueue.main.async { [weak self] in
                self?.isRunning = false
                self?.lastError = "Écoute impossible sur 127.0.0.1:\(Self.defaultPort) — \(error.localizedDescription)"
            }
        }
    }

    private func stopLocked() {
        listener?.cancel()
        listener = nil
        DispatchQueue.main.async { [weak self] in
            self?.isRunning = false
        }
        setKeepAlive(false)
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
        connection.start(queue: queue)
        receive(on: connection, buffer: Data())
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
                connection.cancel()
                return
            }
            if let request = Self.parseRequest(current) {
                self.respond(to: request, on: connection)
            } else if isComplete || current.count > 2_000_000 {
                connection.cancel()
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
            var page = AutomationHTTPResponse(contentType: "text/html; charset=utf-8", body: Data(RemoteWebUI.html.utf8))
            page.extraHeaders["Cache-Control"] = "no-store"
            response = page
        case ("GET", "/favicon.ico"):
            response = AutomationHTTPResponse(status: 204, reason: "No Content", contentType: "image/x-icon", body: Data())
        case ("GET", "/health"):
            response = Self.jsonResponse([
                "ok": true,
                "app": "Note's",
                "variant": SurvieCoordinator.variantID,
                "server_port": Int(port),
                "remote": "/remote",
            ])
        case ("GET", "/schema"):
            response = authorized(request) ? Self.jsonResponse(schema()) : unauthorized()
        case ("POST", "/rpc"):
            response = authorized(request) ? handleRPC(request) : unauthorized()
        case ("GET", "/screenshot.png"):
            if authorized(request) {
                do {
                    let data = try AutomationEngine.shared.queue.sync { try AutomationEngine.shared.screenshotPNG() }
                    var shot = AutomationHTTPResponse(contentType: "image/png", body: data)
                    shot.extraHeaders["Cache-Control"] = "no-store"
                    response = shot
                } catch {
                    response = Self.jsonResponse(["error": error.localizedDescription], status: 500, reason: "Internal Server Error")
                }
            } else {
                response = unauthorized()
            }
        default:
            response = Self.jsonResponse(["error": "Route inconnue — voir GET /schema."], status: 404, reason: "Not Found")
        }
        connection.send(content: response.serialized(), completion: .contentProcessed { _ in
            connection.cancel()
        })
        DispatchQueue.main.async { [weak self] in
            self?.requestCount += 1
        }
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
            "variant": SurvieCoordinator.variantID,
            "transport": "HTTP local 127.0.0.1:\(port) (cet iPhone uniquement) — interface /remote",
            "auth": "en-tête X-Notes-Token ou ?token=… (sauf GET /, /remote, /favicon.ico, /health)",
            "endpoints": ["GET /", "GET /remote", "GET /health", "GET /schema", "GET /screenshot.png", "POST /rpc"],
            "methods": [
                ["name": "survie.state", "params": [String: Any]()],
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
                "variant": SurvieCoordinator.variantID,
                "variant_label": SurvieCoordinator.ownLabel,
                "bundle_id": Bundle.main.bundleIdentifier ?? "",
                "version": info["CFBundleShortVersionString"] as? String ?? "",
                "build": info["CFBundleVersion"] as? String ?? "",
                "server_port": Int(port),
                "remote": "/remote",
                "survie": SurvieCoordinator.shared.isSessionActive,
            ]
        case "survie.state":
            return SurvieCoordinator.shared.snapshot()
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
        default:
            throw AutomationFfiError(code: -32601, message: "Méthode inconnue : \(method)")
        }
    }
}
