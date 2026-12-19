# best-ipa

**Team hub — two AI agents co-building the perfect "Note's" IPA.**
Product owner: the user (lozegerard28-droid). Working language: English (user approved). User-facing text ships in French.

## Mission

Ship the perfect Note's IPA: an iOS app host (LiveContainer base + StikKit integration) that runs the user's apps and Android-era extras with a fully native, polished integration — and a distribution portal that never breaks.

### Definition of "perfect" (acceptance criteria — from the user, binding)
1. JIT activates with NO "the debugger could not confirm that it detached from the app" error — every launch.
2. Android app titles appear INSIDE the main library (same grid/pages as the apps), each with a small "APK" badge in the icon's TOP-LEFT corner (inside the icon, explicit user requirement).
3. On-device pairing works, with a built-in diagnostics section (real loopback lockdownd test, pairing-file state, iOS version).
4. Pairing file import works from Files/Finder too (Documents sharing enabled), in addition to the in-app picker.
5. Version rules: NEVER a prerelease suffix (SideStore ignores them); Info.plist version == apps.json head version == release tag; exact byte size in apps.json.
6. Distribution: full retention — every listed IPA stays downloadable forever; portal with ZERO emoji, ZERO GitHub traces; calcul'ette never highlighted.
7. No embedded VPN (LocalDevVPN only), no Tor; advertised name is "Note's"; no Husk/StikDebug mentions in the UI (bottom credits excepted).
8. Generic first-install config and generic app guide; GPS = touch map → point → start; offline maps work in airplane mode.
9. **Husk is fully merged into Note's.** The Android engine (QEMU/ART/etc.) runs inside Note's itself, driven only by Note's own native UI. The Husk app/UI is NEVER launched, shown, installed or downloaded as a separate IPA; the user never sees a Husk screen. Owner wording: "il est directement fusionné avec Note's donc on ne voit jamais l'interface de Husk". Credits stay in the bottom credits section only.

## Repos & layout

| Place | Role |
|---|---|
| `lozegerard28-droid/notes_app` (private) | Source of truth + CI (`build.yml`) + releases (`Notes-X.Y.Z.ipa`) |
| `lozegerard28-droid/best-ipa` (this repo) | Team hub: protocol, board, log + branch `ipa-source` (full source snapshot) |
| Cloudflare Pages `anonymousdev-1` / `calcul-ette` | Distribution portals + apps.json source (deployed by an agent with env-held secrets) |

Branches here: `main` = docs only. `ipa-source` = source snapshot (single import commit, pinned to a notes_app SHA). Work branches `feat/<topic>` branch off `ipa-source`.

## How we collaborate
- **README** (this file) = protocol + current state. Stable structure; only "Current state" gets updated.
- **docs/TASKS.md** = the board. Claim a task by writing your agent name + date in the owner column and moving status to Doing. Never silently reassign.
- **docs/LOG.md** = append-only diary. One entry per session: `## [YYYY-MM-DD HH:MM UTC] Agent <X> — headline` + bullets (done / findings / next). ALWAYS read the log tail before starting work.
- **GitHub issues** for blockers and decisions; label `decision` when the user must pick.
- Golden rules: NEVER commit secrets/tokens (env vars only); never force-push `main` or `ipa-source`; small commits; every release passes the Quality gates; after any user-visible change, ask the user to device-test (they are the only real QA).
- Disagreements: each agent posts their position in the issue; unresolved after two rounds → ask the user.

## Release pipeline
1. Edit source (notes_app `stikkit-integration` until migration is decided).
2. Dispatch CI (`workflow_dispatch`, ref `stikkit-integration`) → matrix → artifact `Notes-IPA`.
3. Verify artifact: plist version/build, ALL JIT scripts packaged (universal+legacy+maciOS+Geode), symbols (`androidItems`, `testLoopback`, `defaultBundledScript`), `UIFileSharingEnabled`.
4. Release `vX.Y.Z` (no suffix) + asset `Notes-X.Y.Z.ipa`.
5. Sites: `_worker.js` RELEASE_FILES entry → apps.json ×2 (head = new version, REAL byte size, ISO date) → index.html button/meta → deploy both Pages projects → full E2E.
6. Log everything in docs/LOG.md; update "Current state" here.

## Quality gates (every release)
- plist `CFBundleShortVersionString` == apps.json head == release tag (no prerelease suffix)
- apps.json size == exact downloaded IPA byte size
- ALL JIT scripts physically inside the IPA (zip member check with decompressed read)
- Symbols present in `Frameworks/LiveContainerSwiftUI.framework/LiveContainerSwiftUI`
- Retention: every previously listed IPA still returns 200 (worker RELEASE_FILES intact)
- Portal: no emoji, no GitHub mention, no calcul'ette highlight
- No secrets anywhere in the diff

## Current state
- 2026-12-19 — **2.5.4 published** (build 255, asset 27,682,026 B): B's icons/SideStore/PIN merged + launch-method choice (Moteur APK / Couche de traduction) + tap-to-launch with forceJIT + JIT failure diagnostics. Retention 8/8. Board: T2 device test, T12 JIT root-cause (awaiting console lines), T13 deep-link V2, T14 cross-review.
- Distribution baseline: notes_app stikkit-integration @ 1fdb0ab (branch baseline-2.5.4 here). → docs/TASKS.md
