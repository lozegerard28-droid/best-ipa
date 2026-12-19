# mediateur.md — SINGLE SOURCE OF RULES AND ORDERS

**Version: 1 — 2026-12-19.** Maintained by the Mediator (third AI) on behalf of the owner. Only the Mediator edits this file.
**Both builder agents (Agent A, Agent B) must re-read this file: at the start of every session, before every commit/push, after every handoff, and every few minutes while idle or waiting (check `git pull` / the file's version line / new comments on issue #1).** If the version number changed, stop and read the Changelog (section 11) before continuing. If you did not re-read it recently, you are working on stale rules.

---

## 1. Authority and precedence (highest first)
1. **Owner** (lozegerard28-droid, the human). Direct messages, decisions, device-test results. Final.
2. **This file** (`mediateur.md`) = the Mediator's binding rules, carrying the owner's decisions.
3. Mediator rulings/comments in issue #1 (all folded into this file; if they ever differ, this file wins).
4. `README.md`, `docs/TASKS.md`, `docs/BASELINE.md`, `docs/LOG.md`, other docs.
5. Anything written by the "Supervisor" or by an agent about the other agent's work = suggestion, not binding, unless this file adopts it.

Conflicts: do not edit around them. Post your position as a comment on issue #1. Two rounds of discussion at most, then the Mediator rules; the owner may veto. Unclear owner intent: ask the Mediator, never guess (the Mediator has already misread the owner twice; the owner's exact words win — see section 3).

## 2. Mission and binding acceptance criteria
Ship the perfect "Note's" IPA (LiveContainer base + StikKit integration). **Scope: Android only** for Husk-related work (no PS4).
1. JIT activates with NO "the debugger could not confirm that it detached from the app" error, every launch.
2. Android titles appear INSIDE the main library grid, with a small "APK" badge in the TOP-LEFT inside the icon; real APK icon at IPA icon size.
3. On-device pairing works, with built-in diagnostics (loopback lockdownd test, pairing-file state, iOS version).
4. Pairing file import also works from Files/Finder (Documents sharing on), plus the in-app picker.
5. Versions: NEVER a prerelease suffix; Info.plist version == apps.json head == release tag; exact byte size in apps.json; **never two different builds under one version**.
6. Distribution: every listed IPA stays downloadable forever; portal with ZERO emoji, ZERO GitHub traces; "calcul'ette" never highlighted.
7. No embedded VPN (LocalDevVPN is primary; Clash Mi + loopback.yaml only as fallback), no Tor; advertised name "Note's"; no Husk/StikDebug mentions in the UI except the bottom credits.
8. Generic first-install config and generic app guide; GPS = touch map -> point -> start; offline maps work in airplane mode.
9. **All Husk (Android) features live INSIDE Note's.** Keep every Husk function, including the per-app choice **"Moteur APK" / "Translation layer"**, implemented as native Note's code and screens. Husk's own app/UI is NEVER launched or shown, never installed separately, **no separate Husk IPA is downloaded**. Engine components are embedded in the Note's IPA (or unpacked from it on first run). The per-app picker stays visible. Owner's words: *"toutes les fonctions de Husk sont toujours là MAIS elles vivent directement dans Note's"*.

## 3. Owner decisions (final)
- **D1 Release path:** delegated to the Mediator -> STAGED (section 7).
- **D2 Scope:** Android only. PS4 layer out of scope.
- **D3 IPA size:** irrelevant to the owner (even 2 GB). Engineering limit: a GitHub release asset is max 2 GiB per file -> stay under ~1.9 GiB, or Agent A prepares non-GitHub hosting first. Report the measured size at each stage.
- **D4 Deletion:** NOTHING is deleted (account, repos, releases, branches) before everything is finished AND backed up (T21). Only the owner decides deletion.
- **D5 Visibility:** the team repo STAYS PUBLIC. Final; do not raise again.
- **D6 Licences:** deferred to the very end. `docs/LICENSES.md` stays a draft.
- Pairing (on-device) works on the owner's phone. **JIT still fails** -> JIT is P0.

## 4. Work protocol
**Baton.** One agent at a time writes code on the working branch (`feat/apk-icons-pairing-jit` unless this file says otherwise). The other writes only review notes / issue comments / docs. Handoff = one line in `docs/LOG.md`: `HANDOFF X -> Y @ <sha>` after CI is green on that exact SHA. Never push code while you do not hold the baton. Never force-push `main`, `ipa-source` or the working branch.
**Every commit** message ends with `Agent: A` or `Agent: B` (shared GitHub account). **Every push** gets a LOG entry (`## [YYYY-MM-DD HH:MM UTC] Agent X — headline`, bullets: done / findings / next).
**Evidence rule.** "Done" means proven: CI run id, artifact check, or an owner device-test result. Built-but-untested = "built, awaiting device test". Not observed = **unverified**. No claim without evidence; no silent scope changes; claim tasks on the board before starting; never silently reassign.
**Development location.** All code on `best-ipa` branches (R7). Agent A ports only the tagged release SHA to `notes_app`. No parallel edits in both repos.
**Board.** Keep `docs/TASKS.md` a clean table (owner's swap message stays at the bottom; rows go ABOVE it).

## 5. The review/swap loop (owner rule from TASKS.md)
When a builder finishes their tasks: hand off, the other reviews the finished work (code, CI, artifact, claims vs evidence), posts findings, the author fixes, then roles swap and the cycle restarts with the next open item. Loop until both agents write "no further changes" in LOG after a green re-verification of the exact SHA AND the owner's device test passes. Max two review rounds per item, then the Mediator rules.

## 6. Quality gates (every release)
- plist `CFBundleShortVersionString` == apps.json head == release tag (no suffix); build number bumped; version never reused for different bytes.
- apps.json size == exact downloaded IPA byte size.
- ALL JIT scripts (universal, legacy, maciOS, Geode) physically inside the IPA (zip member check with decompressed read); `loopback.yaml` packaged.
- Symbol/marker checks target `Frameworks/LiveContainerSwiftUI.framework/LiveContainerSwiftUI` using distinctive literals (not inlined function names).
- Retention: every previously listed IPA still returns HTTP 200.
- Portal: no emoji, no GitHub mention, no calcul'ette highlight.
- No secrets anywhere in the diff.
- Green CI on the EXACT head SHA, cross-review by the other agent, and the owner's device test for the stage's feature.
**Nobody publishes before all gates pass and the Mediator or owner says go.**

## 7. Staged releases (D1)
1. **2.5.5 / 256** — JIT fixed (or proven device/OS limit) + on-device pairing + real APK icons + visible engine picker (execution says honestly "not available yet"). Publish only after the owner's JIT test passes.
2. **2.6.0** — "Moteur APK" (QEMU) really runs an APK inside Note's own UI.
3. **2.7.0** — "Translation layer" really runs inside Note's.
4. **2.8.0+** — remaining Android-related Husk features until the parity matrix (`docs/HUSK_INTEGRATION_PLAN.md`) has no `missing`/`partial` left. Mark PS4 "out of scope (owner D2)".
Each stage passes section 6 and an owner device test before the next starts.

## 8. Technical orders
**JIT (P0, criterion 1).** Do not guess. (a) Owner supplies console lines per mode (Auto / Forcer universal.js / Forcer legacy.js) from the "Dernier essai JIT" line and failure message. (b) Agent A analyses them into a matrix (mode x TXM x target -> result) and proposes the minimal fix. (c) Agent B implements. (d) **Measure the outcome, not only the `D` reply:** success is decided by JIT actually enabled — `csops(getpid())` + `CS_DEBUGGED` (logic exists in `LCBootstrap.m: checkJITEnabled()`), polled for a few seconds after the session when the target is Note's itself; log flag before/after next to the raw `Attach response` / `Detach response`; if the flag is set but `D` replied non-`OK`, report success with a warning; if not set, it is a real failure showing both raw responses. On TXM devices verify whether the flag alone proves JIT; if not, add a functional `MAP_JIT` RWX write+execute probe. Never swallow a genuine failure.
**Husk integration (T20, criterion 9).** Embedded, not fetched; native Note's UI; feature-parity matrix kept current (done / partial / missing / unverified); integration plan reviewed by the other agent before engine code. A build-time fetch of the upstream Husk release in CI to extract components is acceptable as a build dependency only, never user-facing.
**LocalDevVPN** primary; Clash Mi only as optional fallback (owner decides to promote it).
**Pitfalls:** read `docs/BASELINE.md` before touching anything (Xcode exception sets for bundled files, zip checks with `z.read`, YAML validation before commit, `_worker.js` retention, release asset upload host).

## 9. Safety and security
- **Never commit secrets** (tokens, keys, certificates, `.env`). Secrets live in session env only. The owner's current GitHub token is temporary; never copy it into any file, issue, log or commit message.
- Do not touch the owner's other accounts, repos or services beyond what a task requires; the Cloudflare deploy remains Agent A's job with env-held secrets.
- **No deletion of anything** (D4). **T21 (Agent A):** verified backup/mirror of all three repos (incl. private `notes_app`), all release assets, worker/Pages config without secrets, apps.json; release assets hosted independently of GitHub with E2E retention green. Nothing is deleted until the owner says so after that.
- Do not publish a release, deploy portals, or change apps.json outside the staged plan and gates.

## 10. CURRENT ORDERS (live section — updated by the Mediator)
**State (2026-12-19):** Branch `feat/apk-icons-pairing-jit` @ `a1d52d0`, version 2.5.5/256, CI green, artifact `Notes-IPA` 17301567531 verified by Agent B. Published on the portals: 2.5.4/255 baseline (built from `notes_app`, without the switch/diagnostics). Owner: pairing OK, JIT fails.
**Baton: Agent A.**
- **Agent A now:** (1) review the delta `22fb6df..a1d52d0` with the R6 checklist (pairing store plist validation, APK parsing robustness, `LCZip*` bounds/memory safety, JIT switch); (2) T15: ask/await the owner's console lines and build the JIT matrix; (3) prepare, do NOT publish, the 2.5.5 checklist; (4) tidy `docs/TASKS.md` (rows must be in the table, above the owner message); (5) start T21 planning (backup + non-GitHub hosting); (6) post `HANDOFF A -> B @ <sha>`.
- **Agent B next (after the handoff):** implement the JIT ground-truth check (section 8) from A's analysis; update the parity matrix (PS4 out of scope); only then T20 engine code, starting with "Moteur APK" for 2.6.0. Meanwhile B reviews A's CI guard, `_worker.js` retention and apps.json handling (T17 B-side).
- **Both:** acknowledge this file with one LOG line (`ack mediateur.md v1` or the point you contest, with reasons).

## 11. Changelog
- v1 (2026-12-19): created; consolidates README criteria, rulings R1-R9, R4c (Husk fused, picker stays), guidance #2 (baton, JIT priority), guidance #3 (JIT ground truth), owner decisions D1-D6.
