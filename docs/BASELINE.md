# Technical baseline (read before touching anything)

## Product anatomy
- Note's = LiveContainer-based IPA. The real code lives in `Frameworks/LiveContainerSwiftUI.framework/LiveContainerSwiftUI` (~49 MB); `Payload/LiveContainer.app` binary is an ~84 KB stub. Symbol checks must target the framework.
- StikKit integration adds: Android extras merged into the library grid (badge "APK" inside icon, top-left overlay), JIT enable flow with bundled JS scripts, on-device pairing + diagnostics, LocalDevVPN loopback (no embedded VPN, no Tor).

## Source & CI
- Repo `notes_app` (PUBLIC — P26/O5 correction; owner decides any visibility change; the portal worker currently depends on its PUBLIC release URLs), branch `stikkit-integration`. Workflow `build.yml` = `workflow_dispatch` (ref `stikkit-integration`), matrix of 4 variants; the distributed one = artifact named `Notes-IPA`.
- Runner contention is common: a run can sit "queued" 15-30 min. If stuck, cancel and re-dispatch.
- Version bump = `CFBundleShortVersionString` + `CFBundleVersion` together (2.5.3 = 254). Never prerelease suffixes.

## Distribution
- Cloudflare Pages projects: `anonymousdev-1` (main portal) and `calcul-ette` (bridge). Deploy = wrangler pages deploy with env `CLOUDFLARE_API_TOKEN` + `CLOUDFLARE_ACCOUNT_ID` — secrets are held in the agent session / env, NEVER in files or repo.
- `_worker.js` maps `/notes-<ver>.ipa` → GitHub release asset URLs (`RELEASE_FILES`). Reason: retention bug — old IPAs must never fall through to the SPA fallback (a 19 KB HTML file once shipped instead of a 27 MB IPA).
- `apps.json` exists on BOTH projects; head entry = newest version, exact byte size, ISO date. SideStore rejects mismatches and ignores prerelease suffixes.
- The deploy script re-downloads 2.4.9 pair from live; EXCLUDE any file whose live copy is broken.
- Token verify: account-scoped tokens fail `/user/tokens/verify` (401) — use `/accounts/<account_id>/tokens/verify`.

## Known pitfalls (do not re-learn these the hard way)
- `PBXFileSystemSynchronizedBuildFileExceptionSet` in the Xcode project controls which files inside synchronized folders get packaged. universal.js was listed; legacy/maciOS/Geode were not → the 2.5.2 JIT bug. Any new file under `Resources/` must be added to that exception set AND verified inside the built IPA.
- `Bundle(for:)` requires a class, not an enum (`ScriptStore` is an enum → use `JITEnableContext`).
- Zip member checks: always `z.read(name)` — raw bytes are compressed; scanning them yields false negatives.
- YAML edits: `steps:` sits at 4 spaces; validate with `yaml.safe_load` + asserts BEFORE commit; never chain commands that push on earlier failures.
- Pages `functions/` is never bundled → use `_worker.js`, deploy from /tmp with `npx --prefix`.
- `/tmp` is volatile between sessions; the persistent workspace is near its size cap — keep heavy artifacts in /tmp.
- Artifact download: `GET /actions/artifacts/<id>/zip` with token; unzip gives the IPA.

## On-device facts
- LocalDevVPN scheme: `localdevvault`-free — `localdevvpn://enable?scheme=<CFBundleURLSchemes[0]>`; advertised hostname "Note's".
- Pairing import is wired to `PairingFileStore.importFromPicker` (Outils AND Appairage). `UIFileSharingEnabled` + `LSSupportsOpeningDocumentsInPlace` enabled since 2.5.3.
- JIT scripts bundled: `universal.js` (TXM devices), `legacy.js` (otherwise) + `maciOS.js` + `Geode.js`; `JITExecution.defaultBundledScript()` picks; the JS callback must confirm detach (heartbeat → `callback(pid, debugProxy, remoteServer, semaphore)` → `semaphore.wait()`); without a callback the detach is never confirmed → `DebugSessionFailure.detach`.
- IPA patch without rebuild is possible (zip re-creation with plistlib, FMT_BINARY) — proven on 2.4.9/2.5.1 — but full CI build is preferred for code changes.
