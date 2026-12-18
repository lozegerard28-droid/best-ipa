//
//  NotificationName+StikDebug.swift
//  StikDebug
//

import Foundation

extension Notification.Name {
    static let pairingFileImported = Notification.Name("PairingFileImported")
    static let pairingFileImportFailed = Notification.Name("PairingFileImportFailed")
    static let intentJSScriptReady = Notification.Name("intentJSScriptReady")
    static let locationTunnelConnected = Notification.Name("LocationTunnelConnected")
}
