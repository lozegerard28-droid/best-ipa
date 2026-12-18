//
//  PairingFileStore.swift
//  StikDebug / Note's
//

import Foundation
import UIKit
import UniformTypeIdentifiers

enum PairingFileError: LocalizedError {
    case empty
    case tooLarge
    case notPairingFile
    case missingFields
    case sideStoreNotFound
    case sideStoreHasNoUsableFile(String?)
    case sideStoreUnavailable

    var errorDescription: String? {
        switch self {
        case .empty:
            return "Le fichier est vide."
        case .tooLarge:
            return "Le fichier est trop volumineux pour un fichier d'appairage (1 Mo max)."
        case .notPairingFile:
            return "Ce fichier n'est pas un fichier d'appairage valide (plist illisible)."
        case .missingFields:
            return "Ce fichier n'est pas un fichier d'appairage valide (champs d'appairage absents)."
        case .sideStoreNotFound:
            return "Aucun fichier d'appairage trouvé dans le SideStore intégré. Exporte le pairing depuis SideStore, puis utilise « Importer un fichier d'appairage » (ou ouvre le fichier avec Note's)."
        case .sideStoreHasNoUsableFile(let detail):
            if let detail, !detail.isEmpty {
                return "Le fichier d'appairage de SideStore est refusé : \(detail)"
            }
            return "Le fichier d'appairage de SideStore est refusé."
        case .sideStoreUnavailable:
            return "SideStore n'est pas installé ou ne peut pas être ouvert."
        }
    }
}

struct PairingFileSummary: Equatable {
    let hasLockdown: Bool
    let hasRemotePairing: Bool
    let udid: String?

    var kindLabel: String {
        switch (hasLockdown, hasRemotePairing) {
        case (true, true): return "lockdown + RPPairing"
        case (true, false): return "lockdown"
        case (false, true): return "RPPairing"
        default: return "inconnu"
        }
    }
}

enum PairingImportOutcome {
    case imported(PairingFileSummary)
    /// The hand-off link to SideStore was opened; its answer arrives as an incoming URL.
    case waitingForSideStore
}

enum PairingFileStore {
    static let fileName = "pairingFile.plist"
    static let maxFileSize = 1 << 20
    static let supportedExtensions: Set<String> = ["mobiledevicepairing", "mobiledevicepair", "plist", "xml"]
    /// Identifier declared in Info.plist (UTExportedTypeDeclarations).
    static let exportedTypeIdentifier = "com.anonymousdev-1.note-s.mobiledevicepairing"

    /// UTIs offered to the Files picker. `.data` is the final fallback so files
    /// exported by SideStore or other signers with an unknown UTI stay selectable.
    static let supportedContentTypes: [UTType] = {
        var types: [UTType] = []
        func add(_ type: UTType?) {
            guard let type, !types.contains(where: { $0.identifier == type.identifier }) else { return }
            types.append(type)
        }
        add(UTType(filenameExtension: "mobiledevicepairing", conformingTo: .data))
        add(UTType(filenameExtension: "mobiledevicepair", conformingTo: .data))
        add(UTType(filenameExtension: "plist", conformingTo: .propertyList))
        add(.propertyList)
        add(.xml)
        add(.data)
        return types
    }()

    private static let legacyFileName = "rp_pairing_file.plist"
    private static let legacySideStoreFileNames = [
        "PairingFile_Lockdown.plist",
        "ALTPairingFile.mobiledevicepairing",
        "ALTPairingFile.plist",
        "PairingFile_RemoteRP.plist",
        "pairingFile.plist"
    ]

    static var url: URL {
        URL.documentsDirectory15.appendingPathComponent(fileName)
    }

    /// URL scheme Note's uses for callbacks (prefer `notes` over `livecontainer`).
    static var callbackScheme: String {
        if let types = Bundle.main.infoDictionary?["CFBundleURLTypes"] as? [[String: Any]] {
            let schemes = types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
                .filter { !$0.isEmpty }
            if let notes = schemes.first(where: { $0.lowercased().hasPrefix("notes") }) {
                return notes
            }
            if let other = schemes.first(where: { !$0.lowercased().hasPrefix("livecontainer") }) {
                return other
            }
            if let first = schemes.first { return first }
        }
        return "notes"
    }

    /// Asks an installed SideStore to send its active pairing file back to
    /// `notes://pairingFile?data=…` (SideStore URLHandler host "pairing").
    static var sideStoreRequestURL: URL? {
        var components = URLComponents()
        components.scheme = "sidestore"
        components.host = "pairing"
        components.queryItems = [URLQueryItem(name: "urlname", value: callbackScheme)]
        return components.url
    }

    @discardableResult
    static func prepareURL(fileManager: FileManager = .default) -> URL {
        let destination = url
        if !fileManager.fileExists(atPath: destination.path),
           fileManager.fileExists(atPath: legacyDocumentsURL.path) {
            try? fileManager.moveItem(at: legacyDocumentsURL, to: destination)
        }
        if fileManager.fileExists(atPath: destination.path) {
            removeLegacyCopies(fileManager: fileManager)
        }
        return destination
    }

    // MARK: - Validation

    /// Parses and checks a pairing plist without writing anything. Accepts
    /// classic lockdown records (HostID, certificates/keys…) and RPPairing
    /// records (private_key, public_key, identifier), including merged files.
    @discardableResult
    static func validate(data: Data) throws -> PairingFileSummary {
        guard !data.isEmpty else { throw PairingFileError.empty }
        guard data.count <= maxFileSize else { throw PairingFileError.tooLarge }

        let root: Any
        do {
            root = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        } catch {
            throw PairingFileError.notPairingFile
        }
        guard let dict = root as? [String: Any] else {
            throw PairingFileError.notPairingFile
        }

        func hasValues(_ keys: [String]) -> Bool {
            keys.allSatisfy { key in
                guard let value = dict[key] else { return false }
                if let data = value as? Data { return !data.isEmpty }
                if let string = value as? String {
                    return !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }
                if let array = value as? [Any] { return !array.isEmpty }
                if let nested = value as? [String: Any] { return !nested.isEmpty }
                return false
            }
        }

        let hasRemote = hasValues(["private_key", "public_key", "identifier"])
        let hasLockdown = hasValues([
            "HostID", "HostCertificate", "RootCertificate",
            "DeviceCertificate", "HostPrivateKey", "RootPrivateKey"
        ])
        guard hasRemote || hasLockdown else {
            throw PairingFileError.missingFields
        }

        let udid = (dict["UDID"] as? String) ?? (dict["UniqueDeviceID"] as? String)
        return PairingFileSummary(hasLockdown: hasLockdown, hasRemotePairing: hasRemote, udid: udid)
    }

    // MARK: - Writing

    /// Validates `data`, then atomically replaces the stored pairing file.
    @discardableResult
    static func importData(_ data: Data, fileManager: FileManager = .default) throws -> PairingFileSummary {
        let summary = try validate(data: data)
        try writeAtomically(data, to: url, fileManager: fileManager)
        removeLegacyCopies(fileManager: fileManager)
        NotificationCenter.default.post(name: .pairingFileImported, object: summary)
        return summary
    }

    @discardableResult
    static func replace(with sourceURL: URL, fileManager: FileManager = .default) throws -> PairingFileSummary {
        let destination = url
        if sourceURL.standardizedFileURL == destination.standardizedFileURL {
            guard let data = try? Data(contentsOf: sourceURL) else {
                throw CocoaError(.fileReadNoSuchFile)
            }
            let summary = try validate(data: data)
            removeLegacyCopies(fileManager: fileManager)
            return summary
        }
        let data = try readLimitedData(at: sourceURL, fileManager: fileManager)
        return try importData(data, fileManager: fileManager)
    }

    @discardableResult
    static func importFromPicker(_ sourceURL: URL, fileManager: FileManager = .default) throws -> PairingFileSummary {
        let accessing = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        guard fileManager.fileExists(atPath: sourceURL.path) else {
            throw CocoaError(.fileNoSuchFile)
        }

        let data = try readLimitedData(at: sourceURL, fileManager: fileManager)
        return try importData(data, fileManager: fileManager)
    }

    // MARK: - SideStore

    /// Known pairing files inside the built-in SideStore (its home is
    /// Documents/SideStore inside Note's container), ordered by active protocol.
    static func sideStorePairingURLs(fileManager: FileManager = .default) -> [URL] {
        var roots: [URL] = []
        if let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask).last {
            roots.append(docs.appendingPathComponent("SideStore", isDirectory: true))
            roots.append(docs.appendingPathComponent("LiveContainer/SideStore", isDirectory: true))
        }
        for groupID in ["group.com.SideStore.SideStore", "group.com.rileytestut.AltStore"] {
            if let group = fileManager.containerURL(forSecurityApplicationGroupIdentifier: groupID) {
                roots.append(group.appendingPathComponent("LiveContainer/SideStore", isDirectory: true))
            }
        }
        var seen = Set<String>()
        var result: [URL] = []

        for root in roots {
            let documents = root.appendingPathComponent("Documents", isDirectory: true)
            let prefsURL = root.appendingPathComponent("Library/Preferences/com.SideStore.SideStore.plist")
            let preferRemote = sideStorePrefersRemotePairing(at: prefsURL)
            var names = legacySideStoreFileNames
            if preferRemote {
                names = ["PairingFile_RemoteRP.plist", "PairingFile_Lockdown.plist"]
                    + legacySideStoreFileNames
            }
            for name in names {
                let candidate = documents.appendingPathComponent(name)
                let key = candidate.standardizedFileURL.path
                guard seen.insert(key).inserted,
                      fileManager.fileExists(atPath: candidate.path) else { continue }
                result.append(candidate)
            }
        }
        return result
    }

    private static func sideStorePrefersRemotePairing(at url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url),
              let root = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let plist = root as? [String: Any]
        else { return false }
        for key in ["activePairingProtocol", "preferredPairingProtocol"] {
            guard let value = plist[key] as? String else { continue }
            let lower = value.lowercased()
            if lower.contains("remote") || lower.contains("rp") { return true }
            if lower.contains("lockdown") { return false }
        }
        return false
    }

    /// Imports the pairing file kept by the SideStore built into Note's.
    @discardableResult
    static func importFromSideStore(fileManager: FileManager = .default) throws -> PairingFileSummary {
        let candidates = sideStorePairingURLs(fileManager: fileManager)
        guard !candidates.isEmpty else { throw PairingFileError.sideStoreNotFound }

        var lastError: Error?
        for candidate in candidates {
            do {
                let data = try readLimitedData(at: candidate, fileManager: fileManager)
                let summary = try importData(data, fileManager: fileManager)
                LogManager.shared.addInfoLog("Pairing SideStore importé (\(candidate.lastPathComponent), \(summary.kindLabel)).")
                return summary
            } catch {
                lastError = error
            }
        }
        throw PairingFileError.sideStoreHasNoUsableFile(lastError?.localizedDescription)
    }

    // MARK: - Incoming URLs ("Ouvrir dans" / SideStore callback)

    /// Handles pairing URLs before any IPA/APK import:
    /// - `notes://pairingFile?data=<base64 plist>` sent back by SideStore
    /// - a pairing file opened from Files / SideStore ("Ouvrir dans Note's")
    /// Returns true when the URL was a pairing import (success or refusal).
    @discardableResult
    static func handleIncomingURL(_ url: URL, fileManager: FileManager = .default) -> Bool {
        if url.isFileURL {
            guard isPairingCandidate(url) else { return false }
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try readLimitedData(at: url, fileManager: fileManager)
                let summary = try importData(data, fileManager: fileManager)
                LogManager.shared.addInfoLog("Fichier d'appairage ouvert dans Note's (\(summary.kindLabel)).")
            } catch {
                postFailure("Import du pairing impossible : \(error.localizedDescription)")
            }
            return true
        }

        guard url.host?.lowercased() == "pairingfile" else { return false }
        let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let raw = queryItems.first(where: { $0.name.lowercased() == "data" })?.value ?? ""
        guard let data = decodeBase64(raw) else {
            postFailure("Le fichier d'appairage envoyé par SideStore est illisible (base64 invalide).")
            return true
        }
        do {
            let summary = try importData(data, fileManager: fileManager)
            LogManager.shared.addInfoLog("Fichier d'appairage reçu de SideStore (\(summary.kindLabel)).")
        } catch {
            postFailure("Pairing SideStore refusé : \(error.localizedDescription)")
        }
        return true
    }

    static func isPairingCandidate(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let ext = url.pathExtension.lowercased()
        if supportedExtensions.contains(ext) { return true }
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attrs[.size] as? NSNumber)?.intValue,
              size > 0, size <= maxFileSize else { return false }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return false }
        return (try? validate(data: data)) != nil
    }

    private static func decodeBase64(_ raw: String) -> Data? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "+")
        if let decoded = Data(base64Encoded: value, options: .ignoreUnknownCharacters) {
            return decoded
        }
        value = value
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = value.count % 4
        if remainder > 0 { value += String(repeating: "=", count: 4 - remainder) }
        return Data(base64Encoded: value, options: .ignoreUnknownCharacters)
    }

    private static func postFailure(_ message: String) {
        LogManager.shared.addErrorLog(message)
        NotificationCenter.default.post(name: .pairingFileImportFailed, object: message)
    }

    // MARK: - Removal

    static func remove(fileManager: FileManager = .default) throws {
        let destination = url
        removeLegacyCopies(fileManager: fileManager)
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
    }

    // MARK: - Low-level file helpers

    private static var directoryURL: URL {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Pairing", isDirectory: true)
    }

    private static var legacyURLs: [URL] {
        [
            legacyDocumentsURL,
            directoryURL.appendingPathComponent(legacyFileName),
            directoryURL.appendingPathComponent(fileName)
        ]
    }

    private static var legacyDocumentsURL: URL {
        URL.documentsDirectory15.appendingPathComponent(legacyFileName)
    }

    private static func readLimitedData(at url: URL, fileManager: FileManager) throws -> Data {
        guard fileManager.fileExists(atPath: url.path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        if let attrs = try? fileManager.attributesOfItem(atPath: url.path),
           let size = (attrs[.size] as? NSNumber)?.intValue {
            if size == 0 { throw PairingFileError.empty }
            if size > maxFileSize { throw PairingFileError.tooLarge }
        }
        return try Data(contentsOf: url)
    }

    private static func writeAtomically(_ data: Data, to destination: URL, fileManager: FileManager) throws {
        var isDirectory: ObjCBool = false
        let parent = destination.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: parent.path, isDirectory: &isDirectory) {
            try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
        }
        let temporary = parent.appendingPathComponent(UUID().uuidString + ".tmp")
        try? fileManager.removeItem(at: temporary)
        defer { try? fileManager.removeItem(at: temporary) }
        try data.write(to: temporary, options: .atomic)
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)

        if fileManager.fileExists(atPath: destination.path) {
            _ = try fileManager.replaceItemAt(destination, withItemAt: temporary, options: .usingNewMetadataOnly)
        } else {
            try fileManager.moveItem(at: temporary, to: destination)
        }
    }

    private static func removeLegacyCopies(fileManager: FileManager) {
        for legacyURL in legacyURLs where fileManager.fileExists(atPath: legacyURL.path) {
            try? fileManager.removeItem(at: legacyURL)
        }
    }
}

/// UI-facing pairing import actions shared by Réglages › Outils and the
/// on-device pairing screen.
enum PairingImportAction {
    static func importFromPicker(_ url: URL) -> Result<PairingFileSummary, Error> {
        do {
            let summary = try PairingFileStore.importFromPicker(url)
            LogManager.shared.addInfoLog("Fichier d'appairage importé (\(summary.kindLabel)).")
            return .success(summary)
        } catch {
            return .failure(error)
        }
    }

    /// Reads the built-in SideStore's pairing file. When none is found, asks an
    /// installed SideStore to hand its active pairing over via `sidestore://pairing`.
    static func importFromSideStore(completion: @escaping (Result<PairingImportOutcome, Error>) -> Void) {
        do {
            let summary = try PairingFileStore.importFromSideStore()
            completion(.success(.imported(summary)))
        } catch {
            if case PairingFileError.sideStoreNotFound = error,
               let requestURL = PairingFileStore.sideStoreRequestURL,
               UIApplication.shared.canOpenURL(requestURL) {
                UIApplication.shared.open(requestURL, options: [:]) { opened in
                    DispatchQueue.main.async {
                        if opened {
                            completion(.success(.waitingForSideStore))
                        } else {
                            completion(.failure(PairingFileError.sideStoreUnavailable))
                        }
                    }
                }
            } else {
                completion(.failure(error))
            }
        }
    }
}
