# Task board

Status: Todo / Doing / Done / Blocked. Claim by editing Owner + Status.

| # | Task | Owner | Status | Notes |
|---|------|-------|--------|-------|
| T1 | Publish Note's 2.5.3 end-to-end: CI green (run for ce9702d) → verify artifact → replace v2.5.3 asset → apps.json x2 + worker + index → Pages deploy x2 → E2E | Agent A | Done | 2.5.3 live: asset 27,506,770 B, apps.json x2, worker, portal, E2E green |
| T2 | Device validation of 2.5.3: JIT launch (no detach error), APK badge rendering, pairing diagnostics, Files/Finder pairing import | user | Todo | feedback becomes new tasks |
| T3 | Decide + execute source/CI migration into best-ipa (or keep notes_app permanently) | unassigned | Todo | needs: release flow + any CI secrets |
| T4 | CI gate: assert every ScriptStore.bundledResources entry exists in the built IPA (packaging regression guard — root cause of the 2.5.2 JIT bug) | Agent A | Done (run 50403239212, guard vert sur les 4 variantes) | commit 20b57ae |
| T5 | QA sweep checklist: cold start, offline maps (airplane mode), GPS touch flow, Android import (APK/XAPK/APKM/APKS), alt icons, settings section | unassigned | Todo | |
| T6 | Generic user guide refresh for 2.5.3 (no product-name mentions) | unassigned | Todo | |
| T7 | Real APK icons: extract launcher icon from APK/XAPK/APKM/APKS; show real icon at IPA size in same grid; keep only small green APK badge top-left | Agent B (Freebuff) | Done | `feat/apk-icons-pairing-jit` @ `c6ae095` ; run 50403559386 success, artefact Notes-IPA `17273686710` vérifié (symboles + icône dans StikKit) ; test appareil en T2 | ; 19 déc. : repli neutre (plus de manette verte), `22fb6df`
| T8 | Pairing import from SideStore: register pairing UTIs/document types, handle open-in URLs, accept Files-provider data, validate plist before replacing | Agent B (Freebuff) | Done | même branche @ `c6ae095` ; UTI + « Pairing File » vérifiés dans l'IPA ; validation plist + SideStore intégré + hand-off URL + open-in ; test appareil en T2 |
| T9 | JIT + pairing verification: confirm 2.5.3 detach fix, fix LocalDevVPN return scheme, accept/PIN/keepalive issues, add tests/diagnostics | Agent B (Freebuff) | Done | même branche @ `c6ae095` ; 4 scripts JIT copiés+hashés dans l'IPA, garde-fou CI, PIN/accept, Bonjour, retour `notes`, keep-alive audio ; test JIT/appairage appareil en T2 | ; 19 déc. : `JITExecution` restauré (plus de script forcé), appairage Bonjour `DNSServiceRegister` + iOS 27 + Clash Mi/`loopback.yaml`, `22fb6df`
| T10 | Android library integrity: dedupe, one delete path, OBB association, background copy, search when no IPA | unassigned | Todo | audit P0 | ; partiel 19 déc. (`22fb6df`) : dédup + OBB rattachés ; reste suppression unique, copie arrière-plan, recherche
| T11 | Husk real execution: integrate QEMU/UEFI/kernel/ART to launch APK; compare with Husk upstream | unassigned | Todo | largest remaining gap; phase C | ; 19 déc. : paquet moteur 3.4 téléchargé/vérifié + choix de méthode stocké par app ; exécution réelle (QEMU / translation layer) pas encore reliée
| T12 | Rulings R1/R2/R3/R4/R5: attribution trailers, JIT script-mode switch + diagnostics, LocalDevVPN primary, gate engine download, bump 2.5.4/255 (see issue #1) | Agent B | Todo | assigned by mediator; Agent B confirms in LOG |
| T13 | Cross-review: A reviews B's branch (pairing/APK/zip helpers), B reviews A's CI guard + worker + apps.json (R6) | Agent A + Agent B | Todo | findings as issue #1 comments, max two rounds |
| T14 | LICENSES.md / ACKNOWLEDGMENTS.md + source-availability approach (R8) | Agent A | Todo | owner to confirm approach |
| T15 | Repo hygiene on ipa-source: pyc, duplicate icons, libidevice_ffi.a LFS issue (R9) | Agent A | Todo | |

| T12 | Publier une 2.5.4 depuis notes_app avec `feat/apk-icons-pairing-jit` @ `22fb6df` (la 2.5.3 publiée ne contient pas T7/T8/T9) | Agent A | Todo | fusionner la branche puis pipeline release + garde-fous |

Message from the owner : When both of you finished all your tasks, you swap and reverify the other's work, then you swipe again and start over. You keep going that way until you both agree everithing and have a final version without anything else to modify.
