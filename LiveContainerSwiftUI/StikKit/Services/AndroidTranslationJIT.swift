//
//  AndroidTranslationJIT.swift
//  Note's (StikKit)
//
//  Région JIT du translation layer (256 Mio) : prépare la mémoire exécutable
//  partagée avec le runtime natif de Husk 3.4 pendant une session de l'aide
//  JIT (universal.js), puis détache le débogueur. Les symboles husk_ios_jit_*
//  sont portés par libqemu-aarch64-softmmu.dylib, chargée en RTLD_GLOBAL pour
//  que le runtime natif les retrouve (dlsym RTLD_DEFAULT) et partage la même
//  région. Le moteur APK (invité QEMU) n'existe plus dans Note's : la
//  bibliothèque n'est conservée que pour ces symboles JIT et ANGLE/MoltenVK
//  pour le rendu du translation layer.
//
//  Marqueur CI : notes.android.translation.jit
//

import Darwin
import Foundation

enum AndroidTranslationJIT {
    static let logMarker = "notes.android.translation.jit"
    private static let bytes = 256 * 1024 * 1024

    struct Outcome {
        let ok: Bool
        let message: String
    }

    private typealias InstallTrapHandler = @convention(c) () -> Void
    private typealias JitPrewarm = @convention(c) (Int) -> Bool
    private typealias JitDetach = @convention(c) () -> Void

    private static let lock = NSLock()
    private static var ready = false
    /// Vrai si la région a déjà été demandée dans cette vie de processus : la
    /// bibliothèque Husk ne répond plus après un premier essai
    /// (husk_prewarm_done), même en cas d'échec — un redémarrage est requis.
    private static var oneShotUsed = false
    private static var symbolsLoaded = false
    private static var installTrap: InstallTrapHandler?
    private static var prewarm: JitPrewarm?
    private static var detach: JitDetach?

    /// Charge libANGLE + libqemu (RTLD_GLOBAL) et résout les symboles JIT.
    private static func loadSymbolsIfNeeded() -> String? {
        lock.lock()
        defer { lock.unlock() }
        if symbolsLoaded { return nil }
        let frameworks = Bundle.main.bundlePath + "/Frameworks"
        let fm = FileManager.default
        let anglePath = frameworks + "/libANGLE-shared.dylib"
        if fm.fileExists(atPath: anglePath) {
            _ = dlopen(anglePath, RTLD_NOW | RTLD_GLOBAL)
        }
        let qemuPath = frameworks + "/libqemu-aarch64-softmmu.dylib"
        guard fm.fileExists(atPath: qemuPath) else {
            return "libqemu-aarch64-softmmu.dylib introuvable dans Note's."
        }
        guard let handle = dlopen(qemuPath, RTLD_NOW | RTLD_GLOBAL) else {
            let raw = dlerror()
            return "chargement de la bibliothèque JIT impossible : " + (raw != nil ? String(cString: raw!) : "dlopen refusé")
        }
        guard let trapPtr = dlsym(handle, "husk_ios_jit_install_trap_handler"),
              let prewarmPtr = dlsym(handle, "husk_ios_jit_prewarm"),
              let detachPtr = dlsym(handle, "husk_ios_jit_detach") else {
            return "symboles JIT husk_ios_jit_* absents de la bibliothèque."
        }
        installTrap = unsafeBitCast(trapPtr, to: InstallTrapHandler.self)
        prewarm = unsafeBitCast(prewarmPtr, to: JitPrewarm.self)
        detach = unsafeBitCast(detachPtr, to: JitDetach.self)
        symbolsLoaded = true
        return nil
    }

    /// Prépare la région JIT (256 Mio) pendant la session de l'aide JIT.
    /// Appeler hors du fil principal.
    static func activate() -> Outcome {
        lock.lock()
        if ready {
            lock.unlock()
            return Outcome(ok: true, message: "région JIT déjà prête (256 Mio)")
        }
        if oneShotUsed {
            lock.unlock()
            return Outcome(ok: false, message: "région JIT déjà demandée dans cette session sans succès — redémarre Note's puis réessaie.")
        }
        lock.unlock()

        if let loadError = loadSymbolsIfNeeded() {
            LogManager.shared.addErrorLog("Translation layer (\(logMarker)) : \(loadError)")
            return Outcome(ok: false, message: loadError)
        }
        guard let trap = installTrap, let warm = prewarm, let release = detach else {
            return Outcome(ok: false, message: "symboles JIT husk_ios_jit_* absents de la bibliothèque.")
        }
        let outcome = JITExecution.runTranslationPrewarm(
            installTrapGuard: { trap() },
            prewarm: { requested in
                // 3.8.0 : d'abord la région que l'app choisit elle-même (deux vues adjacentes,
                // alias RW à +256 Mio → adrp), bénie par le débogueur sur l'adresse de l'app.
                // Sinon repli sur la région allouée par le débogueur (_M), cernée de trop
                // près sur iOS 27 (journal 3.7.0 : alias RW à 448 Gio, « too far for adrp »).
                if SelfJIT.prepareTranslationRegion(bytes: requested) {
                    LogManager.shared.addInfoLog("Translation layer (\(logMarker)) : région JIT choisie par l'app prête — \(SelfJIT.translationRegionSummary()), auto-test première + dernière page OK.")
                    return true
                }
                LogManager.shared.addInfoLog("Translation layer (\(logMarker)) : région JIT choisie par l'app indisponible (\(SelfJIT.translationRegionStatus())) — repli sur la région du débogueur (_M).")
                trap()
                return warm(requested)
            },
            detach: { release() },
            bytes: bytes)
        lock.lock()
        if outcome.ok {
            ready = true
            oneShotUsed = true
        } else if outcome.prewarmed {
            oneShotUsed = true
        }
        lock.unlock()
        return Outcome(ok: outcome.ok, message: outcome.message)
    }
}
