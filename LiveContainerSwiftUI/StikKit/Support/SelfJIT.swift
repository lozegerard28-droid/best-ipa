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
//  (protocole brk #0xf00d, script universal.js) peut exécuter du code ; c'est
//  le substrat self-JIT de M2. Tant qu'il n'existe pas, la sonde n'est PAS
//  exécutée sur TXM : résultat nil (« non testable »), jamais de crash.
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
