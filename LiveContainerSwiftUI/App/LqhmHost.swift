//
//  LqhmHost.swift
//  Note's — sidequest LQHM-X « leurre QHM » (branche sidequest/lqhm-x-host)
//
//  App unique « Quart d’Heure Maths » (bundle fr.lequartheuremaths.app, celui de l'app
//  LQHM de base) = Note's 3.8.1 avec toutes ses extensions et fonctionnalités, à une
//  différence près : son LEURRE est la vraie app Quart d'Heure Maths.
//  - Le leurre de Note's (lancement furtif, « Basculer vers le leurre », code erroné,
//    verrouillage automatique) affiche LqhmDecoyView : l'hôte installe l'invité LQHM
//    (LqhmGuest.ipa, com.anonymousdev-1.lqhm-guest) au premier lancement puis le lance
//    avec le moteur conteneur existant de Note's (LCAppModel.runApp) -> l'app QHM réelle
//    tourne comme invitée de Note's.
//  - Dans QHM, le code secret défini dans Note's, tapé dans la barre de recherche puis
//    validé avec Entrée, appelle LCLqhmSoumettreCode (LCSharedUtils.m) : si le code est
//    bon, Note's est relancée déverrouillée (interface de Note's).
//  - Verrouiller / quitter Note's remet le leurre : au retour au premier plan,
//    l'invité LQHM est relancé automatiquement.
//

import Foundation
import Security
import UIKit

enum LqhmHost {
    static let hostBundleId = "fr.lequartheuremaths.app"
    static let guestFolderName = "com.anonymousdev-1.lqhm-guest.app"
    static let guestIPAName = "LqhmGuest.ipa"

    /// Vrai pendant la préparation du lancement (installation / signature / relance).
    private static var lancementEnCours = false

    static func guestPath() -> String {
        LCPath.bundlePath.appendingPathComponent(guestFolderName).path
    }

    static func guestInstalled() -> Bool {
        FileManager.default.fileExists(atPath: guestPath() + "/LCAppInfo.plist")
    }

    // MARK: Lancement automatique du leurre (app QHM invitée)

    /// Lance le leurre QHM quand le leurre de Note's est affiché (gateState == .decoyNotes).
    /// `echec` n'est appelé que si le lancement n'a pas abouti (message pour l'écran d'attente).
    @MainActor
    static func lancerLeurre(echec: @escaping (String) -> Void) {
        guard NotesSecurityManager.shared.gateState == .decoyNotes else { return }
        guard !lancementEnCours else { return }
        lancementEnCours = true
        preparerCertificatJITLess()
        Task { @MainActor in
            if !guestInstalled() {
                let ok = await installerInvite()
                NSLog("[LQHMHost] installation de l'invité LQHM : %@", ok ? "ok" : "ÉCHEC")
                if !ok {
                    lancementEnCours = false
                    echec("L’app Quart d’Heure Maths (leurre) n’a pas pu être installée.")
                    return
                }
            }
            NSLog("[LQHMHost] lancement du leurre QHM (invité LQHM)")
            let ok = await lancerInvite()
            if !ok {
                lancementEnCours = false
                echec("L’app Quart d’Heure Maths (leurre) n’a pas pu être lancée.")
            }
        }
    }

    /// Lance l'invité LQHM-X par le chemin standard de Note's (LCAppModel.runApp) : signature
    /// si besoin, écriture de « selected » + « selectedContainer », puis
    /// LCSharedUtils.launchToGuestApp relance l'app directement sur l'invité.
    @MainActor
    static func lancerInvite() async -> Bool {
        let p = guestPath()
        guard let info = LCAppInfo(bundlePath: p) else {
            NSLog("[LQHMHost] LCAppInfo de l'invité illisible : %@", p)
            return false
        }
        info.relativeBundlePath = guestFolderName
        let model = LCAppModel(appInfo: info)
        do {
            try await model.runApp(multitask: false)
            return true
        } catch {
            NSLog("[LQHMHost] lancement de l'invité LQHM impossible : %@", String(describing: error))
            return false
        }
    }

    // MARK: Installation de l'invité (premier lancement)

    static func installerInvite() async -> Bool {
        let fm = FileManager()
        let stem = (guestIPAName as NSString).deletingPathExtension
        guard let ipa = Bundle.main.url(forResource: stem, withExtension: "ipa") else {
            NSLog("[LQHMHost] %@ absent du bundle hôte", guestIPAName)
            return false
        }
        let payload = fm.temporaryDirectory.appendingPathComponent("Payload")
        try? fm.removeItem(at: payload)
        let progress = Progress.discreteProgress(totalUnitCount: 100)
        let rc = extract(ipa.path, fm.temporaryDirectory.path, progress)
        guard rc == 0 else {
            NSLog("[LQHMHost] extraction de l'IPA invité : code %d", rc)
            return false
        }
        guard let appName = ((try? fm.contentsOfDirectory(atPath: payload.path)) ?? []).first(where: { $0.hasSuffix(".app") }) else {
            NSLog("[LQHMHost] Payload sans .app")
            return false
        }
        try? fm.createDirectory(at: LCPath.bundlePath, withIntermediateDirectories: true)
        let dest = URL(fileURLWithPath: guestPath())
        try? fm.removeItem(at: dest)
        do {
            try fm.moveItem(at: payload.appendingPathComponent(appName), to: dest)
        } catch {
            NSLog("[LQHMHost] déplacement de l'invité : %@", String(describing: error))
            return false
        }
        try? fm.removeItem(at: payload)
        guard let info = LCAppInfo(bundlePath: dest.path) else {
            NSLog("[LQHMHost] LCAppInfo de l'invité illisible")
            return false
        }
        info.relativeBundlePath = guestFolderName
        info.installationDate = Date.now
        info.spoofSDKVersion = true
        await withCheckedContinuation { (suite: CheckedContinuation<Void, Never>) in
            info.patchExecAndSignIfNeed(completionHandler: { success, error in
                if !success { NSLog("[LQHMHost] signature de l'invité : %@", String(describing: error)) }
                suite.resume()
            }, progressHandler: { _ in }, forceSign: false)
        }
        return guestInstalled()
    }

    // MARK: Certificat JITLess (iOS 26+ : Note's signe ses invités avec le certificat SideStore)

    /// Comme « Importer le certificat depuis SideStore » des réglages de Note's, en automatique :
    /// lit le certificat de signature (+ son mot de passe) dans le trousseau SideStore.
    static func preparerCertificatJITLess() {
        if LCSharedUtils.certificatePassword() != nil { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: "signingCertificate",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecAttrService as String: "com.kdt.livecontainer",
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else {
            NSLog("[LQHMHost] certificat SideStore introuvable dans le trousseau")
            return
        }
        let passwordQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: "signingCertificatePassword",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecAttrService as String: "com.kdt.livecontainer",
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny
        ]
        var passwordItem: CFTypeRef?
        var password = ""
        if SecItemCopyMatching(passwordQuery as CFDictionary, &passwordItem) == errSecSuccess,
           let pwdData = passwordItem as? Data,
           let pwd = String(data: pwdData, encoding: .utf8) {
            password = pwd
        }
        LCSharedUtils.storeCertificate(data: data, password: password)
        UserDefaults.standard.set(LCSharedUtils.appGroupID(), forKey: "LCAppGroupID")
        NSLog("[LQHMHost] certificat SideStore importé (JITLess) : %@", LCSharedUtils.certificatePassword() != nil ? "ok" : "ÉCHEC")
    }
}
