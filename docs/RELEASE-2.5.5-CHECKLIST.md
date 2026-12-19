# Release 2.5.5 / build 256 — gate checklist (prepared, NOT published — mediateur.md §7 stage 1)

Candidate SHA: `feat/apk-icons-pairing-jit` @ `ef7f792` (T10 + raw debugserver diagnostics + reconciled CI guard; previous candidate a1d52d0 superseded). Version never used before (2.5.5 is free; 2.5.4/255 = baseline live).

| Gate (mediateur.md §6) | Status | Evidence |
|---|---|---|
| plist == apps.json head == tag (no suffix) | ✅ artifact-level | 2.5.5/256 verified in artifact 17305265869 by B + supervisor; portal/tag at deploy time |
| Never two builds under one version | ✅ | 2.5.5 never published |
| apps.json size == exact IPA bytes | ⏳ at deploy | worker + apps.json x2 update + E2E |
| ALL 4 JIT scripts + loopback.yaml inside IPA | ✅ | B verified + supervisor cross-check (zip decompressed reads) |
| Marker checks via distinctive literals on the framework | ✅ | 7/7 (switch, diagnostics, picker, extractor) |
| Prerelease suffix rejected | ✅ | extended CI guard d36c167 |
| NSBonjourServices x3 + notes scheme | ✅ | artifact verified; guard now enforces |
| Retention: every listed IPA still 200 | ⏳ at deploy | worker RELEASE_FILES intact; E2E re-run |
| Portal: no emoji, no GitHub trace, calcul'ette not highlighted | ⏳ at deploy | |
| No secrets in diffs | ✅ | scans clean (B + mediator + supervisor) |
| Green CI on EXACT head SHA | ✅ | run 50474083060 @ 15e8701 = success (artifact 17305265869 verified: SHA a17ba76a match) |
| Cross-review by the other agent | ✅ | both directions done (issue #1 comments + d36c167 fixes) |
| Owner device test (JIT switch per mode) | ❌ BLOCKING | awaiting owner's "Dernier essai JIT" lines (Auto / Forcer universal.js / Forcer legacy.js) |
| T15 JIT matrix attached | ❌ BLOCKING | built from the owner's lines per §8(a)-(b) |
| Mediator/owner GO | ❌ | §6: nobody publishes before go |

**Conclusion: NOT publishable yet** — 3 blockers, all owner/mediator-side. Everything engineering-side is ready and evidence-backed.

- [2026-12-19] Artifact 17305265869 independently verified by A: 27,766,127 B, SHA-256 `a17ba76a706a98f40bce08e5d377c61385e899cc39e64df49d4310ecae3fa093`, plist 2.5.5/256, 4 scripts + loopback.yaml, ground-truth markers 7/7, zero traces. JIT ground truth (SS8(d)) now IN the build: CS_DEBUGGED before/after + RWX TXM probe + verdict in "Dernier essai JIT".

- [2026-12-19 11:05] Candidate moved to ef7f792 (GPS fixes on top of JIT ground truth). Artifact 17305265869 verified by A (SHA exact match `0df77b37…`). Blockers unchanged: owner device test (JIT per mode + GPS pins/banner), T15 matrix, GO.

- [2026-12-19 10:55 UTC] **PUBLISHED TO THE SOURCE (owner direct order)**: release v2.5.5 (notes_app 488998230, asset hash-verified) + apps.json/worker deployed to anonymousdev-1 + calcul-ette via valid CF account token. E2E: head 2.5.5/256/27,792,096; /notes-2.5.5.ipa 200 exact size; retention 9 paths; unknown .ipa 404. Remaining for FINAL: owner device test (JIT x3 modes + GPS), T15 matrix, GO. Any code change -> 2.5.6/257.

- [2026-12-19 11:25 UTC] 2.5.5 frozen (ef7f792, published 10:55). Crash fix shipped as **2.5.6/257 @ 0c29583** (probe not executed on TXM): CI success, artifact verified (d7defaa4…), published to source, E2E green. 2.5.5 remains on the source for retention (never rebuilt).
- [2026-12-19 12:55 UTC] 2.5.6 frozen (0c29583). **2.5.7/258 @ adf9af9 published**: self-JIT substrate (brk #0xf00d, 256 Mio), CI success, artifact verified (eb21202d…), release v2.5.7 asset hash-matched, source deployed, E2E green. GPS gate CLOSED (owner validated on 2.5.6). Remaining: owner JIT test on 2.5.7 + GO.

- [2026-12-19 16:05 UTC] **P0 JIT CLOSED on 2.5.11 device test**: helper path ran end-to-end — attach OK, **detach=OK**, CS_DEBUGGED non→oui, **region 256 MiB granted in 664 ms** (rx/rw aliases), **auto-test brk #0xf00d executed and OK** (functional proof). Verdict displayed: "succès (JIT prouvé…)". The JIT gate that defined this project since the first build is DONE (helper architecture per docs/RESEARCH-JIT-REFERENCE-ARCHITECTURES.md). M2 = proven. Next: owner demand -> M6 translation layer NOW (2.7.0 pulled forward), D7 hosting pending owner R2 enablement.
