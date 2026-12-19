//
//  AndroidTranslationLayerEngine.swift
//  Note's (StikKit) — M6, chemin rapide « Translation layer » du picker (R4c)
//
//  Architecture porte de Husk (docs/RESEARCH-TRANSLATION-LAYER-M6.md) : le code
//  arm64 du jeu tourne nativement dans le processus ; le TL fournit l'environnement
//  Android autour (bionic-on-Darwin, interpréteur DEX + pont JNI, chargeur ELF
//  vers la mémoire exécutable), GLES via ANGLE et Vulkan via MoltenVK — deux
//  dépendances DÉJÀ embarquées dans Note's depuis 2.6.0 (M1).
//
//  Sources C vendorées : Dependencies/HuskTL/ (GPL-2.0-or-later, NOTICE.md).
//  Elles ne sont PAS encore compilées dans la cible : le câblage de build
//  (exceptions PBXFileSystemSynchronizedRootGroup ou cible dédiée) est la
//  prochaine étape, suivie du pont JIT et du lancement (voir
//  docs/PLAN-M6-TRANSLATION-LAYER.md).
//
//  ⚠️ Contrainte one-shot (docs Husk 00-architecture.md, citée dans la recherche) :
//  la région exécutable est accordée UNE fois par le débogueur, puis détachée ;
//  un brk non servi ensuite = SIGTRAP fatal. Le TL doit donc sous-allouer TOUTE
//  sa mémoire exécutable depuis la région 256 Mio unique déjà prouvée sur
//  appareil (aide JIT, 664 ms, rx=0x122c00000 / rw=0x132c00000, detach=OK).
//

import Foundation

enum AndroidTranslationLayerEngine {
    /// Sous-répertoires vendorés dans le repo (vérifiés par la garde CI côté repo).
    static let vendoredDirs = ["translation-layer-next", "translation-layer"]
    /// Licence et origine (NOTICE.md).
    static let vendorLicense = "GPL-2.0-or-later"
    static let vendorOrigin = "https://github.com/Leviidev/Husk"

    /// Étapes d'intégration restantes, dans l'ordre (statuts honnêtes, jamais
    /// de « Done » sans preuve — règle médiateur).
    enum Step: String {
        case sourcesVendored = "sources vendorées + attribution (fait)"
        case buildWiring = "compilation des sources C dans la cible (à câbler)"
        case jitArena = "sous-allocation de la région 256 Mio one-shot (à câbler)"
        case launch = "lancement d'un APK via TL + écran/entrées (à câbler)"
    }
    static let integrationSteps: [Step] = [.sourcesVendored, .buildWiring, .jitArena, .launch]

    /// Message d'état pour un titre Android selon le runtime choisi au picker.
    /// Repli honnête : tant que le TL n'est pas câblé, le Moteur APK reste le
    /// chemin fonctionnel (le disque D7 en attendant l'hébergement R2).
    static func statusMessage(runtimeRaw: String?) -> String {
        let wantsTL = (runtimeRaw ?? "").lowercased().contains("translation")
        if wantsTL {
            return "Translation layer : \(Step.buildWiring.rawValue) — en attendant, ce titre démarre via le Moteur APK."
        }
        return "Moteur APK : \(Step.launch.rawValue)"
    }
}
