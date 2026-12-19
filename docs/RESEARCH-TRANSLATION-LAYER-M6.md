# Research: Translation Layer (M6) — Husk's architecture (standing rule: research before building)

> Owner demand (2026-12-19, verbatim): "MAIS JE VEUT L'OPTION TRANSLATION LAYER !!! PAS QUE AVEC LE MOTEUR !!!" — M6 pulled forward from 2.7.0. Research done by A BEFORE any code (standing rule).

## Sources (fetched 2026-12-19)
- https://github.com/Leviidev/Husk/blob/main/docs/04-translation-layer.md — the TL spec (in Husk docs).
- https://github.com/Leviidev/Husk/blob/main/docs/00-architecture.md — engine architecture + the one-shot JIT region model.
- https://github.com/Leviidev/Husk (README) — supported engines, formats, limits.
- https://github.com/benjamin-brinkerhoff/Husk-JITLess — third-party JIT-less variant (AOT ELF→Mach-O + on-device signer) — NOT needed for us (JIT proven on 2.5.11), recorded as prior art only.

## Hard facts (cited)
1. **In-process, no Android boots**: the game's own arm64 code runs on the CPU directly; Husk "stands in for Android around it" — C library (bionic shim), Java calls, GLES via **ANGLE**, Vulkan via **MoltenVK**, sound/touch/controllers. Fast boot (seconds), no emulation. Code: `src/translation-layer-next/` + `src/translation-layer/` — **Husk's own code, GPL-2.0-or-later, no ATL/AOSP** (licence boundary deliberate).
2. **Java runtime**: 64-bit Dalvik DEX interpreter (`husk-tl-dvm.c`, `husk-tl-dex.c`) + HLE JNI bridge (`husk-tl-jni.c`); ART not required for this path.
3. **ELF loader**: maps raw .so segments into split-W^X memory (`husk-tl-ld.c`, `husk-tl-xmem.c`) with load-time AArch64 patches (x18, tpidr_el0, ctr_el0, svc #0) — **REQUIRES JIT** (our proven 256 MiB region).
4. **⚠️ ONE-SHOT JIT REGION (docs/00-architecture.md)**: the debugger grants executable memory ONCE, then detaches; an unserviced brk afterwards = fatal SIGTRAP. => **The TL must sub-allocate ALL its executable memory from the single 256 MiB region claimed during the ONE helper-assisted claim** (same as QEMU TCG buffer). No second claim, no later regions.
5. **Engine drivers supported**: Unity, Unreal 4 (Vulkan), cocos2d-x, Godot 3/4, SDL2/SDL3 (+LÖVE), GameActivity (Minecraft), NativeActivity, Rockstar R* (GTA:SA). Java-only apps NOT supported on TL (-> emulation path = Moteur APK). 32-bit-only APKs: impossible (arm64-v8a only).
6. **Formats**: APK, XAPK, APKM, APKS (+ Play splits). Play services appear installed+signed out (sign-in/cloud saves/purchases NOT available — D8 scope).
7. **Graphics deps ALREADY EMBEDDED in Note's 2.6.0** (M1): ANGLE + MoltenVK — the TL's exact graphics stack. Build-time reuse, no new deps for those.

## Implementation plan for Note's M6 (proposal for B)
1. Port/vendor Husk's `translation-layer-next` sources (GPL-2.0-or-later; add credits + LICENSES entry) compiled against our embedded ANGLE/MoltenVK.
2. JIT sub-allocation: claim the 256 MiB region once (existing helper flow, verified 664 ms) and hand sub-regions to the TL's xmem allocator (adjust husk-tl-xmem to consume an externally granted arena instead of its own brk).
3. Picker already exists (R4c: "Moteur APK / Translation layer" per app) — TL becomes the fast path; unsupported (Java-only) titles route to the QEMU engine automatically with an honest message.
4. D8 scope check before shipping: services en ligne Husk OUT (account/showcase), PS4 OUT; Play/Discover/Downloads = owner decisions pending.
5. CI guard additions: TL libs present, "translation layer" markers, licence file updated.

## JIT context for M6 (proven on 2.5.11)
- Helper-assisted claim works: 256 Mio in 664 ms (rx=0x122c00000, rw=0x132c00000), detach=OK, auto-test OK — device-verified 2026-12-19 16:01 (iPhone 13 Pro / iOS 27.3).
