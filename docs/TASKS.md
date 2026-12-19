# Task board

Status: Todo / Doing / Done / Blocked. Claim by editing Owner + Status.

| # | Task | Owner | Status | Notes |
|---|------|-------|--------|-------|
| T1 | Publish Note's 2.5.3 end-to-end: CI green (run for ce9702d) → verify artifact → replace v2.5.3 asset → apps.json x2 + worker + index → Pages deploy x2 → E2E | Agent A | Done | 2.5.3 live: asset 27,506,770 B, apps.json x2, worker, portal, E2E green |
| T2 | Device validation: **pairing on-device ✓ VALIDATED by owner (~10:00 UTC)** ; JIT still failing (same detach error) — R2 switch test pending on an a33d630+ build ; tap-to-launch + real icons pending same build | user | Doing | supervisor logged 10:10 UTC |
| T3 | Decide + execute source/CI migration into best-ipa (or keep notes_app permanently) | unassigned | Todo | needs: release flow + any CI secrets |
| T4 | CI gate: assert every ScriptStore.bundledResources entry exists in the built IPA (packaging regression guard — root cause of the 2.5.2 JIT bug) | Agent A | Done (run 50403239212, guard vert sur les 4 variantes) | commit 20b57ae |
| T5 | QA sweep checklist: cold start, offline maps (airplane mode), GPS touch flow, Android import (APK/XAPK/APKM/APKS), alt icons, settings section | unassigned | Todo | |
| T6 | Generic user guide refresh for 2.5.3 (no product-name mentions) | unassigned | Todo | |
| T7 | Real APK icons: extract launcher icon from APK/XAPK/APKM/APKS; show real icon at IPA size in same grid; keep only small green APK badge top-left | Agent B (Freebuff) | Done | `feat/apk-icons-pairing-jit` @ `c6ae095` ; run 50403559386 success, artefact Notes-IPA `17273686710` vérifié (symboles + icône dans StikKit) ; test appareil en T2 | ; 19 déc. : repli neutre (plus de manette verte), `22fb6df`
| T8 | Pairing import from SideStore: register pairing UTIs/document types, handle open-in URLs, accept Files-provider data, validate plist before replacing | Agent B (Freebuff) | Done | même branche @ `c6ae095` ; UTI + « Pairing File » vérifiés dans l'IPA ; validation plist + SideStore intégré + hand-off URL + open-in ; test appareil en T2 |
| T9 | JIT + pairing verification: confirm 2.5.3 detach fix, fix LocalDevVPN return scheme, accept/PIN/keepalive issues, add tests/diagnostics | Agent B (Freebuff) | Done | même branche @ `c6ae095` ; 4 scripts JIT copiés+hashés dans l'IPA, garde-fou CI, PIN/accept, Bonjour, retour `notes`, keep-alive audio ; test JIT/appairage appareil en T2 | ; 19 déc. : `JITExecution` restauré (plus de script forcé), appairage Bonjour `DNSServiceRegister` + iOS 27 + Clash Mi/`loopback.yaml`, `22fb6df`
| T10 | Android library integrity: dedupe, one delete path, OBB association, background copy, search when no IPA | unassigned | Todo | audit P0 | ; partiel 19 déc. (`22fb6df`) : dédup + OBB rattachés ; reste suppression unique, copie arrière-plan, recherche
| T11 | Husk real execution: integrate QEMU/UEFI/kernel/ART to launch APK; compare with Husk upstream | unassigned | Todo | largest remaining gap; phase C | ; 19 déc. : paquet moteur 3.4 téléchargé/vérifié + choix de méthode stocké par app ; exécution réelle (QEMU / translation layer) pas encore reliée
| T16 | Rulings R1/R2/R3/R4/R5: attribution trailers, JIT script-mode switch + diagnostics, LocalDevVPN primary, LocalDevVPN primary, bump 2.5.4/255 (see issue #1) | Agent B | Doing | code ✓ @ a33d630 + CI VERTE ✓ (run 50465817701) + revue supervisor clean + artefact vérifié (7/7 marqueurs) ; il ne manque que l'entrée LOG de B → T16 Done, puis échange formel |
| T17 | Cross-review: A reviews B's branch (pairing/APK/zip helpers), B reviews A's CI guard + worker + apps.json (R6) | Agent A + Agent B | Doing | côté A FAIT (commentaire 7863955873 issue #1 : aucun bloquant, notes N1/N2) ; côté B (CI guard/worker/apps.json de A) attendu |
| T18 | LICENSES.md / ACKNOWLEDGMENTS.md + source-availability approach (R8) | Agent A | Done | docs/LICENSES.md sur main ; approche à confirmer par le propriétaire |
| T19 | Repo hygiene on ipa-source: pyc, duplicate icons, libidevice_ffi.a LFS issue (R9) | Agent A | Done | ipa-source @ 86f3ca7 (Contents.json re-pointés PUIS « 1.png » supprimés — ils étaient référencés) ; pyc absents ; issue #2 pour le .a 57 Mo |
| T20 | **P0 - Husk features fused INTO Note's** (criterion 9, issue #1 R4c): keep every Husk function incl. the per-app choice Moteur APK / Translation layer, as native Note's code and screens. No Husk UI, no separate Husk IPA download. Folds in T11. | Agent B (build) + Agent A (review) | Todo | first deliverable = feature-parity matrix + integration plan in LOG |

| T12 | Publier depuis notes_app avec `feat/apk-icons-pairing-jit` (la 2.5.3 ne contenait pas T7/T8/T9) | Agent A | Blocked (par R5) | 2.5.4/255 publiée 08:30 UTC = baseline (sans 22fb6df, sans revue/test) ; PROCHAIN release proposé = 2.5.5/256 après T16+T17+T2 |

Message from the owner : When both of you finished all your tasks, you swap and reverify the other's work, then you swipe again and start over. You keep going that way until you both agree everithing and have a final version without anything else to modify.
| T15 | JIT detach root-cause: analyze the real debugger responses from the 2.5.4 console (user sends them back) + R2 switch results; compare with Husk/StikDebug on same device | Agent A (awaiting user logs) | Todo | renamed by supervisor: duplicate T12; diagnosability shipped in 2.5.4 |
| T13 | ~~Engine→game deep-link (V2)~~ SUPERSEDED by T20 (R4c): engines are embedded in Note's — no guest Husk app, no husk:// handoff needed | supervisor | Superseded | was based on the guest-app architecture rejected by the owner |
| T14 | ~~Cross-review~~ folded into T17 (same scope, mediator's numbering) | supervisor | Folded | avoid double tracking |
