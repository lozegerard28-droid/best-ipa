//
//  AutomationEngine.swift
//  Note's (StikKit)
//
//  Moteur iCTRL (2.10.0) — commandes natives exécutées sur l'iPhone via le
//  tunnel RSD de Note's et la bibliothèque idevice :
//  - capture d'écran (service CoreDevice screencaptureservice) ;
//  - applications : lister, lancer, terminer (AppService) ;
//  - processus en cours (AppService) ;
//  - orientation de l'interface (SpringBoard).
//
//  Toutes les méthodes sont synchrones et prévues pour la file série
//  `AutomationEngine.queue` (une commande à la fois). Les gestes (HID) et
//  l'arbre d'accessibilité (remoteAXService) nécessitent un client DTX/RemoteXPC
//  qui n'est pas encore exposé par la bibliothèque : la sonde 2.9.x vérifie
//  seulement leur présence.
//

import Foundation
import idevice
import UIKit

struct AutomationFfiError: LocalizedError {
    let code: Int
    let message: String

    var errorDescription: String? { message }

    static func make(_ pointer: UnsafeMutablePointer<IdeviceFfiError>?, fallback: String) -> AutomationFfiError {
        guard let pointer else {
            return AutomationFfiError(code: -1, message: fallback)
        }
        let detail = pointer.pointee.message.map { String(cString: $0) } ?? fallback
        let code = Int(pointer.pointee.code)
        idevice_error_free(pointer)
        return AutomationFfiError(code: code, message: detail)
    }
}

struct AutomationApp: Codable {
    let bundleID: String
    let name: String
    let version: String
    let path: String
    let isSystem: Bool
}

struct AutomationProcess: Codable {
    let pid: UInt32
    let executable: String
}

final class AutomationEngine {
    static let shared = AutomationEngine()

    let queue = DispatchQueue(label: "com.notes.automation.engine", qos: .userInitiated)

    private init() {}

    // MARK: - Tunnel

    private func tunnelHandles() throws -> (adapter: OpaquePointer, handshake: OpaquePointer) {
        let context = JITEnableContext.shared
        try context.ensureTunnel()
        guard let adapter = context.adapterHandle, let handshake = context.handshakeHandle else {
            throw AutomationFfiError(code: -1, message: "Tunnel RSD incomplet — relance le diagnostic.")
        }
        return (adapter, handshake)
    }

    // MARK: - Capture d'écran

    func screenshotPNG() throws -> Data {
        let handles = try tunnelHandles()
        var remoteServer: OpaquePointer?
        if let error = remote_server_connect_rsd(handles.adapter, handles.handshake, &remoteServer) {
            throw AutomationFfiError.make(error, fallback: "remote_server_connect_rsd")
        }
        guard let remoteServer else {
            throw AutomationFfiError(code: -1, message: "Serveur distant non créé.")
        }
        defer { remote_server_free(remoteServer) }

        var client: ScreenshotClientHandle?
        if let error = screenshot_client_new(remoteServer, &client) {
            throw AutomationFfiError.make(error, fallback: "screenshot_client_new")
        }
        guard let client else {
            throw AutomationFfiError(code: -1, message: "Client capture non créé.")
        }
        defer { screenshot_client_free(client) }

        var buffer: UnsafeMutablePointer<UInt8>?
        var length: UInt = 0
        if let error = screenshot_client_take_screenshot(client, &buffer, &length) {
            throw AutomationFfiError.make(error, fallback: "screenshot_client_take_screenshot")
        }
        guard let buffer, length > 0 else {
            throw AutomationFfiError(code: -1, message: "Capture vide.")
        }
        defer { idevice_data_free(buffer, length) }
        return Data(bytes: buffer, count: Int(length))
    }

    // MARK: - AppService

    private func withAppService<T>(_ work: (OpaquePointer) throws -> T) throws -> T {
        let handles = try tunnelHandles()
        var appService: OpaquePointer?
        if let error = app_service_connect_rsd(handles.adapter, handles.handshake, &appService) {
            throw AutomationFfiError.make(error, fallback: "app_service_connect_rsd")
        }
        guard let appService else {
            throw AutomationFfiError(code: -1, message: "Client AppService non créé.")
        }
        defer { app_service_free(appService) }
        return try work(appService)
    }

    func listProcesses() throws -> [AutomationProcess] {
        try withAppService { appService in
            var processes: UnsafeMutablePointer<ProcessTokenC>?
            var count: UInt = 0
            if let error = app_service_list_processes(appService, &processes, &count) {
                throw AutomationFfiError.make(error, fallback: "app_service_list_processes")
            }
            guard let processes else { return [] }
            defer { app_service_free_process_list(processes, count) }
            var result: [AutomationProcess] = []
            result.reserveCapacity(Int(count))
            for index in 0..<Int(count) {
                let token = processes[index]
                let executable = token.executable_url.map { String(cString: $0) } ?? ""
                result.append(AutomationProcess(pid: token.pid, executable: executable))
            }
            return result
        }
    }

    func listApps() throws -> [AutomationApp] {
        try withAppService { appService in
            var apps: UnsafeMutablePointer<AppListEntryC>?
            var count: UInt = 0
            if let error = app_service_list_apps(appService, 0, 1, 1, 1, 1, &apps, &count) {
                throw AutomationFfiError.make(error, fallback: "app_service_list_apps")
            }
            guard let apps else { return [] }
            defer { app_service_free_app_list(apps, count) }
            var result: [AutomationApp] = []
            result.reserveCapacity(Int(count))
            for index in 0..<Int(count) {
                let entry = apps[index]
                let bundleID = entry.bundle_identifier.map { String(cString: $0) } ?? ""
                guard !bundleID.isEmpty else { continue }
                result.append(AutomationApp(
                    bundleID: bundleID,
                    name: entry.name.map { String(cString: $0) } ?? bundleID,
                    version: entry.version.map { String(cString: $0) } ?? "",
                    path: entry.path.map { String(cString: $0) } ?? "",
                    isSystem: entry.is_first_party != 0
                ))
            }
            return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    func launchApp(bundleID: String, killExisting: Bool) throws -> UInt32 {
        try withAppService { appService in
            var response: UnsafeMutablePointer<LaunchResponseC>?
            let error = app_service_launch_app(appService, bundleID, nil, 0, killExisting ? 1 : 0, 0, nil, &response)
            if let error {
                throw AutomationFfiError.make(error, fallback: "app_service_launch_app")
            }
            guard let response else {
                throw AutomationFfiError(code: -1, message: "Réponse de lancement vide.")
            }
            defer { app_service_free_launch_response(response) }
            return response.pointee.pid
        }
    }

    func terminateApp(pid: UInt32) throws {
        try withAppService { appService in
            var response: UnsafeMutablePointer<SignalResponseC>?
            if let error = app_service_send_signal(appService, pid, 9, &response) {
                throw AutomationFfiError.make(error, fallback: "app_service_send_signal")
            }
            if let response {
                app_service_free_signal_response(response)
            }
        }
    }

    // MARK: - SpringBoard

    func orientation() throws -> UInt8 {
        let handles = try tunnelHandles()
        var client: OpaquePointer?
        if let error = springboard_services_connect_rsd(handles.adapter, handles.handshake, &client) {
            throw AutomationFfiError.make(error, fallback: "springboard_services_connect_rsd")
        }
        guard let client else {
            throw AutomationFfiError(code: -1, message: "Client SpringBoard non créé.")
        }
        defer { springboard_services_free(client) }
        var orientation: UInt8 = 0
        if let error = springboard_services_get_interface_orientation(client, &orientation) {
            throw AutomationFfiError.make(error, fallback: "springboard_services_get_interface_orientation")
        }
        return orientation
    }

    static func orientationLabel(_ value: UInt8) -> String {
        switch value {
        case 1: return "Portrait"
        case 2: return "Portrait inversé"
        case 3: return "Paysage gauche"
        case 4: return "Paysage droite"
        default: return "Valeur \(value)"
        }
    }
}
