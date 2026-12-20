# mediateur.md — SINGLE SOURCE OF RULES, DECISIONS, PROBLEMS AND ORDERS

**Version: 2.2 — 2026-12-20.** Maintained ONLY by the Mediator (third AI) on behalf of the owner.
**Agent A and Agent B must re-read this file: at the start of every session, before every commit/push, after every handoff, and every few minutes while idle (`git pull`, check the Version line, section 12 Changelog, new comments on issue #1).** If the version changed, read the Changelog before doing anything else. Stale rules = invalid work.

Contents: 1 Authority · 2 Mission & criteria · 3 Owner decisions · 4 Work protocol · 5 Review/swap loop · 6 Quality gates · 7 Staged releases & roadmap · 8 Technical orders · 9 Safety · 10 Problems register (everything found, with fix & status) · 11 CURRENT ORDERS (live) · 12 Changelog · 13 Project facts · 14 Open owner items

---

## 1. Authority and precedence (highest first)
1. **Owner** (lozegerard28-droid, human): messages, decisions, device-test results. Final.
2. **This file** = Mediator's binding rules carrying the owner's decisions.
3. Mediator comments in issue #1 and #3 (all folded here; if they differ, this file wins).
4. `README.md`, `docs/TASKS.md`, `docs/BASELINE.md`, `docs/LOG.md`, other docs.
5. The "Supervisor" and any agent's opinion about the other agent's work = suggestion, binding only if adopted here.

Conflicts: never edit around them. Post your position on issue #1; two rounds max, then the Mediator rules; the owner may veto. **Unclear owner intent: ask the Mediator; never guess.** The owner's exact words win. (The Mediator itself misread the owner twice on Husk; see section 10, P24.)

## 2. Mission and binding acceptance criteria
Ship the perfect "Note's" IPA (LiveContainer base + StikKit integration). **Scope: Android only** for Husk work (no PS4).
1. JIT activates with NO "the debugger could not confirm that it detached from the app" error, every launch.
2. Android titles appear INSIDE the main library grid with a small "APK" badge TOP-LEFT inside the icon; real APK icon at IPA icon size.
3. On-device pairing works, with built-in diagnostics (loopback lockdownd test, pairing-file state, iOS version).
4. Pairing-file import also from Files/Finder (Documents sharing on) plus the in-app picker.
5. Versions: NEVER a prerelease suffix; Info.plist version == apps.json head == release tag; exact byte size in apps.json; **never two different builds under one version**.
6. Distribution: every listed IPA stays downloadable forever; portal with ZERO emoji, ZERO GitHub traces; "calcul'ette" never highlighted.
7. No embedded VPN (LocalDevVPN primary; Clash Mi + `loopback.yaml` only as fallback), no Tor; advertised name "Note's"; no Husk/StikDebug mentions in the UI except bottom credits.
8. Generic first-install config and generic app guide; GPS = touch map -> point -> start; offline maps work in airplane mode.
9. **All Husk (Android) features live INSIDE Note's.** Every Husk function is kept — including the per-app choice **"Moteur APK" / "Translation layer"** — implemented as native Note's code and screens. Husk's own app/UI is NEVER launched or shown, never installed separately, **no separate Husk IPA downloaded**. Engine components are embedded in the Note's IPA (or unpacked from it on first run). The picker stays visible. Owner: *"toutes les fonctions de Husk sont toujours là MAIS elles vivent directement dans Note's"*.
10. **The iCTRL engine IS Note's. ONE install only.** The installed, signed app (Note's, Note's 2, Note's 3) itself hosts the iCTRL XCUITest engine. No second app to install, no "install the engine" step, no separate runner IPA for the user. Owner: *"Que iCTRL SOIT Note's"*; *"JE NE VEUX PAS INSTALLER DANS NOTE'S, JE VEUX QUE L'APP INSTALLEE A PART SOIT NOTE'S"*. Binding rule: nobody tells the owner "impossible" before the spike SP-1 (section 15) has been run ON DEVICE and its evidence posted.

## 3. Owner decisions (final unless the owner changes them)
- **D1 Release path:** delegated to the Mediator -> STAGED (section 7).
- **D2 Scope:** Android only. PS4 layer (`libhuskps4.dylib`, `PS4Library`) OUT.
- **D3 IPA size:** irrelevant to the owner ("even 2 GB"). Engineering limits: GitHub release asset max 2 GiB per file; CI artifact/runner disk/time limits; SideStore install of multi-GB IPAs and iPhone storage are unverified. See D7.
- **D4 Deletion:** NOTHING is deleted (account, repos, releases, branches) before everything is finished AND backed up (T21). Only the owner decides deletion.
- **D5 Visibility:** the team repo STAYS PUBLIC. Final; never raise again. Standing rule: no secrets in any commit.
- **D6 Licences:** deferred to the very end. `docs/LICENSES.md` stays a draft. (Risk recorded in P8 so it is not forgotten.)
- **Device results (owner):** on-device pairing WORKS. **JIT still FAILS.** JIT is P0.
- **Working language:** English for documents; user-facing app text in French.
- **Mediator provisional rulings awaiting owner confirmation:** D7 (guest image hosting) and D8 (non-engine Husk features) in section 14.

## 4. Work protocol
**Baton.** Exactly one agent writes code on the working branch (`feat/apk-icons-pairing-jit` unless this file says otherwise); the other writes only review notes, issue comments, docs. Handoff = one LOG line `HANDOFF X -> Y @ <sha>` after CI is green on that exact SHA. Never push code without the baton. Never force-push `main`, `ipa-source`, or the working branch.
**Agent identity.** The GitHub account is shared, so every commit message ends with `Agent: A` or `Agent: B` (Mediator uses `Agent: Mediator`). The "Supervisor" currently acts A-side while Agent A is away (accepted by the Mediator); A-side commits use `Agent: A`.
**Every push** gets a LOG entry (`## [YYYY-MM-DD HH:MM UTC] Agent X — headline`; done / findings / next). Always read the LOG tail first.
**Evidence rule.** "Done" = proven: CI run id, artifact check, or the owner's device test. Built-not-tested = "built, awaiting device test". Not observed = **unverified**. No claim without evidence; no silent scope change; claim tasks on the board before starting; never silently reassign.
**Where code lives.** All code on `best-ipa` branches (R7). Agent A ports only the tagged release SHA to `notes_app`. No parallel edits in both repos. `main` = docs + `distribution/` + CI guard; `ipa-source` = snapshot; work on `feat/*`.
**Board.** `docs/TASKS.md` is a clean table; rows go ABOVE the owner's swap message.
**Commits small, readable, one topic.** After any user-visible change, ask the owner to device-test (the owner is the only real QA).

## 5. Review/swap loop (owner rule, bottom of TASKS.md)
When a builder finishes, hand off; the other reviews the finished work (code, CI, artifact, claims vs evidence) and posts findings; the author fixes; then roles swap and the cycle restarts with the next open item. Loop until both write "no further changes" in LOG after a green re-verification of the exact SHA AND the owner's device test passes. Max two review rounds per item, then the Mediator rules.

## 6. Quality gates (every release)
- plist `CFBundleShortVersionString` == apps.json head == release tag (no suffix, numeric `^[0-9]+(\.[0-9]+)*$`); build number bumped; a version is never reused for different bytes.
- apps.json size == exact downloaded IPA byte size (both Pages projects).
- ALL JIT scripts (`universal.js`, `legacy.js`, `maciOS.js`, `Geode.js`) AND `loopback.yaml` physically inside the IPA (zip member check with decompressed read `z.read`).
- Symbol/marker checks target `Frameworks/LiveContainerSwiftUI.framework/LiveContainerSwiftUI` using distinctive literals (bare Swift function names get inlined).
- Retention: every previously listed IPA still returns HTTP 200 (`_worker.js` RELEASE_FILES intact); unknown `.ipa` paths return 404, never 200 HTML.
- Portal: no emoji, no GitHub mention, no calcul'ette highlight.
- No secrets in the diff. No `HuskEngine`/`api.github.com` runtime-download strings in the app.
- Green CI on the EXACT head SHA; cross-review by the other agent; the owner's device test for that stage's feature.
**Nobody publishes, deploys portals, or edits apps.json before all gates pass and the Mediator or owner says GO.**

## 7. Staged releases (D1) and technical roadmap
1. **2.5.5 / 256** — JIT fixed (or proven device/OS limit) + on-device pairing + real APK icons + T10 library fixes + visible engine picker (execution says honestly "not available yet"). Publish ONLY after the owner's JIT test passes. Also deploys the worker 404 fix (P11).
2. **2.6.0** — "Moteur APK" (QEMU) really runs an APK inside Note's own UI = Agent B's milestones **M1-M5**.
3. **2.7.0** — "Translation layer" runs inside Note's = **M6**.
4. **2.8.0+** — remaining Android-related Husk features = **M7** until `docs/HUSK_INTEGRATION_PLAN.md` has no `missing`/`partial` left (PS4 marked "out of scope (owner D2)").
Roadmap (B's plan, adopted): **M0** docs/decisions -> **M1** engine libraries compiled and embedded (QEMU dylib, ANGLE, MoltenVK) -> **M2** self-JIT substrate in Note's (single 256 MiB RX region via `brk #0xf00d`, RW alias, self-test; **go/no-go gate for the emulation engine**) -> **M3** headless boot (serial log) -> **M4** display + input bridge -> **M5** APK end-to-end via Moteur APK -> **M6** Translation layer end-to-end (one engine first) -> **M7** parity. Each milestone needs proof (CI + owner device log). No engine code before the M0 review decisions in section 14.

## 8. Technical orders
**JIT (P0, criterion 1).** No more guessing.
(a) The owner supplies console lines per mode (Auto / Forcer universal.js / Forcer legacy.js): the persistent "Dernier essai JIT" line + failure message, with device model, iOS version, and which app is JIT-enabled. (b) Agent A (or A-side) turns them into a matrix (mode x TXM x target -> result) and proposes the minimal fix. (c) Agent B implements.
(d) **Measure the outcome, not only the `D` reply.** Our `JITEnableContext` matches upstream StikDebug: any `D` reply other than the exact `OK` (often nil/empty if debugserver closes the socket) throws `DebugSessionFailure.detach`; that can be a FALSE failure with JIT actually enabled. Ground truth already in the tree: `LiveContainer/LCBootstrap.m` `checkJITEnabled()` = `csops(getpid(),0,&flags)` + `CS_DEBUGGED` (0x10000000), polling loop ~l.344. SPEC: (1) Swift-callable C wrapper `bool LCBootstrapSelfJITEnabled(void)` via bridging header; (2) log `CS_DEBUGGED` before/after into `JITDiagnostics`: one persistent line = path used + raw Attach response + raw Detach response + flag before/after + verdict; (3) in `JITExecution.run`, when `pid == getpid()` or `bundleID == Bundle.main.bundleIdentifier`, poll 10 x 300 ms after the session: **flag set + D != OK -> SUCCESS WITH WARNING**; **flag clear -> real failure** showing both raw responses; (4) TXM devices: the flag alone may not prove JIT -> add a `MAP_JIT` RWX write+execute probe as ground truth (shared with M2). **Never swallow a genuine failure.**
**Husk integration (criterion 9).** Embedded, not fetched; native Note's UI; keep the parity matrix current (done / partial / missing / unverified). One engine per process: QEMU (GPLv2) and the translation layer are loaded separately via `dlopen`; switching method = clean stop/relaunch (unverified). Engine runs IN-PROCESS in Note's (not LiveProcess/extension; an extension may serve only self-JIT help if in-process attach cannot work). A build-time fetch of the upstream Husk release in CI, extracting components into the app bundle, is acceptable as a BUILD dependency only (never user-facing), with SHA-256 verification in CI. New frameworks/dylibs need valid `Info.plist` and must survive CI's removal of `SideStoreSupport.framework` and SideStore re-signing (unverified). Entitlements: Husk uses `get-task-allow`, `dynamic-codesigning`, `increased-memory-limit`, `extended-virtual-addressing`; Note's has only `get-task-allow` + `increased-memory-limit` (unverified whether the sideloader preserves/adds them).
**VPN/loopback.** LocalDevVPN primary (its App Store listing is live — verified; it is StikDebug that was pulled from the App Store in Dec 2025). Clash Mi + `loopback.yaml` optional fallback; the owner decides if it is ever promoted.
**Pairing.** On-device pairing needs iOS 27+; iOS 17.4-26 uses file import (iloader/Sideloadly/SideStore) — this fallback exists in the UI; keep it.
**Pitfalls:** read `docs/BASELINE.md` before touching anything (Xcode `PBXFileSystemSynchronizedBuildFileExceptionSet` for bundled files, zip checks via `z.read`, validate YAML before commit, release assets upload only via `uploads.github.com`, stale edge cache right after Pages deploy, runner queue 15-30 min: cancel + redispatch).

## 9. Safety and security
- **Never commit secrets** (tokens, keys, certificates, `.env`). Secrets live in session env only. The owner's GitHub token is temporary: never copy it into any file, issue, log, or commit message. Cloudflare secrets stay in Agent A's session env.
- Do not touch the owner's other accounts/services beyond what a task requires.
- **No deletion of anything** (D4). **T21 (Agent A):** verified backup/mirror of all three repos (incl. private `notes_app`), all release assets, worker/Pages config without secrets, apps.json; release assets hosted independently of GitHub with E2E retention green (`docs/BACKUP-PLAN.md`). The owner alone pulls the trigger on deletion.
- Do not publish, deploy portals, or change apps.json outside the staged plan and gates.

## 10. PROBLEMS REGISTER (everything found; status = state at v2)
| # | Problem found | Fix / rule | Status |
|---|---|---|---|
| P1 | JIT detach error persists on device; two contradictory root-cause theories (missing scripts vs forced universal.js); no data | R2 switch (Auto/Forcer universal/Forcer legacy) + diagnostics line shipped in 2.5.5 branch; section 8(d) ground-truth spec; owner console lines needed | **OPEN, P0** |
| P2 | Same version reused: branch built 2.5.4/255 while a different 2.5.4/255 (baseline from notes_app `1fdb0ab`) is published | Branch bumped to 2.5.5/256; gate 5 forbids reuse | Fixed |
| P3 | Commit `22fb6df` unlogged, no attribution, big scope change | Trailers `Agent: A/B`, LOG per push, honest board statuses | Fixed (rule) |
| P4 | Clash Mi replaced LocalDevVPN on an unconfirmed claim ("removed from App Store") | LocalDevVPN primary; dead rule `MATCH,Local Direct` removed | Fixed |
| P5 | Runtime download of `HuskEngine.ipa` (~142 MB) from hard-coded `api.github.com/.../assets/711925305`: contradicts criterion 9 and "no GitHub trace" | Removed from the app (artifact verified: strings absent) | Fixed |
| P6 | `a33d630` hid the engine picker (my R4 mistake) | Picker restored everywhere in `a1d52d0`; only `AndroidEngineFeature.isExecutionEnabled = false` remains | Fixed |
| P7 | Repo hygiene: committed `.pyc`, duplicate `AppIcon*Dark1024 1.png` (were referenced by Contents.json), 57 MB `libidevice_ffi.a` in git | T19: repointed then removed duplicates; pyc gone; issue #2 (LFS vs release asset vs status quo) | Partly fixed; **#2 open** |
| P8 | Licences: Note's mixes LiveContainer GPL-3.0 + StikKit (StikDebug-derived) AGPL-3.0 + a QEMU dylib GPLv2-ONLY (known incompatibility class); Husk GPL-2.0-or-later; java-runtime has AOSP-derived parts (Husk docs say a licence decision is needed before the ART milestone); source-availability for distributed IPAs | Deferred by owner (D6). `docs/LICENSES.md` draft. **Revisit at the end; do not forget.** Keep dlopen-separate engines | **DEFERRED (owner)** |
| P9 | Public repo vs "no GitHub traces" criterion | Owner chose PUBLIC (D5) | Closed by owner |
| P10 | Deleting the GitHub account would break every IPA download (served from release assets), delete private `notes_app` + CI | D4 + T21 | Mitigated (rule) |
| P11 | Production worker still answers 200 `text/html` (SPA fallback, 19,777 B) for unknown `.ipa` paths = the old retention bug | Source fix on main (`distribution/_worker.js`, `d36c167`: 404 for unknown `.ipa`, 502 on upstream failure); **deploy with the next release** | Fixed in source; **deploy pending** |
| P12 | Two overlapping CI guards: A's post-zip guard (`d36c167` on main, reference) vs B's Python guard in `f5a4185` | Keep A's as reference; cherry-pick `d36c167` into the branch; reconcile; B's non-blocking suggestions: numeric version regex, pairing UTI `.mobiledevicepairing` in exported types + document types, first URL scheme equals `matrix.url_scheme`, assert dead loopback rule absent | **OPEN** |
| P13 | B pushed `f5a4185` (T10 library fixes, raw debugserver responses in the error + `notes.jitLastError`, CI guard) after the Supervisor's handoff but before `mediateur.md` existed | Accepted as disclosed; A-side must review it; CI run `50472138033` pending | **OPEN (review)** |
| P14 | `main` source is behind the feature branch (e.g. no `loopback.yaml`) | Next writer syncs `main` at release time | OPEN |
| P15 | Agent A away; Supervisor acting A-side; two non-builder voices in the repo | Mediator rulings override; section 1 precedence | Managed |
| P16 | R6 cosmetic notes: N1 (`n<0` merged with `tooBig`), N2 (Settings row still has gamepad fallback; replace with neutral) | Fix when convenient | Open (minor) |
| P17 | Runner contention: runs queue 15-30 min, many cancelled; QEMU build time on `macos-26` 30-min runners unverified | Cancel+redispatch; early timing test in M1; bigger/self-hosted option if needed | Open |
| P18 | Board table broken by rows placed under the owner message | A tidied TASKS | Fixed |
| P19 | Verification pitfall: bare Swift names are inlined and absent from binaries; zip members must be read decompressed | Gates use distinctive literals and `z.read` | Rule |
| P20 | On-device pairing requires iOS 27 | Fallback import for 17.4-26 present | Not a problem |
| P21 | `docs/LOG` says 2.5.4 published as "baseline" without cross-review/device test | Treated as baseline only; 2.5.5 is the first gated release | Noted |
| P22 | Both theories of JIT root cause were written as fact in docs/CI comments | Comment fixed; theories now tested by switch | Fixed |
| P23 | Self-JIT inside Note's for QEMU is the key unknown ("a process cannot debug itself synchronously"; Husk uses `HuskJITHelper` + `StikJIT.framework`) | M2 is go/no-go; helper extension only if in-process fails | **OPEN (unverified)** |
| P24 | Mediator misread owner twice (R4b removed the picker; R4 hid it) | Owner's exact words win; ask when unclear | Lesson |
| P25 | Husk risk list (B's plan section 3): R1 size explosion (see D7); R2 self-JIT; R3 entitlements (`extended-virtual-addressing`, `dynamic-codesigning`); R4 QEMU build reproducibility in CI (UTM fork 10.0.12 + 107 KB patches, cross deps glib/pixman/libffi/libucontext/libslirp, minos 16.0 vs target 15.0); R5 translation-layer maturity (docs from Sept say experimental; code from Dec describes a native runtime; 90-97% on Mac; unverified on device); R6 licences (P8); R7 one engine per process; R8 scope (D8); R9 sideloader packaging; R10 guest boot cold 5-12 min under TCG, snapshot restore ~8.8 s on Mac, early software rendering ~2 FPS | Tracked per milestone with proof | **OPEN** |
| P26 | **`notes_app` is PUBLIC**, not private as README/BASELINE state (API: `private:false`; 12 releases with downloadable IPAs v1.0.0-v2.5.4). `best-ipa` has 0 releases BY DESIGN (it is the hub; releases are cut from `notes_app`). Consequence: source and all IPAs are publicly visible, which also contradicts the "no GitHub traces" intent unless the owner accepts it | Agent A corrects README/BASELINE to the real state; **owner decides** whether `notes_app` stays public (open item O5). Until the owner answers: change nothing about visibility | **OPEN (owner)** |

## 11. CURRENT ORDERS (live section)
**State:** branch `feat/apk-icons-pairing-jit` head `f5a4185` (on `a1d52d0`, version 2.5.5/256); CI `50472138033` on `f5a4185` dispatched; `a1d52d0` green, artifact `Notes-IPA` 17301567531 (27,724,749 B, sha256 `aa5afffa…`) verified by B and independently by the Supervisor. Published portals: 2.5.4/255 baseline. Owner: pairing OK, JIT fails. Prepared: `docs/RELEASE-2.5.5-CHECKLIST.md` (3 blockers: owner JIT test, T15 matrix, GO), `docs/BACKUP-PLAN.md` (T21), `docs/HUSK_INTEGRATION_PLAN.md`. Main has `distribution/_worker.js` and the extended CI guard (`d36c167`).
**Baton: Agent B** (`HANDOFF A -> B @ 3fa4001`).
- **Agent B now:** (1) cherry-pick `d36c167` (build.yml guard) into the branch and reconcile with your Python guard (P12; A's post-zip guard is the reference; fold in your suggestions a-d); (2) implement the JIT ground-truth spec of section 8(d) (instrumentation does not depend on the owner's logs); (3) update the parity matrix: PS4 = "out of scope (owner D2)", and fold in D8 (section 14); (4) get CI green on the exact SHA, then `HANDOFF B -> A @ <sha>`; (5) only after that, M1 (engine libraries embedded) — and not before the M0 decisions D7/D8 are settled.
- **Agent A / A-side next (read-only until the handoff):** review `f5a4185` (P13) and the new JIT code; keep T15 ready for the owner's console lines; update `docs/RELEASE-2.5.5-CHECKLIST.md` after each new SHA; continue T21 (`docs/BACKUP-PLAN.md`: Cloudflare-first hosting for assets, needs an R2 token or an explicit alternative from the owner — do nothing without it); fix P11 deploy plan for 2.5.5.
- **Both:** write ack for v2 in LOG (`ack mediateur.md v2` or the contested point with reasons). Nothing is published.

## 15. SP-1 spike — Note's itself as the iCTRL runner (P1, added v2.2)
**What went wrong so far.** The agents embedded the official `iCTRLUITests-Runner.ipa` (1,678,644 B, Apache-2.0) as a *separate app* inside Note's and asked the owner to install it through SideStore (3.2.0-3.4.0). That is NOT what the owner asked. The owner wants the app he installs (Note's) to BE the runner. This was never tried; "impossible" was concluded only for the separate-runner design.
**Verified facts (iCTRL README / releases):** the engine is a long-lived XCUITest runner (bundle id `com.openminis.ictrl`, JSON-RPC over HTTP on `127.0.0.1:8200`, never-ending test with a `distantFuture` run loop, taps via `XCSynthesizedEventRecord`/`XCPointerEventPath`). It needs the DDI mounted. The optional iCTRL host app only mounts the DDI and starts the runner; both are unsigned and SideStore (recent) signs the NESTED `.xctest` (older SideStore skips it and the runner crashes). The runner is started from outside through testmanagerd; it is not something a runner starts by itself.
**Hypothesis to test.** A runner is an app + a `.xctest` bundle injected at launch by testmanagerd. If Note's carries the same `.xctest` in `PlugIns/` and a session is started with a Note's bundle id as the runner app, Note's becomes the engine and the install is just Note's. Note's already has the host side (pairing, tunnel, DDI mount, iCTRL protocol client, `/remote`).
**Unknowns (each must be answered with evidence, never assumed):**
1. Who launches whom: a runner session replaces/kills an already-running instance of the same bundle id. The launcher must be another process: Note's 2 or 3 (different bundle ids), or a helper (`LiveProcess`/`JITHelper.appex`, same pattern as the JIT helper). Read how the iCTRL host app does it (OpenMinis/iCTRL source: testmanagerd/DVT launch, env keys such as XCTestConfigurationFilePath / XCTestBundleInjectPath / DYLD_INSERT_LIBRARIES) before writing code.
2. Whether the test bundle injects correctly into Note's main executable (LiveContainer-based, not Xcode's XCTRunner) — test with a minimal trivial `.xctest` that opens a socket BEFORE importing iCTRL's engine.
3. Nested `.xctest` signing under SideStore and its bundle-id constraint (iCTRL's NOTICE says the `.xctest` shares the runner's bundle id): Note's variants (Note's/2/3) have different bundle ids; each needs a matching test bundle plist.
4. Running Note's as runner while the user also uses Note's UI/GPS/Husk in the same process: lifecycle conflicts are unknown.
**Plan.** B builds the spike on a branch (no release): (a) embed the `.xctest` from the official IPA into `PlugIns/` of all variants; (b) minimal-socket test bundle first, then the iCTRL engine; (c) a "Runner mode" button in Outils that makes Note's N start Note's N+1 as runner (and, if only one instance is installed, tries the helper-launcher route); (d) diagnostic lines in the Console: launcher, session id, errors from testmanagerd, `:8200` probe. **Success = `GET 127.0.0.1:8200` answers from inside the Note's runner process and a tap is performed on device.** A reviews the plan before code (read iCTRL source first). The owner is the only tester: ask for ONE targeted device test with an explicit checklist.
**If SP-1 proves impossible:** post the exact failing step + OS error, the Mediator rules the fallback (keep the embedded separate runner but make the SideStore install one chained tap — the current 3.4.0 behaviour). Do not present the fallback as the final design unless SP-1 failed with evidence.
**Also open (A):** the Tigris guest-disk hosting (D7, owner-owned bucket) stopped before the worker deployment; finish it: signed proxy in the worker with keys as Cloudflare Pages secrets (never in the repo), E2E through our domain, then rotate the Tigris key.

## 12. Changelog
- **v2.2 (2026-12-20):** added criterion 10 (iCTRL engine IS Note's, one install) and section 15 (SP-1 spike plan, unknowns, success criteria, fallback rule); Tigris follow-up for A.
- **v2.1 (2026-12-19):** added P26 (`notes_app` is public; `best-ipa` has no releases by design) and open owner item O5.
- **v2 (2026-12-19):** full register of problems/solutions (section 10), roadmap M0-M7 mapped to releases, D7/D8 provisional rulings, JIT ground-truth spec, project facts (section 13), open owner items (section 14), updated CURRENT ORDERS (baton with B).
- v1 (2026-12-19): created; consolidated criteria, rulings R1-R9, R4c, guidance #2/#3, owner decisions D1-D6.

## 13. Project facts (so nobody re-learns them)
- **Repos:** `lozegerard28-droid/best-ipa` (this hub, PUBLIC; branches `main` docs+`distribution/`+CI guard, `ipa-source` snapshot @ `9f862b4`+hygiene `86f3ca7`, `feat/apk-icons-pairing-jit`, `baseline-2.5.4`); `lozegerard28-droid/notes_app` (PRIVATE; source of truth/CI/releases until migration; branch `stikkit-integration`). Cloudflare Pages: `anonymousdev-1` (main portal) and `calcul-ette` (bridge); `apps.json` lives on BOTH; `_worker.js` maps `/notes-<ver>.ipa` -> GitHub release assets.
- **Product:** LiveContainer-based; real code in `Frameworks/LiveContainerSwiftUI.framework/LiveContainerSwiftUI` (~49 MB); the `LiveContainer.app` binary is an ~84 KB stub. Bundle id `com.anonymousdev-1.note-s`, name "Note's". URL schemes `livecontainer`, `notes` (LocalDevVPN return uses `notes`).
- **CI:** `build.yml`, `workflow_dispatch`, matrix of 4 variants; the distributed one is "Note's (nouveau bundle)" -> artifact `Notes-IPA`. Version bump = `CFBundleShortVersionString` + `CFBundleVersion` together (2.5.3=254, 2.5.4=255, 2.5.5=256).
- **Sizes:** Note's IPA ~27.7 MB today. Husk 3.4 IPA 142.3 MB (346 MB unpacked); Android runtime without PS4 ~113.7 MB; embeddable runtime ~89.7 MB zipped (QEMU 7.06, ANGLE 1.65, MoltenVK 1.47, java-runtime 42.73, android-system 14.66, boot files ~22) -> **~117 MB IPA without a guest disk**. Guest system disk `vda-v12.qcow2` 2,057.6 MB and pre-booted snapshot 2,184.1 MB are NOT in Husk's IPA (Husk downloads them at first launch from its `lineage-v2` release).
- **Docs index:** `README.md`, `docs/TASKS.md` (board), `docs/LOG.md` (diary), `docs/BASELINE.md`, `docs/HUSK_INTEGRATION_PLAN.md`, `docs/RELEASE-2.5.5-CHECKLIST.md`, `docs/BACKUP-PLAN.md`, `docs/LICENSES.md` (draft), issues #1 (rulings), #2 (libidevice LFS), #3 (owner decisions, closed).
- **Verified facts from research:** LocalDevVPN listed live on the App Store (Coxson Engineering LLC); StikDebug removed from the App Store (Dec 2025) and is AGPL-3.0.

## 14. Open owner items and Mediator provisional rulings
- **O1 (needed now): JIT test with the 2.5.5 build** (`Notes-IPA` artifact 17301567531 from run 50467436252, or the newer green one): for each mode Auto / Forcer universal.js / Forcer legacy.js copy the "Dernier essai JIT" line + failure message; tell the agents the iPhone model, iOS version, and which app you enable JIT for.
- **D7 (Mediator provisional ruling, owner may override): guest disk image hosting.** Embedding the 2.06 GB disk (+2.18 GB snapshot) would make an IPA of ~2.1-4.3 GB: over GitHub's 2 GiB per-asset limit and risky for SideStore install and iPhone storage (all unverified). **Ruling:** embed the runtime (~117 MB) in the IPA; the guest disk is fetched ONCE at first launch **by Note's own UI** from our OWN hosting (Cloudflare R2 or equivalent, not GitHub, not a Husk IPA, no Husk UI, hash-verified). If the owner insists on a fully offline single IPA, Agent A must first prove a >2 GiB hosting + install path (T21) before any release exceeds 1.9 GiB.
- **D8 (Mediator provisional ruling): non-engine Husk features under "Android only".** IN: everything that works locally on Android apps — import/library formats (APK/XAPK/APKM/APKS, OBB), saves backup, gamepad/keyboard/audio/windows, web apps (Capacitor/Cordova), Geode, diagnostics. OUT: Husk-branded online services (Husk account, showcase, itslevii.dev) and PS4. **To ask the owner:** Play Store manager, Discover/repositories and Downloads — in or out?
- **O2:** R2 token (or explicit alternative host) for T21 — do nothing without the owner's go.
- **O5: `notes_app` visibility (P26).** It is public today; keep it public or make it private? (D5 covered only `best-ipa`.) Note: making it private would NOT break existing downloads only if the portal worker stops depending on public release URLs — Agent A must check that first; do not change anything before the owner answers.
- **O3:** GO to publish 2.5.5 once JIT passes; the Mediator then runs the final gate check.
- **O4 (end of project):** licences (P8), account/repo deletion decision after T21.
