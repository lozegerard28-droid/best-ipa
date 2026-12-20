//
//  RemoteAutomationProbe.swift
//  Note's (StikKit)
//
//  Sonde « Contrôle à distance (iCTRL) » — 2.9.0.
//  Vérifie sur l'appareil que les services natifs CoreDevice nécessaires au
//  contrôle à distance sont exposés par le RemoteServiceDiscovery (RSD) via
//  le tunnel de Note's, et que la capture d'écran DVT, AppService et
//  SpringBoard répondent.
//
//  Ce n'est PAS encore le moteur de contrôle : c'est la sonde de diagnostic
//  qui précède le client DTX (remoteAXService), le HID universel
//  (universalhidservice), le presse-papiers et le serveur JSON-RPC local
//  (port 8200). Noms de services vérifiés dans les références : Pinky
//  (docs/notes/ios.md, internal/driver/ios/rax.go, hid.go, screenshot.go).
//

import Foundation
import UIKit
import idevice

final class RemoteAutomationProbe: ObservableObject {
    struct Check: Identifiable {
        let id = UUID()
        let title: String
        let detail: String
        let ok: Bool
    }

    @Published var isRunning = false
    @Published var checks: [Check] = []
    @Published var summary: String = ""
    @Published var lastRun: Date?

    static let shared = RemoteAutomationProbe()

    /// Texte complet du diagnostic (résumé + chaque contrôle), prêt à copier
    /// ou exporter.
    var diagnosticText: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        var text = "Note's — diagnostic du socle natif\n"
        text += "Date : \(formatter.string(from: lastRun ?? Date())) · iOS \(UIDevice.current.systemVersion)\n\n"
        if !summary.isEmpty { text += summary + "\n\n" }
        for check in checks {
            text += "[\(check.ok ? "OK" : "ÉCHEC")] \(check.title) : \(check.detail)\n"
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Services natifs (RSD / CoreDevice) requis par le moteur iCTRL de Note's.
    static let requiredServices: [(name: String, label: String)] = [
        ("com.apple.accessibility.axAuditDaemon.remoteAXService", "Arbre d'accessibilité (lecture de l'écran)"),
        ("com.apple.coredevice.hid.universalhidservice", "Touchers et glissements (HID universel)"),
        ("com.apple.coredevice.screencaptureservice", "Capture d'écran (CoreDevice)"),
        ("com.apple.coredevice.pasteboardservice", "Presse-papiers (coller du texte)"),
        ("com.apple.coredevice.displayservice", "Affichage (orientation, écran)"),
        ("com.apple.coredevice.appservice", "Apps (lancement, arrêt, processus)"),
    ]

    private let queue = DispatchQueue(label: "com.notes.automation.probe", qos: .userInitiated)

    func run() {
        guard !isRunning else { return }
        isRunning = true
        summary = ""
        queue.async { [weak self] in
            let result = Self.performProbe()
            DispatchQueue.main.async {
                guard let self else { return }
                self.checks = result.checks
                self.summary = result.summary
                self.lastRun = Date()
                self.isRunning = false
            }
        }
    }

    // MARK: - Sonde

    private static func ffiError(_ pointer: UnsafeMutablePointer<IdeviceFfiError>?, _ fallback: String) -> NSError {
        guard let pointer else {
            return NSError(domain: "Notes", code: -1, userInfo: [NSLocalizedDescriptionKey: fallback])
        }
        let detail = pointer.pointee.message.map { String(cString: $0) } ?? fallback
        let code = Int(pointer.pointee.code)
        idevice_error_free(pointer)
        return NSError(domain: "Notes", code: code, userInfo: [NSLocalizedDescriptionKey: detail])
    }

    private static func performProbe() -> (checks: [Check], summary: String) {
        var checks: [Check] = []
        let context = JITEnableContext.shared

        do {
            try context.ensureTunnel()
        } catch {
            checks.append(Check(
                title: "Tunnel RSD",
                detail: "Échec : \(error.localizedDescription)",
                ok: false
            ))
            return (checks, "Tunnel indisponible — active le fichier d'appairage et la boucle locale (LocalDevVPN), puis relance le diagnostic.")
        }

        guard let adapter = context.adapterHandle, let handshake = context.handshakeHandle else {
            checks.append(Check(title: "Tunnel RSD", detail: "Handles du tunnel absents.", ok: false))
            return (checks, "Tunnel incomplet — relance le diagnostic.")
        }

        checks.append(Check(title: "Tunnel RSD", detail: "Connecté.", ok: true))

        var uuidPointer: UnsafeMutablePointer<CChar>?
        if let error = rsd_get_uuid(handshake, &uuidPointer) {
            let nsError = ffiError(error, "rsd_get_uuid")
            checks.append(Check(title: "Session RSD", detail: nsError.localizedDescription, ok: false))
        } else {
            var uuidText = "?"
            if let uuidPointer {
                uuidText = String(cString: uuidPointer)
                rsd_free_string(uuidPointer)
            }
            checks.append(Check(title: "Session RSD", detail: "UUID \(uuidText)", ok: true))
        }

        for service in requiredServices {
            var available = false
            if let error = rsd_service_available(handshake, service.name, &available) {
                let nsError = ffiError(error, "rsd_service_available")
                checks.append(Check(title: service.label, detail: "Erreur : \(nsError.localizedDescription)", ok: false))
            } else {
                checks.append(Check(
                    title: service.label,
                    detail: available ? "Service présent (\(service.name))" : "Service absent (\(service.name))",
                    ok: available
                ))
            }
        }

        // Capture d'écran réelle (DVT / CoreDevice) : prouve le chemin écran.
        do {
            var remoteServer: OpaquePointer?
            if let error = remote_server_connect_rsd(adapter, handshake, &remoteServer) {
                throw ffiError(error, "remote_server_connect_rsd")
            }
            guard let remoteServer else {
                throw NSError(domain: "Notes", code: -1, userInfo: [NSLocalizedDescriptionKey: "Serveur distant non créé."])
            }
            defer { remote_server_free(remoteServer) }

            var client: ScreenshotClientHandle?
            if let error = screenshot_client_new(remoteServer, &client) {
                throw ffiError(error, "screenshot_client_new")
            }
            guard let client else {
                throw NSError(domain: "Notes", code: -1, userInfo: [NSLocalizedDescriptionKey: "Client capture non créé."])
            }
            defer { screenshot_client_free(client) }

            var buffer: UnsafeMutablePointer<UInt8>?
            var length: UInt = 0
            if let error = screenshot_client_take_screenshot(client, &buffer, &length) {
                throw ffiError(error, "screenshot_client_take_screenshot")
            }
            guard let buffer, length > 0 else {
                throw NSError(domain: "Notes", code: -1, userInfo: [NSLocalizedDescriptionKey: "Capture vide."])
            }
            defer { idevice_data_free(buffer, length) }
            let data = Data(bytes: buffer, count: Int(length))
            if let image = UIImage(data: data) {
                checks.append(Check(
                    title: "Capture d'écran",
                    detail: "OK — \(Int(image.size.width))×\(Int(image.size.height)) pt, \(data.count) octets.",
                    ok: true
                ))
            } else {
                checks.append(Check(title: "Capture d'écran", detail: "Données reçues (\(data.count) o) mais illisibles.", ok: false))
            }
        } catch {
            checks.append(Check(title: "Capture d'écran", detail: "Échec : \(error.localizedDescription)", ok: false))
        }

        // AppService : nombre de processus vus par le service des apps.
        do {
            var appService: OpaquePointer?
            if let error = app_service_connect_rsd(adapter, handshake, &appService) {
                throw ffiError(error, "app_service_connect_rsd")
            }
            guard let appService else {
                throw NSError(domain: "Notes", code: -1, userInfo: [NSLocalizedDescriptionKey: "Client AppService non créé."])
            }
            defer { app_service_free(appService) }

            var processes: UnsafeMutablePointer<ProcessTokenC>?
            var count: UInt = 0
            if let error = app_service_list_processes(appService, &processes, &count) {
                throw ffiError(error, "app_service_list_processes")
            }
            if let processes {
                app_service_free_process_list(processes, count)
            }
            checks.append(Check(title: "Apps (AppService)", detail: "\(count) processus listés", ok: true))
        } catch {
            checks.append(Check(title: "Apps (AppService)", detail: "Échec : \(error.localizedDescription)", ok: false))
        }

        // Orientation SpringBoard.
        do {
            var client: OpaquePointer?
            if let error = springboard_services_connect_rsd(adapter, handshake, &client) {
                throw ffiError(error, "springboard_services_connect_rsd")
            }
            guard let client else {
                throw NSError(domain: "Notes", code: -1, userInfo: [NSLocalizedDescriptionKey: "Client SpringBoard non créé."])
            }
            defer { springboard_services_free(client) }

            var orientation: UInt8 = 0
            if let error = springboard_services_get_interface_orientation(client, &orientation) {
                throw ffiError(error, "springboard_services_get_interface_orientation")
            }
            checks.append(Check(title: "Orientation (SpringBoard)", detail: Self.orientationLabel(orientation), ok: true))
        } catch {
            checks.append(Check(title: "Orientation (SpringBoard)", detail: "Échec : \(error.localizedDescription)", ok: false))
        }

        let okCount = checks.filter { $0.ok }.count
        let nativeReady = requiredServices.allSatisfy { service in
            checks.contains { $0.title == service.label && $0.ok }
        }
        let verdict: String
        if nativeReady {
            verdict = "Socle natif prêt : \(okCount)/\(checks.count) contrôles OK — le client DTX (remoteAXService) et le HID universel peuvent être branchés (2.10.0)."
        } else {
            verdict = "\(okCount)/\(checks.count) contrôles OK — certains services natifs manquent (lignes rouges) : envoie-moi cette liste."
        }
        return (checks, verdict)
    }

    private static func orientationLabel(_ value: UInt8) -> String {
        switch value {
        case 1: return "Portrait (1)"
        case 2: return "Portrait inversé (2)"
        case 3: return "Paysage gauche (3)"
        case 4: return "Paysage droite (4)"
        default: return "Valeur \(value)"
        }
    }
}
