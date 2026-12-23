//
//  SelfJIT.swift
//  Note's (StikKit)
//
//  Vérité terrain du JIT pour le processus Note's lui-même (mediateur.md §8(d)) :
//  - CS_DEBUGGED : même critère que LCBootstrap.m (checkJITEnabled) →
//    csops(getpid(), 0, &flags) et drapeau 0x10000000.
//  - Sonde fonctionnelle (hors TXM uniquement) : mappe une page RW, écrit un
//    mini code arm64 (mov w0, #42 ; ret), la passe en RX et l'exécute.
//
//  ATTENTION TXM (iOS 26+, iPhone A15/M2 et plus ; tous les appareils sauf
//  iPad8,11/8,12 sur iOS 27) : une page anonyme rendue exécutable par mmap /
//  mprotect n'est PAS exécutable — y sauter tue l'app (SIGKILL, CODESIGNING
//  « Invalid Page »). Sur TXM, seule une région préparée par le débogueur
//  (protocole brk #0xf00d, script universal.js) peut exécuter du code.
//
//  Substrat self-JIT TXM (M2) : SelfJITMemory.c + SelfJITBrk.S allouent une
//  région RX unique (256 Mio) via brk #0xf00d, créent l'alias RW (vm_remap) et
//  prouvent l'exécution par un auto-test (code généré → retour 42). Le verdict
//  « JIT prouvé » de JITExecution repose sur cet auto-test sur TXM, et sur la
//  sonde ci-dessous hors TXM.
//
//  StikKit vit dans le framework LiveContainerSwiftUI : csops (libSystem) est
//  appelé directement (pas de dépendance au symbole de la cible principale).
//

import Darwin
import Foundation

@_silgen_name("csops")
private func stikCsops(_ pid: Int32, _ ops: UInt32, _ useraddr: UnsafeMutableRawPointer, _ usersize: Int) -> Int32

/// Déclaré dans <libkern/OSCacheControl.h>, absent du module Darwin en Swift.
@_silgen_name("sys_icache_invalidate")
private func stikIcacheInvalidate(_ start: UnsafeMutableRawPointer, _ len: Int)

enum SelfJIT {
    /// CS_DEBUGGED (LiveContainer/utils.h).
    static let csDebuggedFlag: UInt32 = 0x10000000

    /// nil si csops échoue (drapeau illisible), sinon CS_DEBUGGED est-il posé ?
    static func readDebuggedFlag() -> Bool? {
        var flags: UInt32 = 0
        let result = stikCsops(getpid(), 0, &flags, MemoryLayout<UInt32>.size)
        guard result == 0 else { return nil }
        return (flags & csDebuggedFlag) != 0
    }

    /// Polle le drapeau : 10 essais × 300 ms par défaut (comme la boucle de
    /// LCBootstrap, l.344-347). Retourne la dernière valeur lue.
    static func pollDebuggedFlag(timeout: TimeInterval = 3.0, interval: TimeInterval = 0.3) -> Bool? {
        let deadline = Date().addingTimeInterval(timeout)
        var value = readDebuggedFlag()
        while value != true && Date() < deadline {
            Thread.sleep(forTimeInterval: interval)
            value = readDebuggedFlag()
        }
        return value
    }

    /// Sonde fonctionnelle : true = code exécuté (retour 42), false = échec réel
    /// (mprotect refusé), nil = non testable.
    ///
    /// TXM : renvoie nil sans rien exécuter — l'exécution d'une page anonyme
    /// non préparée par le débogueur y provoque un SIGKILL (crash constaté à
    /// l'activation sur iOS 27). Ne jamais retirer cette garde.
    static func probeExecutableMemory() -> Bool? {
        guard !ProcessInfo.processInfo.hasTXM else { return nil }
        let size = Int(getpagesize())
        let flags = MAP_PRIVATE | MAP_ANON
        guard let page = mmap(nil, size, PROT_READ | PROT_WRITE, flags, -1, 0),
              Int(bitPattern: page) != -1 else {
            return nil
        }
        defer { _ = munmap(page, size) }

        // mov w0, #42 ; ret (arm64 little-endian)
        let code: [UInt32] = [0x52800540, 0xD65F03C0]
        code.withUnsafeBytes { raw in
            if let base = raw.baseAddress {
                _ = memcpy(page, base, raw.count)
            }
        }
        guard mprotect(page, size, PROT_READ | PROT_EXEC) == 0 else { return false }
        stikIcacheInvalidate(page, size)
        let function = unsafeBitCast(page, to: (@convention(c) () -> Int32).self)
        return function() == 42
    }
}

// MARK: - Substrat self-JIT TXM (brk #0xf00d) — SelfJITMemory.c / SelfJITBrk.S

@_silgen_name("stik_jit_claim_and_detach")
private func stikJITClaimAndDetach(_ bytes: Int,
                                   _ outRX: UnsafeMutablePointer<UInt64>,
                                   _ outRW: UnsafeMutablePointer<UInt64>,
                                   _ outMillis: UnsafeMutablePointer<Double>) -> Int32
@_silgen_name("stik_jit_is_ready")
private func stikJITIsReady() -> Int32
@_silgen_name("stik_jit_rx")
private func stikJITRX() -> UInt64
@_silgen_name("stik_jit_rw")
private func stikJITRW() -> UInt64
@_silgen_name("stik_jit_size")
private func stikJITSize() -> UInt64
@_silgen_name("stik_jit_last_status")
private func stikJITLastStatus() -> UnsafePointer<CChar>?
@_silgen_name("stik_jit_legacy_roundtrip")
private func stikJITLegacyRoundtrip() -> Int32
@_silgen_name("stik_jit_probe_serviced")
private func stikJITProbeServiced() -> Int32
@_silgen_name("notes_tl_jit_prepare")
private func notesTLJITPrepare(_ bytes: Int) -> Int32
@_silgen_name("notes_tl_jit_rx")
private func notesTLJITRX() -> UnsafeMutableRawPointer?
@_silgen_name("notes_tl_jit_rw")
private func notesTLJITRW() -> UnsafeMutableRawPointer?
@_silgen_name("notes_tl_jit_size")
private func notesTLJITSize() -> Int
@_silgen_name("notes_tl_jit_status")
private func notesTLJITStatus() -> UnsafePointer<CChar>?

extension SelfJIT {
    /// Taille de la région RX demandée : 256 Mio = taille du tampon de
    /// traduction (tb-size=256 Mio) ; une seule allocation par vie de
    /// processus (règle « one-shot » du protocole brk #0xf00d).
    static let substrateBytes = 256 * 1024 * 1024

    struct SubstrateOutcome {
        /// Vrai si la région RX est prête ET si l'auto-test a exécuté le code généré.
        let ok: Bool
        /// Statut lisible (diagnostic « Dernier essai JIT »).
        let status: String
        let rx: UInt64
        let rw: UInt64
        let millis: Double
        /// CS_DEBUGGED lu pendant la session (débogueur attaché), avant la demande de région.
        let attachedFlag: Bool?
    }

    /// La région self-JIT de ce processus est-elle prête (prouvée) ?
    static var substrateReady: Bool { stikJITIsReady() != 0 }
    static var substrateRXAddress: UInt64 { stikJITRX() }
    static var substrateRWAddress: UInt64 { stikJITRW() }
    static var substrateSize: UInt64 { stikJITSize() }

    static func substrateStatus() -> String {
        let raw = stikJITLastStatus().map { String(cString: $0) } ?? ""
        return raw.isEmpty ? "inconnu" : raw
    }

    /// Appelé sur un thread dédié après le démarrage de l'aide JIT (processus
    /// séparé) : attend que le débogueur ait attaché Note's (CS_DEBUGGED posé),
    /// puis réclame la région RX (brk #0x69 puis brk #0xf00d x16=1), crée
    /// l'alias RW, exécute l'auto-test et détache le débogueur
    /// (brk #0xf00d x16=0 → D). `shouldContinue` permet d'abandonner si l'aide
    /// JIT a échoué avant l'attache.
    static let attachConfirmationTimeout: TimeInterval = 45.0

    private static func waitForDebugger(timeout: TimeInterval,
                                        shouldContinue: (() -> Bool)?) -> (flag: Bool?, aborted: Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        var flag = readDebuggedFlag()
        while flag != true {
            if shouldContinue?() == false { return (flag, true) }
            if Date() >= deadline { return (flag, false) }
            Thread.sleep(forTimeInterval: 0.1)
            flag = readDebuggedFlag()
        }
        return (flag, false)
    }

    static func claimSubstrate(waitingForDebugger timeout: TimeInterval = attachConfirmationTimeout,
                               bytes: Int = substrateBytes,
                               shouldContinue: (() -> Bool)? = nil) -> SubstrateOutcome {
        let wait = waitForDebugger(timeout: timeout, shouldContinue: shouldContinue)
        guard wait.flag == true else {
            let status = wait.aborted
                ? "attente du débogueur interrompue (aide JIT en échec)"
                : "CS_DEBUGGED non posé après \(Int(timeout)) s (attache non confirmée)"
            return SubstrateOutcome(ok: false, status: status, rx: 0, rw: 0, millis: 0,
                                    attachedFlag: wait.flag)
        }
        // CS_DEBUGGED est lu pour le diagnostic seulement : sur TXM la preuve du
        // JIT est l'auto-test brk #0xf00d, pas ce drapeau (il peut rester absent
        // selon l'OS ou le détachement). Ne jamais bloquer la demande de région.
        let attachedFlag = wait.flag
        var rx: UInt64 = 0
        var rw: UInt64 = 0
        var ms: Double = 0
        let rc = stikJITClaimAndDetach(bytes, &rx, &rw, &ms)
        let ok = (rc == 0 || rc == 5)
        return SubstrateOutcome(ok: ok, status: substrateStatus(), rx: rx, rw: rw, millis: ms,
                                attachedFlag: attachedFlag)
    }

    /// Attend que le débogueur ait attaché Note's (CS_DEBUGGED posé), sans
    /// réclamer la région self-JIT. Attention : CS_DEBUGGED reste posé pour
    /// toute la vie du processus après un premier attachement (JIT des outils,
    /// lancement avec JIT…) — pour une nouvelle aide JIT, utiliser
    /// waitForTrapService(timeout:shouldContinue:).
    static func waitForDebuggerAttachment(timeout: TimeInterval = attachConfirmationTimeout,
                                          shouldContinue: (() -> Bool)? = nil) -> Bool {
        waitForDebugger(timeout: timeout, shouldContinue: shouldContinue).flag == true
    }

    /// Vrai si une aide JIT attachée sert réellement les brk de ce processus
    /// (sonde brk #0x69 sous la garde SIGTRAP de SelfJITMemory.c).
    static func trapsAreServiced() -> Bool { stikJITProbeServiced() != 0 }

    /// Attend qu'une aide JIT attachée réponde à la sonde brk #0x69.
    /// CS_DEBUGGED ne prouve pas qu'une nouvelle aide est attachée (il reste
    /// posé après un premier attachement) : le translation layer attend cette
    /// sonde avant de demander sa région JIT (une seule demande possible par
    /// vie de processus).
    static func waitForTrapService(timeout: TimeInterval = attachConfirmationTimeout,
                                   shouldContinue: (() -> Bool)? = nil) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if trapsAreServiced() { return true }
            if shouldContinue?() == false { return false }
            if Date() >= deadline { return false }
            Thread.sleep(forTimeInterval: 0.1)
        }
    }

    /// Mode diagnostic « Forcer legacy.js » : attend le débogueur puis sert un
    /// brk #0x69 neutre (x0=0, x1=0) — legacy.js fait P20 puis D et se termine.
    static func legacyRoundtrip(waitingForDebugger timeout: TimeInterval = attachConfirmationTimeout,
                                shouldContinue: (() -> Bool)? = nil) -> Bool {
        let wait = waitForDebugger(timeout: timeout, shouldContinue: shouldContinue)
        guard wait.flag == true else { return false }
        return stikJITLegacyRoundtrip() != 0
    }

    // MARK: - Région JIT du translation layer choisie par l'app (3.8.0)

    /// Demande au débogueur (brk #0xf00d, x0 = adresse, x1 = taille) de bénir
    /// une région de `bytes` choisie par l'app : deux vues adjacentes, RX à
    /// `base` puis RW à `base + bytes` (alias à +256 Mio, à portée d'adrp).
    /// Auto-test d'exécution dans la première et la dernière page. À appeler
    /// hors du fil principal, pendant qu'une aide JIT attachée sert les brk.
    static func prepareTranslationRegion(bytes: Int) -> Bool {
        notesTLJITPrepare(bytes) == 0
    }

    /// Région JIT du translation layer prête (rx/rw) ?
    static var translationRegionReady: Bool { notesTLJITRX() != nil }

    static func translationRegionSummary() -> String {
        guard let rx = notesTLJITRX(), let rw = notesTLJITRW() else { return "absente" }
        let size = notesTLJITSize()
        let delta = (Int(bitPattern: rw) - Int(bitPattern: rx)) >> 20
        return String(format: "rx=0x%llx rw=0x%llx (%ld Mio, alias à %+ld Mio)",
                      UInt64(UInt(bitPattern: rx)), UInt64(UInt(bitPattern: rw)), size >> 20, delta)
    }

    static func translationRegionStatus() -> String {
        let raw = notesTLJITStatus().map { String(cString: $0) } ?? ""
        return raw.isEmpty ? "inconnu" : raw
    }
}

