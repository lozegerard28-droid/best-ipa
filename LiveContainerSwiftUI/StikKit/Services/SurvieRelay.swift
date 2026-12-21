//
//  SurvieRelay.swift
//  Note's (StikKit)
//
//  Relais local de la survie multi-instance (3.1.0) : chaque variante Note's
//  expose sa session GPS sur 127.0.0.1 (cet iPhone uniquement) et dit quelle
//  session elle suit. C'est le canal entre les variantes quand elles n'ont
//  pas d'App Group partagé (signatures différentes, outils différents) :
//  la boucle locale du téléphone, elle, marche toujours.
//
//  Routes (JSON, sans jeton ; 127.0.0.1 uniquement) :
//    GET /survie/session → session détenue par cette variante (JSON), ou
//                          {"ended":true} pendant 12 s après un Stop explicite,
//                          ou 404 ;
//    GET /survie/pairing → copie du fichier d'appairage de la variante qui
//                          pilote (brut), servie seulement pendant une session
//                          active : le secours l'importe pour pouvoir simuler
//                          la position à son tour (4 points) ;
//    GET /survie/who     → {"variant":"notes2","following":"<id de session>"}.
//
//  Ports fixes par variante : Note's 18300, Note's 2 18310, Note's 3 18320,
//  Note's (bundle LiveContainer) 18330 ; +1, +2, +3 si le port est déjà pris.
//

import Foundation
import Network

final class SurvieRelay {
    static let shared = SurvieRelay()

    static let candidateCount = 4

    private let queue = DispatchQueue(label: "com.notes.survie.relay", qos: .utility)
    private let lock = NSLock()
    private var listener: NWListener?
    private var payload: Data?
    private var pairing: Data?
    private var endedUntil: TimeInterval = 0
    private var following: String = ""
    private var readyPort: UInt16 = 0
    private var started = false

    /// Appelé sur le thread principal quand le relais écoute (port effectif).
    var onReady: ((UInt16) -> Void)?

    private init() {}

    static func basePort(for variant: String) -> UInt16 {
        switch variant {
        case "notes2": return 18310
        case "notes3": return 18320
        case "livecontainer": return 18330
        default: return 18300
        }
    }

    static func candidatePorts(for variant: String) -> [UInt16] {
        let base = basePort(for: variant)
        return (0..<candidateCount).map { base + UInt16($0) }
    }

    @discardableResult
    func start() -> Bool {
        let already = lock.notesLocked { started }
        guard !already else { return true }
        lock.notesLocked { started = true }
        queue.async { [weak self] in self?.attempt(index: 0) }
        return true
    }

    /// Met à jour ce que le relais répond (session détenue, appairage, fin explicite, session suivie).
    func update(sessionPayload: Data?, pairing: Data?, endedUntil: TimeInterval, following: String) {
        lock.notesLocked {
            payload = sessionPayload
            self.pairing = pairing
            self.endedUntil = endedUntil
            self.following = following
        }
    }

    // MARK: - Écoute

    private func attempt(index: Int) {
        let ports = Self.candidatePorts(for: SurvieCoordinator.variantID)
        guard index < ports.count, let number = NWEndpoint.Port(rawValue: ports[index]) else {
            LogManager.shared.addErrorLog("Survie : aucun port libre pour le relais local (\(ports.first ?? 0)…\(ports.last ?? 0)).")
            return
        }
        do {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: number)
            let candidate = try NWListener(using: parameters)
            var settled = false
            candidate.stateUpdateHandler = { [weak self] state in
                guard let self else {
                    candidate.cancel()
                    return
                }
                switch state {
                case .ready:
                    settled = true
                    let boundPort = ports[index]
                    self.lock.notesLocked {
                        self.readyPort = boundPort
                        self.listener = candidate
                    }
                    let callback = self.onReady
                    DispatchQueue.main.async { callback?(boundPort) }
                case .failed, .cancelled:
                    candidate.cancel()
                    self.lock.notesLocked {
                        if self.listener === candidate { self.listener = nil }
                    }
                    if !settled {
                        self.attempt(index: index + 1)
                    }
                default:
                    break
                }
            }
            candidate.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }
            candidate.start(queue: queue)
        } catch {
            attempt(index: index + 1)
        }
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(on: connection, buffer: Data())
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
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
            if let request = AutomationServer.parseRequest(current) {
                self.respond(to: request, on: connection)
            } else if isComplete || current.count > 200_000 {
                connection.cancel()
            } else {
                self.receive(on: connection, buffer: current)
            }
        }
    }

    private func respond(to request: AutomationHTTPRequest, on connection: NWConnection) {
        let response: AutomationHTTPResponse
        if request.method == "GET", request.path == "/survie/session" {
            let snapshot = lock.notesLocked { (payload: payload, endedUntil: endedUntil) }
            let now = Date().timeIntervalSince1970
            if snapshot.endedUntil > now {
                response = Self.json(["ended": true])
            } else if let data = snapshot.payload,
                      let object = try? JSONSerialization.jsonObject(with: data) {
                response = Self.json(object)
            } else {
                response = Self.json(["error": "aucune session"], status: 404, reason: "Not Found")
            }
        } else if request.method == "GET", request.path == "/survie/pairing" {
            let snapshot = lock.notesLocked { (payload: payload, pairing: pairing) }
            if snapshot.payload != nil, let data = snapshot.pairing, !data.isEmpty {
                response = AutomationHTTPResponse(status: 200, reason: "OK", contentType: "application/octet-stream", body: data)
            } else {
                response = Self.json(["error": "aucun appairage"], status: 404, reason: "Not Found")
            }
        } else if request.method == "GET", request.path == "/survie/who" {
            let current = lock.notesLocked { following }
            response = Self.json(["variant": SurvieCoordinator.variantID, "following": current])
        } else {
            response = Self.json(["error": "route inconnue"], status: 404, reason: "Not Found")
        }
        connection.send(content: response.serialized(), completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private static func json(_ object: Any, status: Int = 200, reason: String = "OK") -> AutomationHTTPResponse {
        let body = (try? JSONSerialization.data(withJSONObject: object, options: [])) ?? Data("{}".utf8)
        return AutomationHTTPResponse(status: status, reason: reason, contentType: "application/json; charset=utf-8", body: body)
    }
}

extension NSLock {
    /// Petit verrou synchrone (nom distinct de `withLock` de Foundation, absent
    /// avant iOS 16 ; ne pas rappeler ce verrou dans le corps verrouillé).
    func notesLocked<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}
