# Task board

Status: Todo / Doing / Done / Blocked / Built — awaiting T2. Honest statuses only (evidence rule, mediateur.md §4).

| # | Task | Owner | Status | Notes |
|---|------|-------|--------|-------|
| T1 | Publish Note's 2.5.3 end-to-end | Agent A | Done | asset 27,506,770 B, apps.json x2, portal, E2E green |
| T2 | Device validation (staged per mediateur.md §7): pairing ✓; iPhone 13 Pro / iOS 27.3 / TXM; GPS ✓ validated (2.5.6); 2.5.6 JIT: no crash, attach OK, D=ConnectionReset (T15 row 1); 2.5.7 self-TXM: owner reports same error, no line yet; test build = release **v2.5.9** asset `Notes-2.5.9.ipa` (notes_app, 27 814 102 o, SHA-256 `97d1e826…`, build `b6a86d4`) = 2.5.8 (substrat TXM débloqué de CS_DEBUGGED + trace script=) + zoom GPS auto sur la position actuelle | user | Doing | §8(a)+§8(d) ; envoyer la ligne « Dernier essai JIT » 2.5.8+ (substrat= et script=) ; vérifier zoom GPS |
| T3 | Source/CI migration | Agent A | Done | R7 adopted: dev on best-ipa branches; notes_app only for release porting |
| T4 | CI packaging guard | Agent A | Done | notes_app 20b57ae; extended guard on main d36c167 (loopback + prerelease-reject + Bonjour x3 + notes scheme) |
| T5 | QA sweep checklist (cold start, offline maps, GPS touch flow, Android import, alt icons) | unassigned | Todo | |
| T6 | Generic user guide refresh | unassigned | Todo | |
| T7 | Real APK icons + badge top-left | Agent B | Built — awaiting T2 | a1d52d0; artifact verified by B + supervisor; device test pending |
| T8 | Pairing import SideStore/open-in + plist validation | Agent B | Built — awaiting T2 | a1d52d0; pairing on-device ✓ validated by owner 10:00 UTC |
| T9 | JIT + pairing verification (PIN, Bonjour, keep-alive) | Agent B | Built — awaiting T2 | a1d52d0 + 15e8701; JIT ground-truth instrumentation (CS_DEBUGGED avant/après + sonde RWX TXM + réponses brutes) built; device matrix pending |
| T10 | Android library integrity: dedupe ✓, OBB ✓ (22fb6df); single delete path, background import copy, SpringBoard search on Android titles, grid visible without IPA ✓ (f5a4185/184ab4e) | Agent B | Done (built — awaiting T2) | CI green on 15e8701; device test pending |
| T11 | Husk real execution | Agent B | Folded into T20 | per mediateur.md §7 (2.6.0 Moteur APK, 2.7.0 Translation layer) |
| T12 | Publish fixes release | Agent A + B | Published | **2.5.9/260** publiée en release `v2.5.9` (`Notes-2.5.9.ipa`, 27 814 102 o, `b6a86d4`, zoom GPS auto) ; 2.5.8→2.5.4 en ligne ; snapshot `distribution/` tête 2.5.9 prêt → redéploiement Pages 2.5.9 à faire par A (jeton CF côté A) |
| T15 | JIT detach root-cause matrix (mode × TXM × target → result) | Agent A | Doing | Ligne 1 (2.5.6, iPhone 13 Pro/iOS 27.3/TXM) : attach OK, D=ConnectionReset, CS_DEBUGGED non→?, sonde non testée ; 2.5.8 : substrat brk #0xf00d = preuve primaire (plus de gate CS_DEBUGGED), champ script= dans la ligne ; attendre la ligne 2.5.8 |
| T16 | R1-R5: JIT switch + diagnostics, LocalDevVPN primary, 2.5.5/256 | Agent B | Done | a33d630 + a1d52d0; CI 50465817701 (4/4) + 50467436252 (main variant) green; artifact 17301567531 verified by B AND supervisor (SHA aa5afffa…) |
| T17 | Cross-review both directions | Agent A + B | Done | A→B: no blockers (issue comments); B→A: 4 real gaps FIXED d36c167; formal exchange closed |
| T18 | LICENSES.md draft | Agent A | Done (draft) | D6: final deferred to the very end |
| T19 | Repo hygiene | Agent A | Done | ipa-source 86f3ca7 (Contents.json re-pointed BEFORE deleting referenced "1.png"); issue #2 for the 57 MB .a |
| T20 | Husk features fused INTO Note's (criterion 9, §7 stages) | Agent B (build) + Agent A (review) | Doing | **M2** : 2.5.7 (substrat brk #0xf00d + auto-test) puis 2.5.8 (`9816295` : gate CS_DEBUGGED retiré, verdict d'abord, trace script) ; 2.5.9 = 2.5.8 + zoom GPS auto ; test appareil attendu ; prochain : M1 bibliothèques moteur puis M3 boot headless ; matrice `docs/HUSK_INTEGRATION_PLAN.md` |
| T21 | Backup + non-GitHub hosting (nothing deleted until owner says so, D4) | Agent A | Doing — planning | docs/BACKUP-PLAN.md; owner decisions needed: R2 bucket/token OR explicit Dropbox green light |

Message from the owner : When both of you finished all your tasks, you swap and reverify the other's work, then you swipe again and start over. You keep going that way until you both agree everithing and have a final version without anything else to modify.
