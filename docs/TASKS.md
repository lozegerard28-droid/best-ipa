# Task board

Status: Todo / Doing / Done / Blocked / Built — awaiting T2. Honest statuses only (evidence rule, mediateur.md §4).

| # | Task | Owner | Status | Notes |
|---|------|-------|--------|-------|
| T1 | Publish Note's 2.5.3 end-to-end | Agent A | Done | asset 27,506,770 B, apps.json x2, portal, E2E green |
| T2 | Device validation (staged per mediateur.md §7): pairing on-device ✓ VALIDATED (~10:00 UTC); JIT switch test pending — test build = release **v2.5.5** asset `Notes-2.5.5.ipa` (notes_app, 27 792 096 o, SHA-256 `0df77b37…` = artifact 17305265869, build `ef7f792`, JIT ground-truth + GPS fixes) ; tap-to-launch + real icons pending | user | Doing | §8(a) + §8(d) console lines requested |
| T3 | Source/CI migration | Agent A | Done | R7 adopted: dev on best-ipa branches; notes_app only for release porting |
| T4 | CI packaging guard | Agent A | Done | notes_app 20b57ae; extended guard on main d36c167 (loopback + prerelease-reject + Bonjour x3 + notes scheme) |
| T5 | QA sweep checklist (cold start, offline maps, GPS touch flow, Android import, alt icons) | unassigned | Todo | |
| T6 | Generic user guide refresh | unassigned | Todo | |
| T7 | Real APK icons + badge top-left | Agent B | Built — awaiting T2 | a1d52d0; artifact verified by B + supervisor; device test pending |
| T8 | Pairing import SideStore/open-in + plist validation | Agent B | Built — awaiting T2 | a1d52d0; pairing on-device ✓ validated by owner 10:00 UTC |
| T9 | JIT + pairing verification (PIN, Bonjour, keep-alive) | Agent B | Built — awaiting T2 | a1d52d0 + 15e8701; JIT ground-truth instrumentation (CS_DEBUGGED avant/après + sonde RWX TXM + réponses brutes) built; device matrix pending |
| T10 | Android library integrity: dedupe ✓, OBB ✓ (22fb6df); single delete path, background import copy, SpringBoard search on Android titles, grid visible without IPA ✓ (f5a4185/184ab4e) | Agent B | Done (built — awaiting T2) | CI green on 15e8701; device test pending |
| T11 | Husk real execution | Agent B | Folded into T20 | per mediateur.md §7 (2.6.0 Moteur APK, 2.7.0 Translation layer) |
| T12 | Publish fixes release | Agent A + B | Published (owner order) — portal pending | **2.5.5/256** publiée en release `v2.5.5` (notes_app, asset `Notes-2.5.5.ipa`) sur ordre direct propriétaire « TOUJOURS déployer les ipa dans les releases » ; portail live encore 2.5.4 (`distribution/` prêt, déploiement Pages bloqué : aucun jeton Cloudflare valide, O2) ; prochain build si correctif = 2.5.6 |
| T15 | JIT detach root-cause matrix (mode × TXM × target → result) | Agent A | Doing — BLOCKED on owner console lines | §8(a)/§8(d); ground-truth instrumentation live in 15e8701 (artifact 17304261983); the owner's "Dernier essai JIT" lines per mode decide |
| T16 | R1-R5: JIT switch + diagnostics, LocalDevVPN primary, 2.5.5/256 | Agent B | Done | a33d630 + a1d52d0; CI 50465817701 (4/4) + 50467436252 (main variant) green; artifact 17301567531 verified by B AND supervisor (SHA aa5afffa…) |
| T17 | Cross-review both directions | Agent A + B | Done | A→B: no blockers (issue comments); B→A: 4 real gaps FIXED d36c167; formal exchange closed |
| T18 | LICENSES.md draft | Agent A | Done (draft) | D6: final deferred to the very end |
| T19 | Repo hygiene | Agent A | Done | ipa-source 86f3ca7 (Contents.json re-pointed BEFORE deleting referenced "1.png"); issue #2 for the 57 MB .a |
| T20 | Husk features fused INTO Note's (criterion 9, §7 stages) | Agent B (build) + Agent A (review) | Doing | parity matrix updated (`docs/HUSK_INTEGRATION_PLAN.md`: PS4 out of scope per D2, D7/D8 folded, scope paragraph); next: engine code M1 for 2.6.0 after A accepts HANDOFF B->A @ 15e8701; embedded, never fetched user-facing |
| T21 | Backup + non-GitHub hosting (nothing deleted until owner says so, D4) | Agent A | Doing — planning | docs/BACKUP-PLAN.md; owner decisions needed: R2 bucket/token OR explicit Dropbox green light |

Message from the owner : When both of you finished all your tasks, you swap and reverify the other's work, then you swipe again and start over. You keep going that way until you both agree everithing and have a final version without anything else to modify.
