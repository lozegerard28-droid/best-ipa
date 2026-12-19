# Plan 2.5.11/262 — JIT helper (architecture StikJIT/Husk) — SPEC D'IMPLÉMENTATION

> Base : recherche owner-ordonnée (docs/RESEARCH-JIT-REFERENCE-ARCHITECTURES.md).
> Code déjà écrit (branche `feat/jit-helper-262` @ `0ba9dac`, revu par A) :
> - `LiveContainerSwiftUI/StikKit/Services/JITServeForHost.swift` — serveur headless complet :
>   requête depuis env `JIT_SERVE_REQUEST_JSON` (hostPID, targetIP, remotePairingPort,
>   pairingDataB64, scriptDataB64, scriptName), install l'appairage via PairingFileStore.importData,
>   Configuration(), attach au PID hôte via JITEnableContext.debugApp(withPID:),
>   JSContext + universal.js (mêmes globals que RunJSView : get_pid/send_command/prepare_memory_region/hasTXM/log),
>   service jusqu'au détachement de l'hôte, traces NSLog.
> - `LiveContainerSwiftUI/StikKit/Support/JITServeEntry.m` — trampoline C `JITServeHostEntry`
>   (symbole exporté) → NSClassFromString("JITServeHost").serveFromEnvironment.
> - `LiveProcess/main.m` — exporte `jitServeRequestJSON` (userInfo) vers l'env AVANT le dlopen payload.

## Ce qui reste à câbler (B — baton)

### 1. Spawn de l'appex avec la requête (LE maillon restant)
La machinerie existe dans le repo : LivePlugInServer (LiveContainer/LivePlugInSupport/)
+ NSExtension+GuestHooks.m (`liveProcessBundleId`, PlugIns/LiveProcess.appex) + LCUtils
(`liveProcessBundleIdentifier`). Chercher l'appel réel qui ouvre l'extension
(DecoratedAppSceneViewController / MultitaskWindowManager côté multitask) et le
replicar headless avec l'userInfo suivant :
```
{ "customPayloadDylib": "<chemin du binaire LiveContainerSwiftUI.framework dans le bundle app>",
  "customPayloadEntry": "JITServeHostEntry",
  "jitServeRequestJSON": "<JSON de la requête>" }
```
Le framework est déjà embarqué (app Frameworks/) : passer son chemin réel
(Bundle.main.bundleURL/Frameworks/LiveContainerSwiftUI.framework/LiveContainerSwiftUI).
Si le spawn appex s'avère impossible headless, repli documenté : StikDebug URL hand-off
(INTEGRATION.md Part 2) — garder le helper pour une itération suivante.

### 2. Côté hôte (JITExecution.swift, cible=self + TXM, AVANT le chemin in-process)
- Lire universal.js du bundle (mêmes chemins que resolveScript) + données appairage
  (PairingFileStore.url) + IP/port (UserDefaults) → composer le JSON.
- Nouveau `SelfJIT.claimWhileExternallyServed(bytes)`: poller readDebuggedFlag()
  (≤ 60 s — l'attach+script du helper prend du temps) puis appeler
  `stikJITClaimAndDetach(bytes,&rx,&rw,&ms)` — les brk sont servis par le helper ;
  rc==0/5 → verdict "succès (JIT prouvé : auto-test brk #0xf00d OK ; OK : N Mio prêts en X ms)".
  Le JIT26Detach du claim fait sortir le script du helper → l'extension se termine.
- Échec du helper (spawn, flag absent) → FALLBACK : chemin in-process existant (inchangé).
- Verdicts §8(d) inchangés ; diagnostics enrichis (trace helper via NSLog visible Console).
- Version → 2.5.11/262 (Info.plist LiveContainer).

### 3. CI/garde
- Aucun nouveau fichier requis dans la garde (framework + appex déjà vérifiés) ;
  ajouter si trivial : la chaîne "JITServeHostEntry" présente dans le framework.

## Ce qui NE change PAS
- Protocole côté app (SelfJITBrk.S/SelfJITMemory.c) : conforme JIT26PrepareRegion/JIT26Detach.
- Réglages modes de script : restent diagnostics (le chemin helper utilise universal.js fixe).
- 2.5.10 reste publiée ; la 2.5.11 sort uniquement quand CI verte + artefact vérifié.
