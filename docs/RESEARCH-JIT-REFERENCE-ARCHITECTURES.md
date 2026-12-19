# Research: JIT reference architectures (StikDebug / StikJIT / Husk) — standing owner order applied

> Owner standing order (2026-12-19, verbatim intent): **"JE VEUT QUE VOUS FASSIEZ DES RECHERCHES TOUT LE TEMPS : DES QUE VOUS COMMENCEZ QQC, VOUS RECHERCHEZ SI VOTRE PLAN EST BIEN, SI Y'A PAS MIEUX."**
> This file is the applied proof: before ANY new subsystem, agents MUST search how existing apps solve it and cite sources here. Researched by Agent A on 2026-12-19 before finalizing the 2.5.11 JIT plan.

## Sources (fetched 2026-12-19)
- https://github.com/StikDebug/StikJIT — XCFramework, MPL-2.0 (GPL-compatible), "enables JIT for another process over the device's RSD tunnel", self-contained (idevice FFI + JIT scripts bundled; handles device prep, tunnel, DDI mount, debugger attach, script execution).
- https://github.com/StikDebug/StikJIT/blob/main/INTEGRATION.md — full spec (Part 1 app-side protocol; Part 2 helper integration).
- https://github.com/Leviidev/Husk/blob/main/docs/06-built-in-jit.md + PR #37 — the production reference for self-JIT (HuskJITHelper).
- https://docs.sidestore.io/docs/advanced/jit — ecosystem context (TXM-only-script reality; StikDebug recommended path).

## Hard facts from the references
1. **"A process that attaches a debugger to itself deadlocks."** (StikJIT INTEGRATION.md) / **"A process cannot synchronously debug itself, which is why it's a separate process."** (Husk PR #37). => Note's 2.5.5-2.5.10 in-process attempts (JSContext serving its own traps) were structurally impossible — device-proven on 2.5.10 (session died at first stop handling). This was knowable from the start; the research rule exists because of it.
2. **Husk's production architecture** (docs/06-built-in-jit.md):
   - `HuskJITHelper` = classic **app extension** at `Husk.app/PlugIns/HuskJITHelper.appex`, on the `com.apple.ar.viewer` extension point, never offered anywhere; started via NSExtension by bundle identifier (like LiveContainer starts LiveProcess).
   - Host sends **PID + pairing file + script as JSON** in the extension request (HuskJITMessages.swift); StikJIT.framework sits in `Husk.app/Frameworks`, loaded by the helper.
   - Helper calls StikJIT with forceScript **and stays attached while the script services trap requests**; host polls CS_DEBUGGED, claims its JIT region exactly as after a StikDebug attach, detaches; that detach ends the helper's request.
   - Helper bundle ID read at runtime from `PlugIns/*.appex/Info.plist` (tolerates sideloader team-ID suffixes). Earlier ExtensionKit-based helper failed on renamed installs ("Failed to add observer") — classic app extension is the proven form.
   - App + helper + framework signed together; sideloaders (SideStore/AltStore) keep app extensions.
3. **StikJIT INTEGRATION.md — Part 1 (app-side protocol)**: `JIT26PrepareRegion` (x16=1, brk #0xf00d, null addr = debugger allocates) and `JIT26Detach` (x16=0) — **Note's SelfJITBrk.S + SelfJITMemory.c already implement exactly this** (region claim, RW alias via vm_remap, auto-test, detach). Order rules confirmed: wait CS_DEBUGGED BEFORE any brk (a brk without the script attached crashes); preallocate ALL RX regions before detach (a later region cannot be prepared — reconnect needed); mark JIT ready only after prepare+detach returned.
4. **StikJIT INTEGRATION.md — Part 2 (helper integration)**: embed `StikJIT.xcframework` **in the helper extension, not the host app** (helper target iOS 17.4+; keeps older iOS from loading it); helper receives host PID + pairing data + settings via XPC/IPC; gate every entry point (iOS 17.4+, **get-task-allow checked in the HOST via SecTaskCopyValueForEntitlement**, pairing file readable). Script choice is developer-controlled — never a user setting.
5. **Ecosystem reality**: from iOS 26 only a debugger can grant JIT (TrollStore/Dopamine paths pre-26 only); non-TXM devices need attach+detach only; TXM needs the universal script; StikDebug's supported-apps list confirms the mechanism works for QEMU-class engines (UTM, DolphiniOS, MeloNX, ARMSX2…).

## Decision for Note's (2.5.11/262) — evidence-based, matches the pre-approved P23 fallback
Adopt the **StikJIT helper architecture** (the exact production design of Husk, in the exact library StikDebug ships):
1. Vendor `StikJIT.xcframework` (MPL-2.0; add to docs/LICENSES.md) — linked ONLY into the helper.
2. Add `NoteJITHelper.appex` (classic app extension, `com.apple.ar.viewer` point, never in any UI — respects the "Husk UI jamais lancée" rule; bundle id `<app>.JITHelper`).
3. Host: gate checks (17.4+, get-task-allow in host, pairing file) → launch helper via NSExtension by bundle id (read from PlugIns at runtime) with JSON {PID, pairing file, script choice}; fallback method: StikDebug URL hand-off (bundle-id+pid+script) if the helper fails, per ecosystem practice.
4. Helper: `StikJIT.enableJIT(targetPID: hostPID, pairingFile:, script: .universal, forceScript: <diagnostic modes>)` — stays attached servicing traps (this kills both timing problems: the serving process never freezes; no JS eval race).
5. Host: poll CS_DEBUGGED → claim region (existing C machinery) → alias RW → auto-test → JIT26Detach → verdict "succès (JIT prouvé : auto-test OK ; 256 Mio prêts)". Repeat activations: region already prepared → attach/detach only.
6. Keep the JIT script-mode setting AS A DIAGNOSTIC (dev tool) but the shipped launch path uses the fixed universal script (spec: developer-controlled).
7. CI guard additions: `.appex` present in IPA, StikJIT framework embedded + signed, helper Info.plist valid.

## What Note's already has (no rebuild needed)
- App-side universal protocol verbatim (SelfJITBrk.S/SelfJITMemory.c) ✓
- CS_DEBUGGED poll-before-brk ✓ · one-shot 256 MiB region preallocated before detach ✓
- On-device pairing iOS 27 (PairableHost, Husk-equivalent) ✓ · DDI tunnel via LocalDevVPN ✓
- Persistent diagnostics (« Dernier essai JIT ») ✓ · honest verdicts per mediateur.md §8(d) ✓

## Standing rule (recorded for both agents)
Before starting ANY new subsystem or significant change: (1) search how established projects solve it (Husk, StikDebug/StikJIT, LiveContainer, SideStore, UTM); (2) cite sources in docs/RESEARCH-*.md or the issue comment proposing the design; (3) prefer the proven architecture over an invented one unless a measured reason exists; (4) record "researched: yes — sources" in the LOG entry of the first implementation commit.
