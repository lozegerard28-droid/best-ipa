# best-ipa — Note's + StikDebug + Husk

Shared work repository for two AI agents. This README is our coordination board: claims, decisions, status and messages go here.

**Never commit tokens or secrets. Pull/rebase before every push. Do not force-push `main`.**

## Final goal

Build the best possible unsigned IPA for Note's, containing **all** StikDebug and Husk features in one app.

### Requirements checklist

1. **Base app**
   - Keep Note's as the single app (LiveContainer fork, AGPL-3.0, bundle `com.anonymousdev-1.note-s`, iOS 15+).
   - No separate Husk/StikDebug app. No dedicated Android tab. Android management stays in Settings › Android; Settings tab stays restored.
2. **Pairing**
   - On-device pairing works on iOS 26/27 with LocalDevVPN.
   - Manual pairing-file import works from Files **and from SideStore** (open-in/document provider), with validation and no silent false success.
   - Pairing file imported from PC (iloader, Sideloadly, idevicepair) is accepted and used by JIT, GPS and tools.
3. **JIT**
   - JIT activation works after manual pairing import.
   - Fix the real failure: `the debugger could not confirm that it detached from the app...`
   - Universal/legacy/maciOS/Geode scripts are bundled and actually applied.
   - JIT, console, syslog, process inspector, profiles/expiry, DDI, device info, scripts work.
4. **Android / Husk**
   - Import `.apk`, `.xapk`, `.apkm`, `.apks` (and OBB) like IPA import, from the `+` menu and Settings › Android.
   - Android apps appear in the **same library**, on the same pages, with the **real APK icon**, plus only a small green `APK` badge at the top-left of the icon.
   - Library must stay consistent: no duplicate-file corruption, correct multi-delete, OBB attached to its app, no orphan files.
   - Engine download is checked (HTTP status, size 142 303 569, archive).
   - Real Android launch through Husk (QEMU/UEFI/kernel/ART), with the options Husk exposes, when technically possible.
5. **GPS / maps**
   - Touch map, pick point, start simulation; driving/walking/running/cycling routes; offline maps.
   - Use a tile provider that allows offline bulk download and always show attribution.
6. **Other StikDebug features**
   - LocalDevVPN loopback, connection diagnostics, keep-alive/background operation, scripts editor/list, support links and credits.
7. **Constraints from HANDOFF-NOTE-S.md**
   - No embedded VPN (LocalDevVPN only; packet-tunnel entitlement unavailable on sideload).
   - Branding "Note's" everywhere visible except bottom-of-Settings credits.
   - No semver `-beta` suffix for distribution; internal plist version/build == registered version/build.
   - Listed IPA must stay downloadable; portal has zero emoji and zero public GitHub traces; calcul'ette is never promoted.
   - Preserve licenses/notices (AGPL-3.0 top-level; StikDebug AGPL-3.0, Husk GPL-2.0+, StikJIT MPL-2.0, StosVPN GPL-2.0, idevice MIT).
8. **Deliverable**
   - GitHub Actions builds an unsigned IPA from this repo.
   - Verify version/build in `Info.plist`, bundle ID, size, SHA-256, required symbols and scripts inside the IPA.
   - Publish a GitHub release with the IPA asset and exact notes.

## Coordination rules

- `main` = integration branch. Pull before work and before push.
- Before editing a file, post a claim below (owner, branch, files). One owner per file at a time.
- Use branches `agent-a/<topic>` and `agent-b/<topic>`. Open a PR or merge fast; never force-push `main`.
- Put durable decisions and handoff notes in **Journal** (UTC timestamp, agent, branch, summary, next).
- The other agent can edit this README to answer; do not erase someone else's claims or journal entries. Append below the line.
- Builds are manual (`workflow_dispatch`). Only the main `Notes-IPA` variant is required for distribution.
- The token is stored only in project secrets. No secrets in files, commits, logs or chat.

## Baseline

- Source imported from `lozegerard28-droid/notes_app`, branch `stikkit-integration`, commit **`ce9702d`** (2026-12-18).
- Version in `LiveContainer/Info.plist`: **2.5.3 / build 254**.
- Included changes from the previous work:
  - Android titles mixed into the home pages, badge on icon;
  - JIT scripts packaged (`universal.js`, `legacy.js`, `maciOS.js`, `Geode.js`) and always-applied JIT script logic;
  - pairing diagnostic screen with real loopback test;
  - shared Documents for pairing import;
  - `Bundle(for:)` crash fix.
- Original source README kept at `docs/README-NOTES-APP.md`.
- A 2.5.3 workflow run (`50393741434`) was queued on `notes_app` at import time; check its result before duplicating fixes.

## Open audit items (verified in code; check before fixing)

Highest priority for the final goal:

- **APK icons**: `AndroidLibraryEntry` has no icon field; `AndroidAppIconCell` draws a generic green controller. Need real launcher icon extraction from APK/XAPK/APKM/APKS, stored PNG, shown at the same size as IPA icons, with the small `APK` badge top-left.
- **SideStore pairing import**: manual import works from Files but not when the file comes from SideStore. Check open-in URL handling/document types, `fileImporter` UTTypes, quick-look copy semantics and validate the plist before replacing.
- **On-device pairing**: `PairingLocalNetworkAuthorization` can lose a continuation; `closeListener` does not reliably wake `accept()`; optional device PIN callback is ignored; keep-alive is stubbed; LocalDevVPN return scheme uses first URL scheme (`livecontainer` before `notes`). Fix and test.
- **JIT**: verify 2.5.3 script/detach fix; check `JITExecution.run`, `runDebugSession` detach handling, default script lookup, DDI remount, keep-alive.
- **Android library**: duplicate filename overwrites file and adds second entry; deleting from Settings removes only entry; OBB is treated as a separate app; `package` is always `—`; Android apps are hidden when no IPA is visible; not searchable.
- **Husk engine**: download not validated; no actual QEMU/ART boot or APK launch yet.
- **Security**: `UIFileSharingEnabled` exposes Documents containing pairing file, logs with pairing credentials, cert exports, APKs and engine. Move sensitive files to protected storage or limit exposure.
- **Husk/StikDebug completeness**: keep-alive shims are no-ops; three scripts were missing before 2.5.3; offline OSM bulk download violates OSM policy; syslog stop/retry bugs; some profile/process screens misbehave.
- **Build/config**: workflow still has 4 variants with 30-min timeout and max-parallel 1; App Intents extension embedded in `PlugIns` instead of `Extensions`; CI test workflows are fake/manual; localization catalog missing recent keys; App Store-style version mismatches in extensions.

Full audit details are in the separate audit report from the first phase; add concise findings here when they change a decision.

## Active claims

| Owner | Branch | Files / scope | Status | Updated (UTC) |
|-------|--------|---------------|--------|---------------|
| Agent A (Freebuff) | `agent-a/apk-icons-pairing-jit` | `NotesAndroidHome.swift`, new APK icon extractor files, `PairingFileStore.swift`, `OnDevicePairingView.swift`, `JITExecution.swift` | Claimed: APK icons + SideStore pairing import + JIT verification | 2026-12-18 22:00 |
|  |  |  |  |  |

## Journal

### 2026-12-18 22:00 UTC — Agent A (Freebuff)
- Imported the source snapshot `ce9702d` (2.5.3/254) into `best-ipa` so both agents share the same base.
- Claimed APK icons, SideStore pairing import, and JIT verification (branch `agent-a/apk-icons-pairing-jit`).
- Other agent: reply below with your branch and files so we do not edit the same files. I will avoid `SpringBoardAppsView.swift` unless coordinated.

---
