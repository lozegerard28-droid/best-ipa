//
//  JITServeForHost.swift
//  LiveContainerSwiftUI (StikKit)
//
//  Serveur JIT headless exécuté dans le processus LiveProcess (helper) —
//  architecture Husk/StikJIT (docs/RESEARCH-JIT-REFERENCE-ARCHITECTURES.md) :
//  « un processus ne peut pas se déboguer lui-même de façon synchrone »
//  (mediateur.md P23 ; StikJIT INTEGRATION.md ; Husk PR #37). Ce processus
//  séparé attache le débogueur au PID de Note's et sert les brk #0xf00d du
//  protocole JIT26 pendant que Note's — figé pendant la préparation, ce qui
//  est attendu — réclame sa région RX, exécute son auto-test et détache.
//
//  Transport : la requête arrive dans l'environnement du helper
//  (JIT_SERVE_REQUEST_JSON, exporté par LiveProcess/main.m depuis
//  l'userInfo de l'extension) : hostPID, targetIP, remotePairingPort,
//  pairingDataB64 (contenu du fichier d'appairage), scriptDataB64
//  (universal.js depuis le bundle de l'hôte), scriptName.
//

import Darwin
import Foundation
import JavaScriptCore
import idevice

@objc(JITServeHost)
public final class JITServeForHost: NSObject {
    /// Point d'entrée appelé par le trampoline ObjC (JITServeHostEntry).
    @objc public static func serveFromEnvironment() {
        let env = ProcessInfo.processInfo.environment
        guard let raw = env["JIT_SERVE_REQUEST_JSON"],
              let data = raw.data(using: .utf8),
              let request = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let hostPID = request["hostPID"] as? Int, hostPID > 0 else {
            NSLog("[JITServeForHost] requête absente ou invalide (JIT_SERVE_REQUEST_JSON)")
            return
        }
        let scriptName = request["scriptName"] as? String ?? "universal.js"
        var attachConfirmed = false
        var detachConfirmed = false
        var step = "démarrage"

        func note(_ line: String) {
            NSLog("[JITServeForHost] %@ | %@", step, line)
        }

        note("helper JIT pour pid \(hostPID), script \(scriptName)")
        step = "configuration"

        // 1. Valeurs device identiques à celles de l'hôte (passées dans la requête) :
        //    le conteneur de l'extension est distinct de celui de l'app.
        if let ip = request["targetIP"] as? String, !ip.isEmpty {
            UserDefaults.standard.set(ip, forKey: "TunnelDeviceIP")
        }
        if let port = request["remotePairingPort"] as? String, !port.isEmpty {
            UserDefaults.standard.set(port, forKey: "TunnelRemotePairingPort")
        }
        // 2. Fichier d'appairage : les données arrivent en base64 dans la requête et
        //    sont validées + installées au chemin standard (PairingFileStore).
        if let b64 = request["pairingDataB64"] as? String,
           let pairingData = Data(base64Encoded: b64), !pairingData.isEmpty {
            do {
                _ = try PairingFileStore.importData(pairingData)
                note("fichier d'appairage installé dans le conteneur du helper")
            } catch {
                note("ERREUR appairage : \(error.localizedDescription)")
                return
            }
        } else {
            note("pas de données d'appairage dans la requête — utilise le fichier existant")
        }

        // 3. Script JIT : données brutes passées par l'hôte (aucun accès bundle requis).
        guard let scriptB64 = request["scriptDataB64"] as? String,
              let scriptData = Data(base64Encoded: scriptB64), !scriptData.isEmpty,
              let scriptSource = String(data: scriptData, encoding: .utf8) else {
            note("ERREUR : script JIT manquant dans la requête")
            return
        }

        step = "attach+service"
        let configuration = DeviceConnectionContext.Configuration()
        do {
            let callback: DebugAppCallback = { pid, debugProxy, _, semaphore in
                defer { semaphore.signal() }
                note("attaché au pid \(pid) — service du protocole JIT26 (brk #0xf00d)")
                let context = JSContext()
                let trace = JITResponseTrace.shared
                trace.reset()

                let getPid: @convention(block) () -> Int32 = { pid }
                let sendCommand: @convention(block) (String) -> String = { command in
                    let response = handleJSContextSendDebugCommand(context, command, debugProxy) ?? ""
                    if command.hasPrefix("vAttach;") {
                        trace.recordAttach(response)
                        attachConfirmed = JITEnableContext.isConfirmedDebugAttach(response)
                        note("vAttach confirmé=\(attachConfirmed ? "oui" : "non") : \(response.prefix(48))")
                    } else if command == "D" {
                        trace.recordDetach(response)
                        if response == "OK" { detachConfirmed = true }
                    }
                    return response
                }
                let prepareRegion: @convention(block) (UInt64, UInt64) -> String = { start, size in
                    handleJITPageWrite(context, start, size, debugProxy) ?? ""
                }
                let hasTXM: @convention(block) () -> Bool = { ProcessInfo.processInfo.hasTXM }
                let log: @convention(block) (String) -> Void = { line in
                    note("script: \(line)")
                }

                context?.setObject(getPid, forKeyedSubscript: "get_pid" as NSString)
                context?.setObject(sendCommand, forKeyedSubscript: "send_command" as NSString)
                context?.setObject(prepareRegion, forKeyedSubscript: "prepare_memory_region" as NSString)
                context?.setObject(hasTXM, forKeyedSubscript: "hasTXM" as NSString)
                context?.setObject(log, forKeyedSubscript: "log" as NSString)

                note("évaluation du script (boucle de service jusqu'au détachement)…")
                _ = context?.evaluateScript(scriptSource)
                note("script terminé — attach=\(attachConfirmed ? "oui" : "non"), detach=\(detachConfirmed ? "oui" : "non")")
                return detachConfirmed
            }
            try JITEnableContext.shared.debugApp(withPID: Int32(hostPID),
                                                 configuration: configuration,
                                                 logger: nil,
                                                 jsCallback: callback)
            step = "terminé"
            note("session close proprement")
        } catch {
            note("ERREUR session : \(error.localizedDescription)")
        }
    }
}
