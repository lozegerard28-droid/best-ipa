//
//  LqhmHost.swift
//  Note's — sidequest LQHM-X « Note's intégré » (branche sidequest/lqhm-x-host)
//
//  UNE seule app, « Quart d’Heure Maths » (bundle fr.lequartheuremaths.app, celui de l'app
//  LQHM de base) : l'hôte Note's
//  + l'invité LQHM-X (QuartHeureMaths-X, bundle com.anonymousdev-1.lqhm-guest) embarqué dans
//  le bundle (LqhmGuest.ipa) et installé au premier lancement.
//  - Mode « qhm » (défaut) : au démarrage l'hôte lance l'invité -> l'app s'ouvre sur LQHM.
//  - Dans LQHM, « Mt8 » + Entrée appelle la fonction hôte LCLqhmReturnToHost (LCSharedUtils.m) :
//    mode « notes », invité désélectionné, relance de l'hôte -> interface de Note's, même app.
//  - Depuis l'interface de Note's, verrouiller l'iPhone ou quitter l'app remet le mode « qhm » ;
//    au retour au premier plan (ou au lancement suivant) l'invité LQHM est relancé (accueil
//    LQHM). One-shot : Note's reste utilisable, rien n'est persistant.
//

import Foundation
import Security
import UIKit

enum LqhmHost {
    static let hostBundleId = "fr.lequartheuremaths.app"
    static let guestFolderName = "com.anonymousdev-1.lqhm-guest.app"
    static let guestIPAName = "LqhmGuest.ipa"
    static let modeKey = "LQHMHostMode"   // « qhm » (défaut) ou « notes »

    /// Vrai quand l'utilisateur vient de quitter l'interface de Note's : l'invité LQHM doit
    /// être relancé au retour au premier plan (iOS interdit une relance depuis l'arrière-plan).
    private static var retourLqhmDu = false

    // MARK: Mode

    static var mode: String {
        get { UserDefaults.standard.string(forKey: modeKey) ?? "qhm" }
        set {
            UserDefaults.standard.set(newValue, forKey: modeKey)
            UserDefaults.standard.synchronize()
        }
    }

    static func guestPath() -> String {
        LCPath.bundlePath.appendingPathComponent(guestFolderName).path
    }

    static func guestInstalled() -> Bool {
        FileManager.default.fileExists(atPath: guestPath() + "/LCAppInfo.plist")
    }

    // MARK: Démarrage (AppDelegate.didFinishLaunchingWithOptions)

    /// Mode « qhm » : prépare le certificat JITLess au besoin, installe l'invité au premier
    /// lancement, puis lance LQHM. Mode « notes » : rien à faire, Note's s'affiche.
    static func demarrer() {
        guard mode == "qhm" else { return }
        preparerCertificatJITLess()
        Task { @MainActor in
            if !guestInstalled() {
                let ok = await installerInvite()
                NSLog("[LQHMHost] installation de l'invité LQHM : %@", ok ? "ok" : "ÉCHEC")
                if !ok { return }
            }
            lancerInvite()
        }
    }

    /// Lance l'invité LQHM-X par le chemin standard de Note's (LCAppModel.runApp) : signature
    /// si besoin, écriture de « selected » + « selectedContainer », puis
    /// LCSharedUtils.launchToGuestApp relance l'app directement sur l'invité.
    @MainActor
    static func lancerInvite() {
        let p = guestPath()
        guard let info = LCAppInfo(bundlePath: p) else {
            NSLog("[LQHMHost] LCAppInfo de l'invité illisible : %@", p)
            return
        }
        info.relativeBundlePath = guestFolderName
        let model = LCAppModel(appInfo: info)
        Task { @MainActor in
            do {
                try await model.runApp(multitask: false)
            } catch {
                NSLog("[LQHMHost] lancement de l'invité LQHM impossible : %@", String(describing: error))
            }
        }
    }

    // MARK: Arrière-plan / premier plan (depuis l'interface de Note's)

    /// Interface de Note's affichée : l'utilisateur quitte l'app ou verrouille l'iPhone ->
    /// retour à LQHM (one-shot, le drapeau est posé dès l'arrière-plan).
    static func applicationDidEnterBackground() {
        if mode == "notes" {
            mode = "qhm"
            retourLqhmDu = true
        }
    }

    /// Retour au premier plan : iOS n'autorise pas la relance depuis l'arrière-plan, c'est
    /// donc ici qu'on relance l'invité LQHM (accueil LQHM).
    static func applicationWillEnterForeground() {
        guard retourLqhmDu, mode == "qhm" else { return }
        retourLqhmDu = false
        demarrer()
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
