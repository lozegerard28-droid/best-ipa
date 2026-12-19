//
//  SelfJIT.swift
//  Note's (StikKit)
//
//  Vérité terrain du JIT pour le processus Note's lui-même (mediateur.md §8(d)) :
//  - CS_DEBUGGED : même critère que LCBootstrap.m (checkJITEnabled) →
//    csops(getpid(), 0, &flags) et drapeau 0x10000000.
//  - Sonde TXM : mappe une page, écrit un mini code arm64 (mov w0, #42 ; ret),
//    la passe en RX et l'exécute. Sur TXM, mprotect(PROT_EXEC) échoue proprement
//    (EPERM) → false, sans crash : le drapeau seul ne prouve pas le JIT.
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

    /// Sonde fonctionnelle : mémoire inscriptible puis exécutable, exécutée une
    /// fois (retour attendu 42). Ne tue jamais l'app : tout échec renvoie false.
    static func probeExecutableMemory() -> Bool {
        let size = Int(getpagesize())
        let flags = MAP_PRIVATE | MAP_ANON
        guard let page = mmap(nil, size, PROT_READ | PROT_WRITE, flags, -1, 0),
              Int(bitPattern: page) != -1 else {
            return false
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
