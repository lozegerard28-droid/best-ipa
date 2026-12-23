//
//  RetourLqhm.swift
//  Note's — sidequest LQHM-X (branche sidequest/lqhm-x, jamais sur la source)
//
//  Accroche de retour ONE-SHOT vers la dérivée LQHM (schéma lqhm://).
//  Cycle : LQHM ouvre `livecontainer://open?ret=lqhm%3A%2F%2F` (cible unique : Note's variante 1).
//  Ici, l'URL arme `pendingReturnApp = "lqhm"`. Quand Note's passe en arrière-plan
//  (l'utilisateur quitte Note's ou verrouille l'iPhone), le retour est tenté
//  aussitôt (lqhm://) ; si iOS le refuse depuis l'arrière-plan, il est retenté au
//  prochain retour au premier plan (déverrouillage, réouverture de Note's). Dès
//  qu'une ouverture réussit, le drapeau est effacé : Note's redevient 100 % normale
//  jusqu'à la prochaine saisie du code secret dans LQHM. Jamais persistant.
//

import Foundation
import UIKit

final class RetourLqhm {
    static let shared = RetourLqhm()
    /// Seul schéma autorisé (jamais d'autre app que LQHM).
    static let schemasAutorises: Set<String> = ["lqhm"]
    private static let cleEnAttente = "LQHMRetourEnAttente"
    private static let cleRetourDu = "LQHMRetourDu"

    private let defaults = UserDefaults.standard
    private var ouvertureEnCours = false
    private var essaisAuPremierPlan = 0

    private init() {
        if pendingReturnApp == nil { defaults.removeObject(forKey: Self.cleRetourDu) }
    }

    /// Schéma de l'app à rouvrir, armé par l'URL ; nil = rien en attente (Note's normale).
    private(set) var pendingReturnApp: String? {
        get { defaults.string(forKey: Self.cleEnAttente) }
        set {
            if let nouveau = newValue { defaults.set(nouveau, forKey: Self.cleEnAttente) }
            else { defaults.removeObject(forKey: Self.cleEnAttente) }
        }
    }

    /// Vrai quand Note's a été quittée ou verrouillée depuis l'armement : le retour est dû.
    private var retourDu: Bool {
        get { defaults.bool(forKey: Self.cleRetourDu) }
        set { defaults.set(newValue, forKey: Self.cleRetourDu) }
    }

    /// URL `…://open?ret=lqhm%3A%2F%2F` (reçue sur le schéma de la Note's installée) : arme un retour one-shot vers LQHM.
    /// Retourne true si l'URL a été reconnue (elle est alors consommée).
    @discardableResult
    func traiterURL(_ url: URL) -> Bool {
        let host = url.host?.lowercased()
        guard host == "open",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let ret = items.first(where: { $0.name.lowercased() == "ret" })?.value,
              let brut = ret.removingPercentEncoding,
              let cible = URL(string: brut)?.scheme?.lowercased(),
              Self.schemasAutorises.contains(cible) else { return false }
        pendingReturnApp = cible
        retourDu = false
        essaisAuPremierPlan = 0
        LogManager.shared.addInfoLog("LQHM-X : pendingReturnApp=\(cible) armé (retour one-shot).")
        return true
    }

    /// Note's passe en arrière-plan : l'utilisateur quitte Note's ou verrouille l'iPhone.
    func appEnArrierePlan() {
        guard pendingReturnApp != nil else { return }
        retourDu = true
        essaisAuPremierPlan = 0
        LogManager.shared.addInfoLog("LQHM-X : Note's quittée ou iPhone verrouillé — retour en attente vers \(pendingReturnApp ?? "?").")
        tenterRetour(auPremierPlan: false)
    }

    /// Note's revient au premier plan (déverrouillage, réouverture) : si un retour est dû, on le fait.
    func appAuPremierPlan() {
        guard pendingReturnApp != nil, retourDu else { return }
        tenterRetour(auPremierPlan: true)
    }

    private func tenterRetour(auPremierPlan: Bool) {
        guard !ouvertureEnCours, let cible = pendingReturnApp, let url = URL(string: cible + "://") else { return }
        if auPremierPlan {
            essaisAuPremierPlan += 1
            if essaisAuPremierPlan > 2 {
                // LQHM-X n'est plus là (désinstallée ?) : on abandonne pour que Note's reste normale.
                LogManager.shared.addInfoLog("LQHM-X : retour vers \(cible) impossible (\(essaisAuPremierPlan - 1) essais) — drapeau effacé.")
                effacer()
                return
            }
        }
        ouvertureEnCours = true
        LogManager.shared.addInfoLog("LQHM-X : ouverture de \(cible):// (retour \(auPremierPlan ? "au premier plan" : "depuis l'arrière-plan")).")
        UIApplication.shared.open(url, options: [:]) { [weak self] succes in
            DispatchQueue.main.async {
                guard let self else { return }
                self.ouvertureEnCours = false
                if succes {
                    LogManager.shared.addInfoLog("LQHM-X : retour vers \(cible) effectué — Note's redevient normale (one-shot).")
                    self.effacer()
                }
            }
        }
    }

    private func effacer() {
        pendingReturnApp = nil
        retourDu = false
        essaisAuPremierPlan = 0
    }
}
