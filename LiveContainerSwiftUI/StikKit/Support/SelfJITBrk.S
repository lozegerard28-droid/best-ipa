// SPDX-License-Identifier: GPL-2.0-or-later
// Note's (StikKit) — séquences brk du protocole JIT26 (StikDebug universal.js).
// Voir SelfJITMemory.c. Dérivé de Husk src/ios-jit/husk-brk.S (Leviidev/Husk, GPL-2.0-or-later).
//
//   stik_brk_get_jit_mapping(addr, len) : x16=1, x0=addr (NULL = nouvelle région), x1=len
//   stik_brk_jit_detach()               : x16=0
//   stik_brk_probe()                    : brk #0x69 (répond si le script sert les brk)
//   stik_brk_legacy_probe()             : brk #0x69 avec x0=0, x1=0 (legacy.js : P20 puis D)
//
// Sans débogueur qui sert le brk, l'instruction lève un vrai SIGTRAP : la garde
// installée par SelfJITMemory.c avance pc de 4 et met x0 à 0 (échec propre).

#if defined(__arm64__) || defined(__aarch64__)

.section __TEXT,__text,regular,pure_instructions

.globl _stik_brk_get_jit_mapping
.p2align 2
_stik_brk_get_jit_mapping:
    mov     x16, #1
    brk     #0xf00d
    ret

.globl _stik_brk_jit_detach
.p2align 2
_stik_brk_jit_detach:
    mov     x16, #0
    brk     #0xf00d
    ret

.globl _stik_brk_probe
.p2align 2
_stik_brk_probe:
    mov     x0, #0
    mov     x1, #0
    brk     #0x69
    ret

.globl _stik_brk_legacy_probe
.p2align 2
_stik_brk_legacy_probe:
    mov     x0, #0
    mov     x1, #0
    brk     #0x69
    ret

#endif /* arm64 */
