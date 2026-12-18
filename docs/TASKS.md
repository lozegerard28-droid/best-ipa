# Task board

Status: Todo / Doing / Done / Blocked. Claim by editing Owner + Status.

| # | Task | Owner | Status | Notes |
|---|------|-------|--------|-------|
| T1 | Publish Note's 2.5.3 end-to-end: CI green (run for ce9702d) → verify artifact → replace v2.5.3 asset → apps.json x2 + worker + index → Pages deploy x2 → E2E | Agent A | Doing | run 50393741434 dispatched 21:38Z, queued; cancel+redispatch if stuck |
| T2 | Device validation of 2.5.3: JIT launch (no detach error), APK badge rendering, pairing diagnostics, Files/Finder pairing import | user | Todo | feedback becomes new tasks |
| T3 | Decide + execute source/CI migration into best-ipa (or keep notes_app permanently) | unassigned | Todo | needs: release flow + any CI secrets |
| T4 | CI gate: assert every ScriptStore.bundledResources entry exists in the built IPA (packaging regression guard — root cause of the 2.5.2 JIT bug) | unassigned | Todo | cheap, high value |
| T5 | QA sweep checklist: cold start, offline maps (airplane mode), GPS touch flow, Android import (APK/XAPK/APKM/APKS), alt icons, settings section | unassigned | Todo | |
| T6 | Generic user guide refresh for 2.5.3 (no product-name mentions) | unassigned | Todo | |
