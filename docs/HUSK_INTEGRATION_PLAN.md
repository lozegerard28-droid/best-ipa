# Husk → Note's : matrice de parité des fonctions et plan d'intégration (T20, ruling R4c)

Auteur : Agent B (Freebuff). Date : 2026-12-19. Statut : **livrable T20 pour revue** (Agent A / médiateur / propriétaire).
Vérifié dans les sources le 19 déc. 2026. Tout ce qui n'est pas directement observé dans les sources ou dans l'IPA Husk 3.4 est marqué **unverified**. Rien ici n'a été exécuté sur un iPhone.

Rappel du ruling R4c (issue #1) : **toutes les fonctions de Husk vivent dans Note's**, y compris le choix par app « Moteur APK / Translation layer », en code et écrans natifs Note's. L'app/UI Husk ne se lance jamais, n'apparaît jamais, n'est jamais installée séparément ; aucun IPA Husk séparé n'est téléchargé. Périmètre actuel : T20 = documents seulement pour l'instant (le JIT est P0 au-dessus).

## 0. Sources lues

Husk upstream (`github.com/Leviidev/Husk`) :
- `README.md` ; `docs/00-architecture.md`, `01-licensing.md`, `02-jit-substrate.md`, `04-translation-layer.md`, `06-built-in-jit.md`.
- `src/app/project.yml` ; sources Swift de `main` : `QemuRunner.swift`, `Launcher.swift`, `GuestImage.swift`, `TranslationLayer.swift`, `TLUnityView.swift`, `ContentView.swift`, `SettingsTab.swift`, `ItemPages.swift`, `ImportView.swift`, `IncomingFiles.swift`, `Downloads.swift`, `PlayStoreManager.swift`, `WebApp.swift`, `SaveBackup.swift`, `PS4Library.swift`, `AppDiagnosis.swift`, `BootScreen.swift`, `HuskApp.swift`, `HuskAudio.swift`, `HuskKeyboard.swift`, `HuskGamepad.swift`, `HuskMetalPresenter.swift`, `VirtualPad.swift`, `Compatibility.swift`, `Springboard.swift`, `NativeSpringboard.swift`, `AppWindows.swift`, `SigningCertificate.swift`, `DiscoverTab.swift`, `GameLink.swift`, `ProfileView.swift`, `MassTest.swift` ; `TranslationLayer.swift` et `ApkMetadata.swift` (copies locales).
- API GitHub : arbre du dépôt au commit de release `acfd7bc` (3.4) et `main` (11 déc. 2026) ; notes de release 3.4 ; assets de la release `lineage-v2`.
- IPA Husk 3.4 (asset `711925305`, **142 303 569 o**, 505 entrées ZIP, 346 Mo décompressé) inspecté avec `zipfile`/`plistlib`.

Note's, branche `feat/apk-icons-pairing-jit` @ `a1d52d0` :
- `LiveContainerSwiftUI/StikKit/Views/ModernAnd200`→`ModernAndroidView.swift`, `AndroidLaunchViews.swift`, `Support/AndroidIconExtractor.swift`, `Support/ApkMetadata.swift`, `NotesModern/NotesAndroidHome.swift`, `SpringBoardAppsView.swift`, `Resources/universal.js` vs `husk-jit.js`, `JITExecution.swift`, `JITScriptMode.swift`, `ScriptStore.swift`, `OnDevicePairingService.swift`, `entitlements.xml`, `LiveProcess/Info.plist`, `LiveContainer/Info.plist`, `.github/workflows/build.yml`.

## 1. Inventaire des fonctions Husk + matrice de parité

Légende « Note's aujourd'hui » : **done** (présent et utilisable) / **partial** (une partie existe) / **missing** (absent) / **unverified** (annoncé, non prouvé sur appareil).

### 1.1 Moteurs et lancement

| Fonction Husk (source) | Ce que fait Husk | Note's aujourd'hui | Écart / notes |
|---|---|---|---|
| Choix de moteur par app (`Launcher.swift`: `LibraryItem`, `TLApp`; `TranslationLayer.swift`: `nativeEngine`) | Husk choisit/affiche le moteur (runtime natif si supporté, sinon invité Android) ; badge « opens inside Android » | **done** (choix utilisateur, R4c) : `AndroidRuntime` = `emulation` (« Moteur APK ») / `translation` (« Translation layer ») par app dans `Documents/Android/library.json` (`runtimeRaw`), sélecteur à l'import (`AndroidRuntimeChoiceSheet`) et dans la fiche (`AndroidAppDetailSheet`), libellés grille/menus | Le choix est fait par l'utilisateur (exigence propriétaire). L'auto-sélection Husk (`TLReport.nativeEngine`) n'est pas portée. Lancement réel : **missing** (`AndroidEngineFeature.isExecutionEnabled = false` → message honnête). |
| Moteur d'émulation : QEMU TCG in-process (`QemuRunner.swift`, `libqemu-aarch64-softmmu.dylib`, docs/00) | QEMU 10.0.12-utm en `-Dshared_lib=true` ; `qemu_init`/`qemu_main_loop`/`qemu_cleanup` sur pthread dédié (`-M virt -cpu cortex-a72 -smp 4 -accel tcg,tb-size=256,thread=multi,split-wx=on`) ; RAM invitée sondée, `virtio-balloon-pci`, `virtio-rng-pci`, `qemu-xhci` + `usb-tablet` + `usb-kbd`, `virtio-sound-pci` optionnel, série vers fichier, `-display none` + DisplayChangeListener | **missing** (seule la valeur d'enum + libellés) | Embarquer le dylib de 35,5 Mo + porter `QemuRunner` + ponts affichage/entrée/audio + fichiers invité. |
| Translation layer : runtime natif sans invité (`TranslationLayer.swift`, `TLUnityView.swift`, `src/translation-layer-next/*`, `src/translation-layer/*`) | Exécute le code arm64 de l'APK sur l'iPhone : Unity (IL2CPP), cocos2d-x, GameActivity (Minecraft), SDL3, GTA, UE4 (Vulkan/MoltenVK), Godot, NativeActivity, GameMaker, Java (DVM Husk via `java-runtime/`), Flutter. Loader + shim bionic + JNI + GLES via ANGLE + CoreAudio/CoreText/ImageIO/VideoToolbox/WebKit/Security | **missing** | Plus gros morceau : `translation-layer-next` 126 fichiers C (2,8 Mo), `translation-layer` 22 fichiers, `java-framework` 3 101 fichiers (12,2 Mo source), `java-runtime/` 84,3 Mo dans l'IPA. docs/04 (sept. 2026) dit « Nothing opens an app yet » ; le code de déc. 2026 (`TLUnityView.swift`, `TranslationLayer.swift`) décrit un runtime natif et les notes 3.4 annoncent 90–97 % de compatibilité (mesuré sur Mac). **Docs et code divergent ; unverified sur appareil.** |
| Diagnostics TL (`TLChecksView`, `TLCheck`, `husk-tl-probe.c`) | Rapport par app (moteur, ABI, libs, conflits de pages 16 Kio, `svc #0`, `tpidr`) et sonde appareil | **missing** | Diagnostic seulement ; priorité basse. |
| Couche PS4 (`libhuskps4.dylib`, `PS4Library.swift`, `src/translation-layer-next/husk-console-host.c`) | Cœur Bachata-S4 sur FEXCore en un dylib ; dossiers de jeux PS4 dans `Documents/PS4 Games` ; iOS 17.4+ | **out of scope (owner D2)** | 59,15 Mo, plus gros binaire de l'IPA Husk ; non embarqué (D2 : Android uniquement). |
| Runtime Java / Dalvik (`java-runtime/`, `husk-tl-dvm-*.c`) | Framework Java Husk (`husk-framework.dex`, `husk-framework-core.dex`, libcore, ICU, `framework-res.apk`, conscrypt, tzdata, art) pour apps Java pures, libGDX, plugins Flutter, Unity 6 | **missing** | 84,3 Mo décompressé / 42,7 Mo zippé ; ressources dans l'IPA. |
| Web apps Capacitor/Cordova/Ionic (`WebApp.swift`, `WebAppViews.swift`) | Sert le dossier web de l'APK depuis `capacitor://<package>/` en WKWebView ; pont Android injecté | **missing** | IN (D8, local). 31 Ko Swift. |
| Geode (mods Geometry Dash) (`Geode.swift`) | Mods Geode pour Geometry Dash sous translation layer | **missing** | IN (D8, local). Niche. |
| Lancement direct au tap (`Launcher.swift`, `ContentView.swift`, `ItemPages.swift`) | Tap dans la bibliothèque → surface plein écran, sans chrome Android ; moteur démarré sans écran technique | **partial** : tap → `AndroidLaunchView` en plein écran ; le coordinateur n'affiche que le message honnête ; étapes JIT + moteur déjà écrites derrière `isExecutionEnabled` | L'étape JIT (`enableJITIfNeeded()` via `JITExecution.run`) est prête mais inactive tant que `isExecutionEnabled == false`. |
| Écran de démarrage (`BootScreen.swift`, jalons de `QemuRunner`) | Progression plein écran, phrases, lignes de jalons du log série, option passer | **missing** | Remplace la ligne « Démarrage de l'app » quand le moteur tournera. |

### 1.2 Import, bibliothèque, fichiers et stockage

| Fonction Husk (source) | Ce que fait Husk | Note's aujourd'hui | Écart / notes |
|---|---|---|---|
| Formats d'import (`ImportView.swift`, UTI, `IncomingFiles.swift`) | APK, split APK (`.xapk`, `.apkm`, `.apks`), OBB / asset packs, dossiers PS4 ; sélecteur Fichiers, glisser-déposer, partage « Ouvrir dans Husk » ; UTI `com.android.package-archive`, `app.husk.xapk/apkm/apks` ; demande la destination (TL ou Android) à l'arrivée externe | **partial** : `AndroidImporter` importe `.apk/.xapk/.apkm/.apks` + `.obb` via `fileImporter` (UTType par extension) ; aucun type de document/UTI APK dans `Info.plist` → « Ouvrir dans Note's » depuis Fichiers **missing** ; pas de partage ; pas de question de destination (choix par app) | Ajouter UTI/types de documents APK/XAPK/APKM/APKS + gestion partage/ShareExtension. |
| Métadonnées + icônes APK (`ApkMetadata.swift`, `AndroidIconExtractor`, icône adaptative) | Parse `AndroidManifest.xml` binaire, label, package, icône de lanceur (adaptative fond/avant), rend l'icône | **done** : `ApkMetadata.swift` + `AndroidIconExtractor.swift` adaptés de Husk (GPL-2.0-or-later), extraction paresseuse, cache PNG `Documents/Android/Icons/` ; repli neutre avec initiale (plus de manette) ; badge APK dans l'icône en haut à gauche ; titres dans la grille SpringBoard (`SpringBoardAppsView`, `AndroidAppIconCell`) | Bon ; vérifié dans l'artefact CI. |
| Bibliothèque (`TranslationLayer.swift` `TranslationLayerStore`, `Launcher.swift`) | Un `report.json` par dossier TL ; filtres, recherche, récemment joués, artworks | **partial** : `Documents/Android/library.json` plat ; recherche de l'accueil SpringBoard sur les titres Android (nom ou package, grille visible même sans IPA — `184ab4e`) ; pas de tri, catégories, récemment joués | |
| Stockage partagé (`HuskBridgeFS.swift`, `TranslationLayer.sharedStorage`, `Downloads.swift`) | Données invitées dans le disque invité ; TL sous `Documents/TranslationLayer/<app>` ; `/sdcard` partagé = `Documents/Shared Storage` ; pont FS hôte↔invité | **missing** | `HuskBridgeFS.swift` = 95 Ko. |
| OBB (`HuskBridgeFS`, `Downloads`, `IncomingFiles`) | OBB/asset packs importés et poussés dans le stockage invité à l'installation | **partial** : `AndroidLibrary.attachOBB(named:)` copie l'OBB à côté des APK et marque `hasOBB` (par package / nom de fichier) ; pas de poussée invité | Association seulement. |
| Déduplication / suppression (`AndroidLibrary`) | Une entrée par app ; désinstallation retire app + données | **done** (`184ab4e`, built — awaiting device test T2) : dédup par `fileName` ; suppression unique `remove(id:)` qui retire fiche, icône, fichier importé et OBB orphelins (`obbFileNames`) ; copie d'import en arrière-plan (fichier `.part` + déplacement atomique, bandeau de progression) ; grille d'accueil visible même sans IPA | OBB toujours non poussés dans un invité (ligne OBB). |
| Fichiers entrants d'autres apps (`IncomingFiles.swift`) | Copie dans son dossier, rassemble APK de base + splits, demande la destination | **missing** | |
| Téléchargements depuis un lien (`Downloads.swift`, `DownloadsTab.swift`) | Un fichier ou un dossier servi (reprise Range, URLSession arrière-plan, Live Activity), APK ajouté à la bibliothèque | **missing** | **En attente de la réponse propriétaire (D8).** |
| Discover / dépôts (`DiscoverTab.swift`, `AppSource.swift`) | Sources d'apps alternatives, installation dans Android | **missing** | **En attente de la réponse propriétaire (D8).** |
| Play Store (`PlayStoreManager.swift`, `PlayAPI.swift`, `GoogleSignInSheet.swift`) | Connexion Google, recherche, téléchargements Play, installations | **missing** | Compte Google / API Play : **en attente de la réponse propriétaire (D8)**. |
| Onglet Fichiers (`FilesTab.swift`, `HuskFilePicker.swift`, `libFilePickerFix.dylib`) | Parcourir fichiers app/partagés ; contournement du picker pour installations signées certificat | **missing** (Note's a `UIDocumentPickerViewController+CopyWorkaround.swift`) | |

### 1.3 Affichage, entrée, audio, clavier, fenêtres

| Fonction Husk (source) | Ce que fait Husk | Note's aujourd'hui | Écart / notes |
|---|---|---|---|
| Affichage QEMU (`husk-display.c`, `husk-display-gl.c`, `HuskMetalPresenter.swift`, `HuskMetalView.swift`, `HuskGLView.swift`, `Shaders.metal`) | `DisplayChangeListener` enregistré par l'app ; `dpy_gfx_switch`/`dpy_gfx_update` ; blit logiciel vers `CAMetalLayer`, ou texture Metal pour virgl ; `virtio-gpu-gl-pci` si GL prouvé, sinon `virtio-gpu-pci` (rastérisation logicielle) | **missing** | `husk-display.c` 13,9 Ko + `husk-display-gl.c` 28,4 Ko + Swift 34 Ko + shader Metal. |
| Affichage runtime natif TL (`TLUnityView.swift` `TLUnityUIView`, `TLScreenView.swift`) | Un `CAMetalLayer` par jeu ; ANGLE/EGL sur Metal ; rendu sur thread du jeu ; Vulkan via MoltenVK pour UE4 ; overlay fps/ms | **missing** | ANGLE (`libANGLE-shared.dylib` 5,3 Mo) + MoltenVK (4,9 Mo) dans l'IPA Husk. |
| Tactile (`QemuRunner`, `husk-display*.c`, `TLUnityView.swift`, `VirtualPad.swift`) | QEMU : `qemu_input_queue_abs`/`btn`/`sync` sur `usb-tablet` (absolu) ; TL : coordonnées pixel Android, multi-touch, ids stables ; VirtualPad à l'écran | **missing** | |
| Clavier / IME (`HuskKeyboard.swift`, `TLUnityView`) | Clavier matériel HID → codes QEMU ; `UIKeyInput` à l'écran ; gestionnaires par moteur TL ; insets Flutter/Java | **missing** | |
| Manettes (`HuskGamepad.swift`) | GameController → `husk_gamepad_*` : boutons, sticks, gâchettes, croix (style Xbox), 4 emplacements | **missing** | `GCSupportedGameControllers` déjà dans l'Info.plist de Note's. |
| Audio (`HuskAudio.swift`, `husk-audio.c` ; TL `husk-tl-audio.c`, `stb_vorbis.inc`) | QEMU : `-audiodev husk` → `AVAudioEngine` `AVAudioSourceNode` 48 kHz stéréo s16 ; TL : CoreAudio/AudioToolbox + ogg | **missing** | |
| Fenêtres / multitâche (`AppWindows.swift`, `TLWindowHost`) | Fenêtre flottante par app, réduire/agrandir, redimensionner | **missing** (Note's a son propre multitâche d'apps iOS) | |
| Presse-papiers, notifications… | (non audité dans les fichiers lus) | **missing** | **unverified** |

### 1.4 Installation, JIT, appairage, diagnostics, réglages

| Fonction Husk (source) | Ce que fait Husk | Note's aujourd'hui | Écart / notes |
|---|---|---|---|
| Méthodes JIT (`JITSetup.swift`, `JITBootstrap.swift`, `JITBuiltIn.swift`, docs/06) | Auto (StikDebug → TrollStore → StikJIT intégré), hand-off StikDebug, TrollStore `apple-magnifier://enable-jit`, StikJIT intégré (iOS 26+, extension `HuskJITHelper` @ `com.apple.ar.viewer` + `StikJIT.framework` + `husk-jit.js` ; attache, poll `CS_DEBUGGED`, détache) | **partial** : StikKit (StikDebug) : `JITExecution.run` (attacher/détacher, callback script JS via `RunJSViewModel`), `JITScriptMode` (Auto / Forcer universal.js / Forcer legacy.js) + `JITDiagnostics` ; `JITEnablerType` externe pour apps iOS hébergées ; « Activer le JIT pour Note's » dans Outils | Pour QEMU, Note's doit obtenir une région RX 256 Mio via débogueur pendant que le script sert `brk #0xf00d` (`JIT26PrepareRegion` : `_M<size>,rx` + écritures par pages de 16 Kio). `Resources/universal.js` a déjà les mêmes fonctions JIT26* que `husk-jit.js`. Husk utilise une extension d'aide car « un processus ne peut pas se déboguer lui-même de façon synchrone ». **Capacité du chemin Note's in-process : unverified.** |
| JIT-less « Play without JIT » (`JITLess.swift`, `SigningCertificate.swift`) | Signe les libs converties avec le certificat de sideload de l'utilisateur (p12 ou SideStore/AltStore via `husk://certificate`) | **partial/autre** : LiveContainer a déjà la signature JIT-Less pour apps iOS invitées (zsign) ; non branchée sur un runtime Android | |
| Appairage on-device (`JITPairing.swift`, `rppairing-ios`) | iOS 27+ : PairableHost + Bonjour `_remotepairing-pairable-host._tcp` ; tâche de traitement continu `com.husk.app.pairing.*` ; délai 5 min ; `Documents/StikJIT/pairingFile.plist` | **done** (implémentation Note's différente) : `OnDevicePairingService` (iOS 27+, `DNSServiceRegister`, PIN, délai 300 s, tâche d'arrière-plan), `PairingFileStore` validé + import SideStore + open-in | **Validé sur appareil par le propriétaire (~10:00 UTC).** Pas besoin de porter celui de Husk. |
| Boucle locale LocalDevVPN (`JITSetup.swift`) | Ouvre LocalDevVPN, retour par schéma d'URL ; DDI téléchargé/monté/vérifié ; reset DDI après MAJ iOS | **done** (StikKit) : `LocalDevVPNManager` (`localdevvpn://enable?scheme=<notes>`), `DeveloperDiskImageService`, `TunnelManager` sur 10.7.0.1, Clash Mi + `loopback.yaml` en repli | LocalDevVPN redevenu méthode principale (R3). |
| Fichiers firmware/invité | UEFI vars, disques seed, noyau dans l'IPA ; disque système LineageOS et snapshot pré-démarré téléchargés au 1er lancement depuis la release GitHub `lineage-v2` | **missing** | Voir tailles §2.5 et risque n°1. |
| Snapshots (`QemuRunner.swift`, `GuestImage`) | Sauvegarde auto de l'état VM une fois Android stabilisé ; restauration ~9 s sur Mac contre 5–12 min à froid ; oublier/refaire | **missing** | |
| Réglages invité Android (`SettingsTab.swift`) | Rendu (GPU/logiciel), son + périphérique, rotation, résolution, réseau, auto-save, snapshot, démarrage auto d'Android, MAJ boot | **missing** | |
| Réglages par app (`TLAppSettings.swift`, `Compatibility.swift`) | Surcharges par app (fenêtre/plein écran, tweaks de compatibilité, options moteur) ; liste de compatibilité (itslevii.dev) | **missing** | |
| Diagnostic d'app / crash (`AppDiagnosis.swift`, `CrashReport.swift`) | Vérifs avant lancement (badAPK, CPU non supporté, splits manquants…) et lecture des logs en phrases ; rapports de crash | **missing** | |
| Logs / console (`HuskLog.swift`, `ConsoleUI.swift`) | os_log + console in-app | **done/partial** (Note's) : `LogManager.shared`, `ConsoleLogsView`, Outils › Console | Réutiliser la console Note's pour les logs moteur. |
| Test de masse (`MassTest.swift`) | Lancements automatiques par lot avec rapports | **missing** | Outil QA interne ; optionnel. |
| Sauvegarde de parties (`SaveBackup.swift`) | Export/import zip des sauvegardes par jeu avec manifeste | **missing** | |
| Écran d'accueil (`Springboard.swift`, `NativeSpringboard.swift`) | Accueil style Husk 3.5, fonds d'écran, icônes, recherche, apps Android dans la grille | **done/autre** : Note's a déjà son accueil SpringBoard (`SpringBoardAppsView`, `NotesModern`) avec titres Android dans la grille | L'écran Husk n'est pas à cloner (critère 9 : les fonctions vivent dans les écrans Note's). |
| Compte / profil / showcase / FAQ / onboarding (`Account.swift`, `ProfileView.swift`, `Showcase.swift`, `FAQTab.swift`, `OnboardingView.swift`, `StoreView.swift`) | Compte Husk (itslevii.dev), artworks depuis GitHub, pages store `husk://game/<package>`, onboarding, FAQ | **missing** | **OUT (D8)** pour les services en ligne de marque Husk (compte, showcase, itslevii.dev) ; onboarding/FAQ à réécrire en écrans Note's si utile. |
| Liens profonds / App Clip (`HuskApp.swift`, `GameLink.swift`, `AppClip.swift`) | `husk://open_app?...`, `husk://game/<package>`, `husk://certificate`, clip écran d'accueil | **missing** | Note's a `notes://` + liens d'appairage seulement. |
| Arrière-plan / keep-alive | `UIBackgroundModes: audio` ; tâches de traitement continu iOS 26 pour appairage/téléchargements ; Live Activities | **done/autre** : Note's `UIBackgroundModes` inclut `audio`, `location`, `processing` ; `BackgroundAudioManager`, `DebugKeepAliveLease` ; pas de Live Activity (shim no-op) | |

### 1.5 Contenu réel de l'IPA Husk 3.4 (vérifié, tailles)

`Husk.ipa` = 142 303 569 o sur disque ; 505 entrées ZIP ; **346,00 Mo décompressé**, 142,18 Mo zippé.

| Composant | Décompressé | Zippé |
|---|---:|---:|
| `Frameworks/` total | 108,14 Mo | 40,56 Mo |
| — `libqemu-aarch64-softmmu.dylib` | 35,54 Mo | 7,06 Mo |
| — `libhuskps4.dylib` (PS4, FEXCore) | 59,15 Mo | 28,62 Mo |
| — `libANGLE-shared.dylib` | 5,30 Mo | 1,65 Mo |
| — `MoltenVK.framework` | 4,88 Mo | 1,47 Mo |
| — `StikJIT.framework` (helper seulement) | 3,20 Mo | 1,74 Mo |
| — `libFilePickerFix.dylib` | 0,08 Mo | 0,01 Mo |
| `java-runtime/` (DVM/Java : libcore, ICU, `framework-res.apk`, `husk-framework.dex`, conscrypt, tzdata, art) | 84,30 Mo | 42,73 Mo |
| `android-system/` (polices 27,07 Mo, cacerts…) | 27,93 Mo | 14,66 Mo |
| Fichiers de boot : `vmlinuz-virt` | 10,35 Mo | 10,26 Mo |
| — `initramfs-virt` | 9,39 Mo | 9,34 Mo |
| — `edk2-aarch64-code.fd` (UEFI) | 67,11 Mo | 0,88 Mo |
| — seeds `lineage-efi-vars-seed.fd` + `lineage-vdb-seed.qcow2` | 0,39 Mo | ~0 |
| — `pc-bios/` (efi/pxe pour `-M virt`) | 1,64 Mo | 1,63 Mo |
| `PlugIns/` : `HuskJITHelper.appex` + `HuskDownloadsWidget.appex` | 0,39 Mo | 0,07 Mo |
| Exécutable `Husk` | 18,06 Mo | 4,71 Mo |
| `Assets.car` | 16,99 Mo | 16,73 Mo |
| `husk-jit.js` | 6 652 o | — |
| **Pas dans l'IPA** : disque système LineageOS `vda-v12.qcow2` (2 057,6 Mo) et snapshot pré-démarré `vdb-snapshot-v10.qcow2.gz.00/.01` (1 092,6 + 1 091,5 Mo) | — | — |

Release `lineage-v2` (API GitHub) : `manifest.json` 456 o ; `vda-v10.qcow2` 1 171,0 Mo ; `vda-v11.qcow2` 1 187,6 Mo ; `vda-v12.qcow2` 2 057,6 Mo ; `vdb-snapshot-v10.qcow2.gz.00` 1 092,6 Mo ; `.01` 1 091,5 Mo. `GuestImage.swift` (main) télécharge `vda-v12` et, par défaut, le snapshot pré-démarré.

Info.plist Husk 3.4 : `com.husk.app`, 3.4 (149), MinimumOSVersion 15.5, schéma `husk`, `UIBackgroundModes: audio`, `NSBonjourServices: _remotepairing-pairable-host._tcp, _remotepairing._tcp`, `UIFileSharingEnabled`, `LSSupportsOpeningDocumentsInPlace`, `NSSupportsLiveActivities`, UTI `com.android.package-archive`, `app.husk.xapk/apkm/apks`.

## 2. Plan d'intégration : embarquer le runtime Husk dans l'IPA Note's

### 2.1 Composants réutilisés et embarquement

Note's est construit non signé par GitHub Actions `macos-26`, puis re-signé par SideStore/AltStore à l'installation — même modèle que Husk (GPL-2.0-or-later, IPA sideloadée).

| Composant (Husk 3.4 ou main) | Taille | Embarquement dans l'IPA Note's | Liaison / chargement |
|---|---:|---|---|
| `libqemu-aarch64-softmmu.dylib` | 35,5 Mo | `Payload/LiveContainer.app/Frameworks/` (Copy Files / Embed Frameworks, install name `@rpath/…`), signé avec l'app ; `LD_RUNPATH_SEARCH_PATHS` contient déjà `@executable_path/Frameworks` | lié (`-lqemu-aarch64-softmmu` ou dlopen + dlsym `qemu_init`/`qemu_main_loop`/`qemu_cleanup`) ; patchs QEMU : UTM `qemu-10.0.12-utm` + patch Husk 107 Ko + `husk-qemu-ios-jit.patch` 3 Ko + affichage/audio/balloon/snapshot ; à rebuild iOS arm64 `-Dshared_lib=true` |
| `libANGLE-shared.dylib` | 5,3 Mo | `Frameworks/`, embarqué **sans liaison** (`link: false`) | `dlopen("@rpath/libANGLE-shared.dylib")` par QEMU au démarrage GL et par TL (EGL/GLES sur Metal) |
| `MoltenVK.framework` | 4,9 Mo | `Frameworks/`, embarqué sans liaison | ouvert par chemin par TL pour Unreal/Vulkan |
| `java-runtime/` | 84,3 Mo (42,7 zippé) | ressources de l'app (ou décompressé/copié dans `Documents` au 1er lancement si un emplacement inscriptible est nécessaire) | lu par le runtime DVM/Java (libs ELF + dex/jars, non liés) |
| `android-system/` (polices, cacerts) | 27,9 Mo | ressources de l'app | lu par TL (Flutter a besoin des polices + cacerts) |
| Boot : `vmlinuz-virt`, `initramfs-virt`, `edk2-aarch64-code.fd`, seeds, `pc-bios/` | ~22 Mo décompressé | ressources de l'app (`-L <bundle>/pc-bios` ; seeds copiés dans `Documents` au 1er lancement comme `GuestImage`) | lus par QEMU |
| `vda-v12.qcow2` (système LineageOS) | 2 057,6 Mo | **pas dans l'IPA Husk 3.4** (téléchargé au 1er lancement par Husk) ; l'embarquer ajouterait ~2 Go (delta zippé exact **unverified**) | écrit/lu par QEMU (`vda`) |
| Snapshot pré-démarré `vdb-snapshot-*` | 2 184,1 Mo (optionnel) | téléchargé par Husk ; embarquer ajouterait ~2 Go | restauré dans `vdb` (`huskvmstate`) |
| `husk-ios-jit.c` + `husk-brk.S` | 37 Ko + 3 Ko | compilés dans l'app (ou le dylib QEMU) | allocation RX unique (`brk #0xf00d`) + alias RW `vm_remap` |
| `husk-jit.js` | 6,7 Ko | ressource ; **équivalent existant** : `Resources/universal.js` (9,8 Ko) a les mêmes fonctions JIT26Detach/JIT26PrepareRegion/JIT26NewBreakpoints | script du débogueur pour `brk #0xf00d` ; passable via `scriptData`/mode forcé |
| `StikJIT.framework` + `HuskJITHelper.appex` | 3,2 Mo + 0,15 Mo | seulement si Note's choisit le modèle extension d'aide (MPL-2.0 ; même point d'extension `com.apple.ar.viewer` que `LiveProcess`) | Note's a déjà StikKit (idevice, `JITExecution`) → probablement inutile |
| `libFilePickerFix.dylib` | 0,08 Mo | optionnel (Note's a déjà son contournement) | |
| `libhuskps4.dylib` | 59,15 Mo | seulement si PS4 est dans le périmètre | dlopen par l'hôte console |
| Sources Husk (Swift/C, GPL-2.0-or-later) : `QemuRunner` 99 Ko, `HuskBridgeFS` 95 Ko, `TLUnityView` 61 Ko, `GuestImage` 56 Ko, `HuskMetalPresenter`, `HuskAudio`, `HuskKeyboard`, `HuskGamepad`, `VirtualPad`, `AppWindows`, `TranslationLayer`, `WebApp`, `Geode`, `SaveBackup`, `AppDiagnosis`, `Compatibility`, `JIT*` ; C : `translation-layer-next` (126 fichiers, 2,8 Mo), `translation-layer` (22 fichiers, 0,67 Mo), `ios-jit` (13 fichiers, 0,12 Mo), `java-framework` (3 101 fichiers, 12,2 Mo) | ~14 Mo Swift + ~4 Mo C/Java source | portés dans les cibles Note's en **écrans/code natifs Note's** (aucune UI/marque Husk, crédits seulement) | compilés dans `LiveContainer`/`LiveContainerSwiftUI` ou un nouveau framework Note's |
| `rppairing-ios` (`libhusk_rppairing.a`) | petit | **pas nécessaire** : `OnDevicePairingService` + `PairingFileStore` de Note's couvrent l'appairage (validé sur appareil) | |

Options de build/CI (à décider, voir risques) :
1. Porter les scripts de build Husk (`scripts/fetch_sources.sh`, `build_ios.sh`, `ci_build.sh`, `build_angle_ios.sh`, `build_moltenvk_ios.sh`, `build_java_runtime.sh`, `build_android_system.sh`, `fetch_phase0_guest.sh`, `fetch_phase1_guest.sh`) dans la CI Note's (meson/ninja/qemu-img/Rust cross ; build long ; **unverified** que ça tienne dans le timeout de 30 min des runners `macos-26`).
2. Épingler les artefacts préconstruits Husk (release propre ou vendoring avec SHA-256 vérifié en CI) et les embarquer au build dans l'IPA. L'IPA livré reste autonome (rien n'est téléchargé sur le téléphone). Obligations GPL-2.0 : sources exactes (commit Husk `acfd7bc` + patchs) — `docs/LICENSES.md` (T18). La CI Note's retire `SideStoreSupport.framework` avant le zip : les nouveaux frameworks/dylibs doivent être conservés et avoir un `Info.plist` valide (Husk crée un `Info.plist` minimal pour `StikJIT.framework` car `installd` refuse un framework sans Info.plist).
3. Disque système LineageOS / snapshot : voir risque n°1 (taille).

### 2.2 Démarrage depuis Note's

- **In-process dans l'app Note's**, exactement comme Husk : pas de processus enfant sur iOS. QEMU tourne sur son pthread (`qemu_init` → `qemu_main_loop`, sans retour jusqu'à l'arrêt de l'invité) ; `AndroidLaunchView` (plein écran) héberge la vue d'affichage (équivalent `TLUnityUIView`/`HuskMetalView`). Note's ne peut pas utiliser `LiveProcess` ni une extension pour le moteur (une extension ne peut pas dessiner la surface du jeu) ; l'extension ne sert qu'au self-JIT (`HuskJITHelper`), si le chemin in-process de Note's ne marche pas.
- **Un seul moteur chargé par lancement** (docs/04 Husk : QEMU GPLv2 et le translation layer ne doivent pas être combinés dans un même processus ; Husk prévoit de dlopen l'un ou l'autre par lancement). Le choix par app « Moteur APK / Translation layer » correspond : avant de lancer, Note's charge la bibliothèque du moteur choisi. Changer de méthode exige un arrêt propre (QEMU ne revient pas de `qemu_main_loop` → **unverified** ; probablement relance d'app ou second processus — décision de design). `AndroidLaunchView` est le bon endroit : écran de boot, surface de jeu, VirtualPad, menu en jeu.
- **Flux de lancement quand activé** (`AndroidLaunchCoordinator.run()`) :
  1. méthode = `entry.runtime` (`emulation` / `translation`) ;
  2. substrat JIT : attacher le débogueur + script servant `brk #0xf00d`, réclamer la région RX via `husk-ios-jit.c`, alias RW via `vm_remap` (ou `dynamic-codesigning` MAP_JIT si honoré) ;
  3. `emulation` : démarrer/restaurer QEMU avec l'invité (boot à froid avec écran de boot ou snapshot), installer APK + splits + OBB dans l'invité via le pont de commandes (port 5599), lancer la surface de l'app ;
  4. `translation` : rapport `husk-tl-scan` → `nativeEngine` → le runtime natif TL charge dex/`.so` arm64 de l'APK dans l'arène JIT, dessine dans `TLUnityUIView` (ANGLE sur Metal) ; chemin `java-runtime`/DVM pour les apps Java ;
  5. l'activation JIT reste une étape du lancement (déjà écrite derrière le drapeau) ; le chemin JIT-less peut réutiliser la signature existante de Note's.
- **Extension d'aide** : si l'attache in-process de Note's ne peut pas servir le script pendant que le moteur tourne (raison Husk : « un processus ne peut pas se déboguer lui-même de façon synchrone »), ajouter une extension d'aide (`com.apple.ar.viewer`, comme `LiveProcess` de Note's) avec `StikJIT.framework` (MPL-2.0) ou le code StikKit, lancée par `NSExtension` comme `JITBuiltIn.swift`, en passant PID + pairing file + script.

### 2.3 Contraintes JIT, mémoire, entitlements

- Husk `Husk.entitlements` : `get-task-allow`, `dynamic-codesigning`, `com.apple.developer.kernel.increased-memory-limit`, `com.apple.developer.kernel.extended-virtual-addressing`. `package_ipa.sh` signe ad-hoc avec ces entitlements ; `dynamic-codesigning` est retiré pour TrollStore `.tipa` (interdit sous PPL/TXM). Note's `entitlements.xml` : `get-task-allow`, `increased-memory-limit`, **pas** `dynamic-codesigning`, **pas** `extended-virtual-addressing`. Note's est construit non signé (`CODE_SIGNING_REQUIRED=NO`) et re-signé par SideStore : que le sideloader garde `increased-memory-limit`/ajoute `extended-virtual-addressing` est **unverified**.
- Chemins JIT pour QEMU TCG : (a) région RX accordée par le débogueur via `brk #0xf00d` (unique ; `tb-size=256` Mio = 16 384 pages de 16 Kio touchées par le script — Husk docs : 749 ms pour 256 Mio sur iPhone18,1 / iOS 27.0) ; (b) `dynamic-codesigning` MAP_JIT si honoré. Sans l'un ou l'autre, QEMU ne peut pas exécuter le code TCG → le moteur ne démarre pas.
- Mode JIT-less : QEMU a besoin du JIT de toute façon ; TL peut utiliser la signature JIT-less de Husk (certificat utilisateur dans le Keychain, p12 ou hand-off SideStore).
- Mémoire : Husk sonde la mémoire libre et l'espace d'adressage ; RAM invitée par défaut (snapshot) = 4096 Mio (boot à froid : 1024 Mio en profil phase 0) ; RAM file-backed si la mémoire libre le permet ; `virtio-balloon-pci` pour récupérer. `extended-virtual-addressing` nécessaire au-delà de ~4 Go (RAM invitée + double mapping RW/RX) ; Husk dit ne pas en dépendre (sonde et réduit). Jetsam : `increased-memory-limit`.
- Version iOS : dylib QEMU `minos 16.0` (docs/00) ; Husk cible 15.5 ; Note's `IPHONEOS_DEPLOYMENT_TARGET = 15.0` → soit monter le minimum à 16.0 (ou 16.0+ avec gardes `@available` et dylib weak-linké), soit accepter que l'ouverture d'Android échoue sur iOS 15.
- Clés Info.plist à ajouter : UTI APK (open-in) ; le reste (réseau local, orientations, `audio`) est déjà là.

### 2.4 Ce que l'UI Note's remplace de l'UI Husk

| UI Husk | Remplacement Note's (natif, existant ou à étendre) |
|---|---|
| `ContentView`/`HomeView`/`Launcher` (grille bibliothèque) | Accueil SpringBoard Note's (`SpringBoardAppsView`) avec `AndroidAppIconCell` dans la même grille + `ModernAndroidView` (Réglages › Android) |
| `ItemPages` (page app : Play/Open, faits, réglages, désinstaller) | `AndroidAppDetailSheet` (sélecteur de méthode, infos, partager, supprimer, Lancer) + une section équivalent `tlAppSettings` à ajouter |
| `BootScreen` + jalons `QemuRunner` | Étapes `AndroidLaunchView` (`jitState`, `engineState`, `launchState`) + écran de boot/progression Note's |
| `TLUnityView`/`HuskGLView` + `HuskMetalPresenter` (surface de jeu) | `AndroidLaunchView` plein écran / nouvelle vue hôte de jeu présentant le `CAMetalLayer` / vue Metal du jeu |
| `VirtualPad`, `HuskGamepad`, `HuskKeyboard`, `AppWindows` | nouveaux overlays Note's (même mécanisme) ; Note's a déjà son multitâche d'apps iOS |
| `ConsoleUI`/logs | `ConsoleLogsView` + `LogManager` (Outils › Console) |
| `SettingsTab` (rendu, résolution, son, snapshot, mode GPU, méthode JIT…) | `ModernSettingsView` + `ModernAndroidView` + `ModernStikToolsView` (section JIT avec `JITScriptMode` + diagnostics) |
| `ImportView`/`IncomingFiles`/`Downloads`/`Play`/`Discover`/`FilesTab` | Import Note's (`AndroidImporter`, `AndroidRuntimeChoiceSheet`) + types de documents APK/partage à ajouter ; écrans download/Play/Discover/Fichiers à décider au périmètre |
| `ProfileView`/`Account`/`Showcase`/pages store/`husk://game/...` | UI propre Note's ou abandon (marque/services) : décision de périmètre |

### 2.5 Delta de taille (chiffres réels)

- IPA Note's aujourd'hui : ~27,7 Mo (asset 2.5.4 : 27 682 026 o) ; binaire `LiveContainerSwiftUI.framework` ~49,7 Mo décompressé.
- IPA Husk 3.4 : **142,3 Mo** sur disque (346 Mo décompressé), dont :
  - runtime Android seul sans PS4 : 142,3 − 28,6 (`libhuskps4.dylib` zippé) ≈ **113,7 Mo** (avant retrait des assets/marque Husk et ajout du code Note's) ;
  - somme des composants embarqués (zippés) : QEMU 7,06 + ANGLE 1,65 + MoltenVK 1,47 + java-runtime 42,73 + android-system 14,66 + boot (noyau 10,26 + initrd 9,34 + edk2 0,88 + seeds ~0 + pc-bios 1,63) ≈ **89,7 Mo** en plus des 27,7 Mo de Note's → **IPA ~117 Mo** avec tout le runtime, hors disque système LineageOS ;
  - disque système `vda-v12.qcow2` = **2 057,6 Mo** (qcow2 à clusters compressés — le re-zipper peut ou non réduire : **unverified**) ; snapshot pré-démarré = **2 184,1 Mo** (gzip). Ni l'un ni l'autre n'est dans l'IPA Husk 3.4 (téléchargés au 1er lancement).
  - Conséquence : « embarqué, pas téléchargé » (R4c) avec tout = **~117 Mo sans l'invité** et **~2,1–4,3 Go avec disque + snapshot**. Limite asset GitHub 2 GiB, limites artefact CI, téléchargement/installation SideStore et stockage iPhone rendent le multi-Go douteux → **décision explicite propriétaire/médiateur** : embarquer le runtime (~117 Mo) et garder le disque invité en téléchargement 1er lancement documenté (hébergé hors GitHub), et/ou livrer d'abord le translation layer (pas d'invité pour les moteurs supportés) avec l'invité d'émulation récupéré une fois ; ou accepter un gros IPA. Aucune décision n'est prise ici.

### 2.6 Alertes licence (pas un avis juridique)

- Husk : **GPL-2.0-or-later** ; lie QEMU (GPLv2) → œuvre combinée GPLv2. Sources/patchs publics (`github.com/Leviidev/Husk`, 3.4 `acfd7bc` ; main 11 déc. 2026).
- QEMU 10.0.12-utm : **GPL-2.0** (le code app UTM est Apache-2.0 et ne doit PAS être copié ; seulement le fork QEMU + idées de build).
- ANGLE : BSD-3-Clause ; MoltenVK : Apache-2.0 ; `StikJIT.framework` : MPL-2.0 (compatible GPL) ; idevice/crates Rust : MIT/Apache-2.0/BSD/ISC ; wrapper rppairing : GPL-2.0-or-later.
- translation layer : `src/translation-layer*` Husk GPL-2.0-or-later, évite ATL/AOSP ; `java-runtime`/DVM contient des pièces dérivées AOSP (Apache-2.0 / GPLv2+CE) — docs/04 dit qu'une décision de licence est nécessaire avant le jalon 2 (entrée ART) et suggère GPLv3 ou builds séparés dlopen.
- Note's combine aujourd'hui **LiveContainer (GPL-3.0)**, **StikKit dérivé StikDebug (AGPL-3.0)** et désormais un **dylib QEMU GPLv2-only** → GPLv2-only + GPLv3/AGPLv3 dans un même programme = incompatibilité connue (docs/01 Husk cite le cas Apache-2.0 vs GPLv2 ; GPLv2-only vs GPLv3 est la même classe). Atténuation Husk : dylibs dlopen séparés, un seul chargé par lancement — question légale non tranchée. À porter dans `docs/LICENSES.md` (T18) : liens sources exacts Husk/QEMU, patchs, position œuvre combinée. **Signalé, pas caché.**

## 3. Risques et inconnues

| # | Risque / inconnue | Preuve | Statut |
|---|---|---|---|
| 1 | **Explosion de taille** : embarquer le disque système LineageOS (2,06 Go) + snapshot (2,18 Go) → IPA multi-Go ; conflit R4c « embedded, not fetched » vs design Husk (téléchargement 1er lancement depuis GitHub `lineage-v2`). | vérifié dans `/tmp/husk.ipa` (pas de `vda-*.qcow2`) + tailles assets `lineage-v2` | **vérifié** (décision requise) |
| 2 | **Self-JIT QEMU dans le processus Note's** : région RX unique de 256 Mio accordée par débogueur servant `brk #0xf00d` (`JIT26PrepareRegion`). Note's a `JITExecution` + `universal.js` (mêmes fonctions JIT26*) mais pas d'extension d'aide ; Husk utilise `HuskJITHelper` + `StikJIT.framework` car « un processus ne peut pas se déboguer lui-même de façon synchrone ». | docs/02, docs/06, `JITBuiltIn.swift`, `universal.js` vs `husk-jit.js` | **unverified** (verrou clé) |
| 3 | **Entitlements mémoire/adressage** : Husk embarque `dynamic-codesigning`, `increased-memory-limit`, `extended-virtual-addressing` ; Note's a seulement `get-task-allow` + `increased-memory-limit`, re-signé par SideStore ; RAM invitée par défaut 4096 Mio. | `Husk.entitlements`, `entitlements.xml`, `QemuRunner.swift` | **unverified** |
| 4 | **Reproductibilité du build QEMU en CI Note's** : QEMU 10.0.12-utm + patchs Husk (107 Ko) + allocateur split-W^X + changements affichage/audio/balloon/snapshot ; deps croisées (glib, pixman, libffi, libucontext, libslirp) ; runner `macos-26` 30 min ; minos 16.0 vs cible 15.0. | docs/00, `project.yml`, `patches/` | **unverified** |
| 5 | **Maturité du translation layer** : docs/04 (sept. 2026) expérimental, « Nothing opens an app yet » ; code déc. 2026 décrit un runtime natif pour Unity/cocos/Minecraft/SDL3/UE4/GTA/Godot/NativeActivity/GameMaker/Java/Flutter ; notes 3.4 : 90–97 % (Mac). ~126 fichiers C + java-framework 3 101 fichiers. | docs/04, `src/translation-layer-next/*`, notes 3.4 | **unverified sur appareil ; docs périmées** |
| 6 | **Compatibilité licence** : QEMU GPLv2 + LiveContainer GPL-3.0 + StikKit AGPL-3.0 ; atténuation dlopen séparé non tranchée ; obligations de source GPL/AGPL. | docs/01, `LICENSES.md` (T18) | **signalé** |
| 7 | **Un seul moteur par processus** : QEMU ne revient pas de `qemu_main_loop` ; changer « Moteur APK » ↔ « Translation layer » dans une même session et le mélange GPLv2/Apache-2.0 exigent probablement des chargements séparés + arrêt propre/relance. | docs/00, docs/04, `QemuRunner.swift` | **unverified** |
| 8 | **Périmètre** : tranché par D2/D8 (mediateur.md v2) — Android uniquement, PS4 hors périmètre ; IN local (import/OBB/sauvegardes/manette/clavier/audio/fenêtres/web apps/Geode/diagnostics) ; OUT services en ligne de marque Husk (compte, showcase, itslevii.dev) ; Play Store, Discover, Téléchargements en attente propriétaire (D8). | mediateur.md v2 §3/§14 | **résolu (D2/D8), sauf Play/Discover/Downloads** |
| 9 | **Packaging sideloader** : Note's retire `SideStoreSupport.framework` ; nouveaux frameworks/dylibs à embarquer avec Info.plist et à survivre à la re-signature SideStore ; CI non signée vs IPA Husk signée ad-hoc avec entitlements. | `build.yml`, `package_ipa.sh`, docs/06 | **unverified** |
| 10 | **Android invité sur appareil** : boot à froid 5–12 min TCG (docs Husk), restauration snapshot ~8,8 s sur Mac, 2 FPS en rendu logiciel précoce, mode GPU (`virtio-gpu-gl-pci`) seulement « prouvé sur appareil », virtio-snd optionnel. | `QemuRunner.swift`, `GuestImage.swift` | **unverified** |

## 4. Jalons proposés (chacun avec une preuve / test d'acceptation)

Rien n'est « Done » sans preuve CI ou appareil du propriétaire (règle README).

- **M0 (maintenant, docs seulement)** : matrice + plan postés dans `docs/LOG.md` et ce fichier ; Agent A relit par rapport à Husk upstream ; médiateur/propriétaire tranchent périmètre (PS4/Play/compte/downloads ?), hébergement de l'image invitée (embarquer vs téléchargement 1er lancement), position licence. Aucun code moteur avant cette revue (R4c).
- **M1 — Substrat compilé et embarqué** : obtenir `libqemu-aarch64-softmmu.dylib` (build depuis les patchs épinglés Husk ou préconstruit vérifié), `libANGLE-shared.dylib`, `MoltenVK.framework` ; les embarquer dans l'IPA Note's via CI ; traiter minos 16.0 ; signer ad-hoc ; sonde `dlopen`. Preuve : CI verte sur le SHA exact ; l'IPA contient les 3 binaires arm64 iOS et `otool -L`/codesign OK ; sur appareil, log « engine libraries loaded ».
- **M2 — Substrat JIT dans Note's** : région RX unique (256 Mio) accordée via script débogueur (`brk #0xf00d`, `JIT26PrepareRegion`), par l'attache+script in-process de Note's ou une extension d'aide ; alias RW `vm_remap` ; auto-test qui écrit et exécute du code via l'alias. Preuve : log appareil « JIT self-test OK » + durée (cf. Husk 749 ms pour 256 Mio sur iPhone18,1 / iOS 27.0). Porte go/no-go du moteur d'émulation.
- **M3 — Boot headless** : porter `QemuRunner` + `husk-ios-jit` + args phase 0 (Alpine) ou phase 1 (LineageOS) ; log série vers fichier ; sur pthread. Preuve : la Console Note's montre les lignes de boot Linux de l'invité, sans affichage.
- **M4 — Pont affichage + entrée** : porter `husk-display.c` (+ voie GL), vue Metal/presenter, tactile → `qemu_input_queue_abs`/`btn` ; d'abord rendu logiciel (`virtio-gpu-pci`), puis `virtio-gpu-gl-pci` + ANGLE quand prouvé ; audio ensuite (`-audiodev husk` + `HuskAudio`). Preuve : animation de boot Android visible dans la vue plein écran Note's ; les touchers sur l'écran sont enregistrés dans l'invité.
- **M5 — Apps Android bout en bout via Moteur APK** : seeds `GuestImage` + LineageOS `vda` (selon décision M0), pont de commandes port 5599, installation APK de base + splits + OBB, lancement de la surface plein écran ; écran de boot avec jalons ; sauvegarde/restauration snapshot. Preuve : importer un APK, choisir « Moteur APK », toucher son icône dans la grille Note's → l'écran de l'app apparaît ; relance OK après boot à froid et après snapshot ; logs d'installation + surface.
- **M6 — Translation layer bout en bout (un moteur d'abord)** : porter chargement ANGLE + base `translation-layer` (`husk-tl-zip/elf/scan`, loader, shim bionic, arène JIT) + un moteur (Unity ou cocos2d-x) avec `TLUnityUIView` (CAMetalLayer, ANGLE sur Metal, tactile, clavier/audio de base) ; le choix « Translation layer » lance sans booter Android. Preuve : un jeu test dessine des images avec tactile via l'UI Note's ; seconde preuve avec une app Java/DVM (libGDX) ou WebApp.
- **M7 — Parité** (chaque point sa tâche + preuve) : autres moteurs TL (Minecraft/GameActivity, SDL3, UE4/Vulkan/MoltenVK, GTA, Godot, NativeActivity, GameMaker, Flutter), manette/VirtualPad/clavier/audio, fenêtre flottante (`AppWindows`), réglages par app + compatibilité + `AppDiagnosis`, sauvegardes, types de documents APK + partage/open-in, écrans snapshots/réglages (rendu, résolution, son, GPU, auto-save), et — seulement si dans le périmètre validé — downloads/Play/dépôts/PS4/compte.

## 5. Conclusion pour le relecteur

- Note's a aujourd'hui la **coquille** de la fonction Android (vraies icônes, badge APK dans la grille, OBB associés, choix par app « Moteur APK / Translation layer », vue de lancement avec étape JIT écrite) mais **aucun moteur** : pas de QEMU, pas d'invité, pas de translation layer, pas d'affichage/entrée/audio, pas de boot, pas d'installation d'APK dans un runtime. `AndroidEngineFeature.isExecutionEnabled` est false.
- Husk 3.4 est la référence : **IPA 142,3 Mo** (QEMU 35,5 + PS4 59,2 + ANGLE 5,3 + MoltenVK 4,9 + java-runtime 84,3 + android-system 27,9 + boot 22 Mo), et le disque système LineageOS (**2,06 Go**) + snapshot (**2,18 Go**) sont téléchargés au 1er lancement, pas embarqués. Embarquer le runtime est faisable en taille (~117 Mo d'IPA sans l'invité) ; embarquer le disque invité pousse l'IPA dans le multi-Go → **décision requise**.
- Les deux verrous durs : **self-JIT pour le moteur d'émulation** (région RX accordée par débogueur dans le processus Note's) et **le volume du translation layer** (126 fichiers C + framework Java 3 101 fichiers). Deux efforts multi-jalons, pas une modification d'une session.
- Prochaine action proposée : Agent A relit cette matrice/plan ; le médiateur tranche périmètre (PS4/Play/downloads/compte), hébergement de l'image invitée, licence ; puis M1–M2 (substrat + auto-test JIT) sont les premiers pas de code, avec les preuves CI/appareil listées.
