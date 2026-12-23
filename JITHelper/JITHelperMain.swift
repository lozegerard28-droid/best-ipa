//
//  JITHelperMain.swift
//  JITHelper (Note's)
//
//  Aide JIT : processus séparé (extension cachée, jamais affichée) qui attache
//  le débogueur à Note's, sert le protocole JIT26 (universal.js : brk #0x69,
//  brk #0xf00d x16=1 → région RX 256 Mio + pages préparées, x16=0 → D), puis
//  se détache. Note's garde sa région et fait son auto-test sans débogueur.
//
//  Architecture identique à HuskJITHelper (Leviidev/Husk) et StikJIT
//  (StikDebug/StikJIT, INTEGRATION.md) : « Built-in StikJIT uses two processes
//  because a process that attaches a debugger to itself deadlocks. » Le
//  serveur de débogage est ici dans un autre processus ; le processus cible
//  (Note's) peut donc être arrêté/repris pendant le protocole brk.
//
//  Séquence débogueur = JITSession.swift + ScriptRunner.swift de StikJIT :
//  1. tunnel RSD (pairing + 10.7.0.1:port) → remote server → debug proxy
//  2. 2 ACK, QStartNoAckMode, puis plus d'ACK
//  3. JSContext : get_pid, send_command, prepare_memory_region, log
//  4. évaluation du script (universal.js) jusqu'au détachement (D)
//

import Darwin
import Foundation
import JavaScriptCore
import idevice

struct JITHelperRequest: Codable {
    let pid: Int32
    let script: String
    let pairingData: Data
    let host: String
    let port: UInt16
    let hostname: String
}

struct JITHelperResponse: Codable {
    let ok: Bool
    let message: String
    let attachResponse: String?
    let detachResponse: String?
    let scriptTrace: String?
}

/// NSExtensionPrincipalClass (Info.plist). La requête arrive en JSON (Data)
/// dans le premier NSExtensionItem ; la réponse repart en JSON quand le script
/// a détaché le débogueur (ou en cas d'erreur).
@objc(JITHelperHandler)
final class JITHelperHandler: NSObject, NSExtensionRequestHandling {
    static let requestKey = "notes.jit.request"
    static let responseKey = "notes.jit.response"
    /// Une seule requête à la fois : le débogueur reste attaché pendant tout le script.
    private static let queue = DispatchQueue(label: "notes.jit.helper")

    func beginRequest(with context: NSExtensionContext) {
        let info = (context.inputItems.first as? NSExtensionItem)?.userInfo
        let data = info?[Self.requestKey] as? Data
        Self.queue.async {
            let response: JITHelperResponse
            if let data, let request = try? JSONDecoder().decode(JITHelperRequest.self, from: data) {
                response = JITHelperRunner.run(request)
            } else {
                response = JITHelperResponse(ok: false,
                                             message: "Requête d'aide JIT illisible.",
                                             attachResponse: nil,
                                             detachResponse: nil,
                                             scriptTrace: nil)
            }
            let item = NSExtensionItem()
            item.userInfo = [Self.responseKey: (try? JSONEncoder().encode(response)) ?? Data()]
            context.completeRequest(returningItems: [item], completionHandler: nil)
        }
    }
}

private final class JITHelperRunner {
    private let request: JITHelperRequest
    private let lock = NSLock()
    private var debugProxy: OpaquePointer?
    private var trace: [String] = []
    private var attachResponse: String?
    private var detachResponse: String?
    private var executionError: String?
    private var jsContext: JSContext?

    private static let pageSize: UInt64 = 16_384
    /// `$M<16 chiffres hex>,1:69#<cksum 2 hex>` = 26 octets (3.8.0 : adresses
    /// 64 bits ; 9 chiffres tronquaient toute adresse ≥ 64 Gio, ex. la région
    /// JIT choisie par l'app à 0x7015000000 → pages bénies au mauvais endroit).
    private static let pageCommandLength = 26
    private static let commandsPerBatch = 128

    private init(request: JITHelperRequest) {
        self.request = request
    }

    static func run(_ request: JITHelperRequest) -> JITHelperResponse {
        JITHelperRunner(request: request).runSession()
    }

    // MARK: - Journal

    private func record(_ line: String) {
        let collapsed = line.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if !collapsed.isEmpty {
            lock.lock()
            trace.append(String(collapsed.prefix(160)))
            lock.unlock()
        }
        NSLog("[notes-jit-helper] %@", line)
    }

    private func setErrorIfNeeded(_ message: String) {
        lock.lock()
        if executionError == nil { executionError = message }
        lock.unlock()
    }

    private func traceSummary() -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard !trace.isEmpty else { return nil }
        return String(trace.suffix(8).joined(separator: " | ").prefix(480))
    }

    private func response(ok: Bool, message: String) -> JITHelperResponse {
        lock.lock()
        let attach = attachResponse
        let detach = detachResponse
        lock.unlock()
        return JITHelperResponse(ok: ok, message: message,
                                 attachResponse: attach, detachResponse: detach,
                                 scriptTrace: traceSummary())
    }

    private func fail(_ message: String) -> JITHelperResponse {
        record("ERREUR: \(message)")
        return response(ok: false, message: message)
    }

    // MARK: - Erreurs FFI

    private static func errorText(_ ffiError: UnsafeMutablePointer<IdeviceFfiError>) -> String {
        let code = ffiError.pointee.code
        let sub = ffiError.pointee.sub_code
        if let message = ffiError.pointee.message {
            return "error code \(code) (\(sub)), msg \(String(cString: message))"
        }
        return "error code \(code) (\(sub))"
    }

    private func consume(_ ffiError: UnsafeMutablePointer<IdeviceFfiError>?, _ fallback: String) -> String? {
        guard let ffiError else { return nil }
        let detail = Self.errorText(ffiError)
        idevice_error_free(ffiError)
        return "\(fallback): \(detail)"
    }

    // MARK: - Session

    private func runSession() -> JITHelperResponse {
        guard request.pid > 0 else { return fail("PID cible invalide.") }
        guard !request.pairingData.isEmpty else { return fail("Fichier d'appairage absent de la requête.") }
        guard !request.script.isEmpty else { return fail("Script JIT absent de la requête.") }

        // Fichier d'appairage reçu en données (octets plist, XML ou binaire) :
        // décodé directement par idevice, sans fichier temporaire dans le
        // bac à sable de l'extension.
        var pairing: OpaquePointer?
        let pairingError: UnsafeMutablePointer<IdeviceFfiError>? = request.pairingData.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return nil }
            return rp_pairing_file_from_bytes(base, UInt(raw.count), &pairing)
        }
        if let message = consume(pairingError, "lecture du fichier d'appairage") {
            return fail(message)
        }
        guard let pairing else { return fail("Fichier d'appairage illisible.") }
        defer { rp_pairing_file_free(pairing) }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = request.port.bigEndian
        guard request.host.withCString({ inet_pton(AF_INET, $0, &address.sin_addr) }) == 1 else {
            return fail("Adresse de l'appareil invalide : \(request.host)")
        }

        var adapter: OpaquePointer?
        var handshake: OpaquePointer?
        let tunnelError: UnsafeMutablePointer<IdeviceFfiError>? = request.hostname.withCString { hostname in
            withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                    tunnel_create_rppairing(socketAddress,
                                            socklen_t(MemoryLayout<sockaddr_in>.stride),
                                            hostname, pairing, nil, nil,
                                            &adapter, &handshake)
                }
            }
        }
        defer {
            if let handshake { rsd_handshake_free(handshake) }
            if let adapter { adapter_free(adapter) }
        }
        if let message = consume(tunnelError, "tunnel RSD (\(request.host):\(request.port)) — vérifie le VPN LocalDevVPN Note's") {
            return fail(message)
        }
        guard let adapter, let handshake else {
            return fail("Tunnel RSD créé sans handles valides.")
        }

        var remoteServer: OpaquePointer?
        if let message = consume(remote_server_connect_rsd(adapter, handshake, &remoteServer),
                                 "connexion remote server") {
            return fail(message)
        }
        defer { if let remoteServer { remote_server_free(remoteServer) } }

        var proxy: OpaquePointer?
        if let message = consume(debug_proxy_connect_rsd(adapter, handshake, &proxy),
                                 "connexion debug proxy") {
            return fail(message)
        }
        defer { if let proxy { debug_proxy_free(proxy) } }
        guard let proxy else { return fail("Debug proxy indisponible.") }
        debugProxy = proxy
        record("debug proxy connecté (pid cible \(request.pid))")

        if let message = consume(debug_proxy_send_ack(proxy), "ack 1") { return fail(message) }
        if let message = consume(debug_proxy_send_ack(proxy), "ack 2") { return fail(message) }
        let (_, handshakeReply) = rawSend("QStartNoAckMode")
        if let handshakeReply { record("QStartNoAckMode: \(handshakeReply)") }
        debug_proxy_set_ack_mode(proxy, 0)

        runScript(proxy: proxy)

        lock.lock()
        let error = executionError
        lock.unlock()
        if let error {
            return response(ok: false, message: error)
        }
        return response(ok: true, message: "Script terminé : région accordée et débogueur détaché.")
    }

    // MARK: - Commandes debugserver

    /// Envoie une commande brute ; retourne (réponse, erreur lisible).
    private func rawSend(_ command: String) -> (String?, String?) {
        guard let proxy = debugProxy else { return (nil, "debug proxy indisponible") }
        guard let handle = command.withCString({ debugserver_command_new($0, nil, 0) }) else {
            return (nil, "commande debugserver non allouée : \(command)")
        }
        defer { debugserver_command_free(handle) }
        var response: UnsafeMutablePointer<CChar>?
        let ffiError = debug_proxy_send_command(proxy, handle, &response)
        if let message = consume(ffiError, "commande \(command)") {
            if let response { idevice_string_free(response) }
            return (nil, message)
        }
        guard let response else { return ("", nil) }
        defer { idevice_string_free(response) }
        return (String(cString: response), nil)
    }

    /// send_command du script : conserve les réponses vAttach / D pour le diagnostic.
    private func sendCommand(_ command: String) -> String? {
        let (response, error) = rawSend(command)
        if command.hasPrefix("vAttach;") {
            lock.lock()
            attachResponse = response ?? error ?? ""
            lock.unlock()
        } else if command == "D" {
            lock.lock()
            detachResponse = response ?? error ?? ""
            lock.unlock()
        }
        if let error {
            setErrorIfNeeded(error)
            // Lève une exception JS : universal.js s'arrête au lieu de boucler
            // sur un debugserver en erreur.
            raiseJS(error)
            return nil
        }
        return response
    }

    /// Interrompt le script JS en cours (même mécanisme que StikJIT :
    /// context.exception posé depuis le bloc natif = exception levée au retour).
    private func raiseJS(_ message: String) {
        guard let context = jsContext else { return }
        context.exception = JSValue(object: message, in: context)
    }

    // MARK: - Script (JSContext)

    private func runScript(proxy: OpaquePointer) {
        guard let context = JSContext() else {
            setErrorIfNeeded("JSContext indisponible.")
            return
        }
        jsContext = context
        context.exceptionHandler = { [weak self] _, value in
            let detail = value?.toString() ?? "exception JavaScript inconnue"
            self?.record("exception: \(detail)")
            self?.setErrorIfNeeded("script : \(detail)")
        }
        let targetPID = request.pid
        let getPid: @convention(block) () -> Int = { Int(targetPID) }
        let logBlock: @convention(block) (String) -> Void = { [weak self] line in
            self?.record(line)
        }
        let send: @convention(block) (String?) -> String = { [weak self] command in
            guard let self, let command else { return "" }
            return self.sendCommand(command) ?? ""
        }
        let prepare: @convention(block) (UInt64, UInt64) -> String = { [weak self] address, length in
            guard let self else { return "" }
            return self.prepareMemoryRegion(address: address, length: length) ?? ""
        }
        context.setObject(getPid, forKeyedSubscript: "get_pid" as NSString)
        context.setObject(send, forKeyedSubscript: "send_command" as NSString)
        context.setObject(prepare, forKeyedSubscript: "prepare_memory_region" as NSString)
        context.setObject(logBlock, forKeyedSubscript: "log" as NSString)

        record("script lancé (pid cible \(targetPID))")
        context.evaluateScript(request.script)
    }

    // MARK: - Pages JIT (prepare_memory_region)

    /// Écrit 0x69 dans chaque page de 16 Kio de la région via le débogueur
    /// (paquets `$M<addr>,1:69#cksum`), 128 par lot — identique à StikKit /
    /// StikJIT (ScriptRunner.prepareMemoryRegion).
    private func prepareMemoryRegion(address: UInt64, length: UInt64) -> String? {
        guard let proxy = debugProxy else { return nil }
        guard length > 0 else { return "OK" }
        let pageCount = Int((length - 1) / Self.pageSize + 1)
        let buffer = Self.makeBlessCommands(startAddress: address, pageCount: pageCount)
        var index = 0
        while index < pageCount {
            let count = min(Self.commandsPerBatch, pageCount - index)
            let byteOffset = index * Self.pageCommandLength
            let byteCount = count * Self.pageCommandLength
            let sendError: UnsafeMutablePointer<IdeviceFfiError>? = buffer.withUnsafeBytes { rawBuffer in
                let base = rawBuffer.bindMemory(to: UInt8.self).baseAddress!
                return debug_proxy_send_raw(proxy, base.advanced(by: byteOffset), UInt(byteCount))
            }
            if let message = consume(sendError, "écriture des pages JIT") {
                setErrorIfNeeded(message)
                raiseJS(message)
                return nil
            }
            for _ in 0..<count {
                var response: UnsafeMutablePointer<CChar>?
                let readError = debug_proxy_read_response(proxy, &response)
                if let response { idevice_string_free(response) }
                if let message = consume(readError, "réponse des pages JIT") {
                    setErrorIfNeeded(message)
                    raiseJS(message)
                    return nil
                }
            }
            index += count
        }
        record("pages préparées : \(pageCount) × 16 Kio à 0x\(String(address, radix: 16))")
        return "OK"
    }

    private static func makeBlessCommands(startAddress: UInt64, pageCount: Int) -> [UInt8] {
        var buffer = [UInt8](repeating: 0, count: pageCount * pageCommandLength)
        var currentAddress = startAddress
        for page in 0..<pageCount {
            let start = page * pageCommandLength
            buffer[start] = UInt8(ascii: "$")
            buffer[start + 1] = UInt8(ascii: "M")
            writeHexAddress(currentAddress, into: &buffer, at: start + 2)
            buffer[start + 18] = UInt8(ascii: ",")
            buffer[start + 19] = UInt8(ascii: "1")
            buffer[start + 20] = UInt8(ascii: ":")
            buffer[start + 21] = UInt8(ascii: "6")
            buffer[start + 22] = UInt8(ascii: "9")
            buffer[start + 23] = UInt8(ascii: "#")
            writeChecksum(into: &buffer, at: start + 1)
            currentAddress &+= pageSize
        }
        return buffer
    }

    /// 16 chiffres hexadécimaux (adresse 64 bits, format gdb-remote).
    private static func writeHexAddress(_ address: UInt64, into buffer: inout [UInt8], at index: Int) {
        for nibble in 0..<16 {
            let shift = UInt64((15 - nibble) * 4)
            let value = UInt8((address >> shift) & 0xf)
            buffer[index + nibble] = hexDigit(value)
        }
    }

    /// Somme de contrôle entre '$' (exclu) et '#' (exclu), écrite après '#'.
    private static func writeChecksum(into buffer: inout [UInt8], at startIndex: Int) {
        var checksum: UInt8 = 0
        var index = startIndex
        while buffer[index] != UInt8(ascii: "#") {
            checksum &+= buffer[index]
            index += 1
        }
        buffer[index + 1] = hexDigit((checksum & 0xf0) >> 4)
        buffer[index + 2] = hexDigit(checksum & 0x0f)
    }

    private static func hexDigit(_ value: UInt8) -> UInt8 {
        value < 10 ? value + UInt8(ascii: "0") : value - 10 + UInt8(ascii: "a")
    }
}
