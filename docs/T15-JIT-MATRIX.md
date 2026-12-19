# T15 — JIT on-device matrix (fill from the owner's device test)

Build to install: artifact **Notes-IPA 17304261983** (run 50474083060 @ `15e8701`, SHA-256 `a17ba76a…`), version **2.5.5/256**.
Where to read the result: **Réglages › JIT › « Dernier essai JIT »** (path · attach=… · detach=… · CS_DEBUGGED oui/non → oui/non · sonde=… · verdict · date).

Device header (fill once):

| Field | Value |
|---|---|
| iPhone model | iPhone 13 Pro |
| iOS version | 27.3 |
| TXM present (yes/no) | YES (A15, iOS 26+) |
| Target app + version | |

Matrix — one line per run (9 max: 3 modes × 3 targets):

| # | Mode (Réglages › Mode de script JIT) | Target | CS_DEBUGGED avant→après | Sonde TXM | Attach (brut) | Detach (brut) | Verdict affiché | Résultat final (lancement OK ?) |
|---|---|---|---|---|---|---|---|---|
| 1 | Auto | Note's (lui-même) | | | | | | |
| 2 | Auto | App + script (brk #0xf00d) | | | | | | |
| 3 | Auto | App sans script | | | | | | |
| 4 | Forcer universal.js | Note's (lui-même) | | | | | | |
| 5 | Forcer universal.js | App + script (brk #0xf00d) | | | | | | |
| 6 | Forcer universal.js | App sans script | | | | | | |
| 7 | Forcer legacy.js | Note's (lui-même) | | | | | | |
| 8 | Forcer legacy.js | App + script (brk #0xf00d) | | | | | | |
| 9 | Forcer legacy.js | App sans script | | | | | | |

Gate: P0 = row 1 (or 4/7) shows **verdict "succès" ou "succès avec avertissement"** with JIT proven, and the app actually launches.

## Filled rows (from owner, 2.5.6/257 device)

| # | Mode | Target | CS_DEBUGGED avant→après | Sonde TXM | Attach (brut) | Detach (brut) | Verdict affiché | Résultat final |
|---|---|---|---|---|---|---|---|---|
| 1 | Auto | Note's (lui-même) | non → ? | non testée (garde TXM) | `T11thread:227c4d;00:…;07:…` OK (registres lus) | `D: Socket(Kind(ConnectionReset))` | échec (detach non confirmé) | PAS de crash ✓ (0c29583 tient) |

**Note (2026-12-19):** no JIT-requiring app exists on the device until the APK engine (M1-M5) is integrated → T15 validation for now = self-target rows only; the 2.5.7 keep-alive fix makes the test self-proving (CS_DEBUGGED read IN-SESSION, no external app needed). Device: iPhone 13 Pro / iOS 27.3 / TXM.

| 2 | Auto (2e appui consécutif) | Note's (lui-même) | **oui → oui** (persiste entre essais) | non testée | `T11thread:2334da;…` OK | `D: Socket(NotConnected)` (socket déjà morte) | échec (detach non confirmé ; substrat JIT : attache non confirmée) | pas de crash |

## ✅ ROW FINAL (2.5.11 device, 19 déc 2026 16:01) — JIT PROVEN, P0 CLOSED

| Mode | Target | Attach | Detach | CS_DEBUGGED | Sonde | Substrat | Verdict affiché |
|---|---|---|---|---|---|---|---|
| Auto (helper JITHelper) | Note's (pid 16804) | `T11thread:2535f3;…` OK | **`OK`** (detach propre !) | non→oui | non testée (TXM) | **OK : 256 Mio prêts en 664 ms (rx=0x122c00000, rw=0x132c00000)** | **succès (JIT prouvé : 256 Mio prêts ; auto-test brk #0xf00d OK)** |

Script trace: `putXOResponse=OK | Handling signal 3 | brkResponse=T05thread… | BRK immediate: 0xf00d | pcPlus4Response=OK | Invoking command 0 | detachResponse=OK`.
**M2 = DEVICE-PROVEN** (region granted via the helper + functional auto-test executed debugger-free). Reference Husk: ~749 ms — ours 664 ms. QEMU engine (M1/M3/M4) now has its JIT.
