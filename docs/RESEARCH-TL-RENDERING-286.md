# Research: rendu du translation layer + dépassement de Husk 3.4 (2.8.6)

Date : 2026-12-19. Demande owner (verbatim) : « fais la 1. et continue d'améliorer
husk et l'app en général. On essaye de dépasser le projet de base de husk en
terme d'avancement et pourquoi pas supporter snapchat ».

`researched: yes — sources` ci-dessous (recherche faite avant le code).

## Sources lues (2026-12-19)

- **Husk 3.4, sources** (tarball `codeload.github.com/Leviidev/Husk/tar.gz/refs/tags/3.4`,
  sha256 `d7b0be3a962ee53cb908addf02e2a4441f45fde7dc0b668a791e252cab98efc4`) :
  - `src/app/Husk/TLAppSettings.swift` : résolution TL = basse 1×, moyenne 1,5×,
    haute 2× (**défaut Husk**), native = `UIScreen.main.scale` (« Every pixel the
    screen has. Sharpest, and heaviest. »).
  - `src/app/Husk/TLUnityView.swift` : `drawableSize = bounds × scale` ; le runtime
    reçoit `width/height` et la densité = `scale` (`husk_java_set_runtime(root, scale)`).
  - `src/translation-layer-next/husk-tl-dvm-graphics.c` : texte des apps Java dessiné
    par CoreText ; `with_weight()` n'utilisait que l'axe `wght` et seulement si
    `weight != 400` (italique perdue sur police variable) ; `txBreak()` mesurait les
    retours à la ligne sans le kerning (`letterSpacing`) de `make_line()`.
  - `src/translation-layer/husk-tl-scan.c` : verdict ARM 32 bits = « 32-bit ARM native
    code. Husk translates it to arm64 the same way it loads arm64 libraries. » ;
    `src/translation-layer-next/husk-tl-arm32.c` (traduction ARM32 → AArch64) ;
    `src/java-framework` (runtime Java pour les apps sans code natif).
  - `src/app/Husk/TranslationLayer.swift` : `TLReport.nativeEngine`.
- **Husk.ipa 3.4** (sha256 `3907f099…fe398fab`) : `android-system/fonts/Roboto-Regular.ttf`
  est une police variable — tables `fvar` : axes `wght` 100–900, `wdth` 75–100,
  `ital` 0–1 (vérifié en lisant la table `fvar`).
- **Leviidev/Husk (GitHub API)** : dernière release = 3.4 (2026-11-05). `main` = 3.4 +
  57 commits (jusqu'au 2026-12-11) qui ne touchent que l'app Swift (accueil natif) :
  **aucune source TL C n'a changé après 3.4**. PRs ouvertes non fusionnées :
  #316 `readdir_r`/`readdir64_r` (bionic-io), #259 `strerror_r` (numéros d'erreur
  Linux inconnus de Darwin pour OpenSSL).
- **Note's** : `AndroidTranslationScreen` forçait `scale: 2` (comme le défaut Husk) ;
  sur iPhone 13 Pro (3×) toute la surface TL était rasterisée en 2× puis agrandie
  par iOS → texte mou. Constat owner 2.7.1 : texte peu lisible + petits glitches
  sur QHM (côté TL).
- **Snapchat** (brief A du 21:43 UTC, sources : mobileproxies.org, conbersa.ai,
  asfaleia-tech.com, XDA #4683461) : session validée par Play Integrity (attestation
  matérielle TEE) + protections natives anti-tamper. Un translation layer n'a ni
  Play Services réels ni keystore matériel ; Husk ne contourne pas l'anti-tamper
  (release notes 3.4 : « not counting apps with anti-tamper or fraud protection,
  which Husk doesn't try to bypass »). Verdict : non supportable de façon fiable.

## Décisions 2.8.6/272

1. **Résolution native par défaut** (3× sur iPhone Pro) + menu **Qualité** dans la
   barre du TL : Native / 2× / 1,5× / 1× (`notes.tl.renderQuality`), mémorisé ;
   pris en compte au prochain lancement.
2. **Patchs C sur Husk 3.4** (`patches/husk-tl-3.4-notes.patch`, appliqué en CI) :
   - `husk-tl-dvm-graphics.c` : axes variables `wght` + `ital` (Roboto a les deux),
     bornés aux plages de l'axe ; gras synthétique par contour si la police n'a
     aucun gras (comme Skia) ; `txBreak` avec le kerning/letterSpacing de
     `make_line` ; marqueur CI `notes.tl.text.v2`.
   - `husk-tl-bionic-io.c` : reprise PR #316 (`readdir_r`, `readdir64_r`).
   - `husk-tl-bionic-str.c` : reprise PR #259 (`strerror_r`).
   → Note's dépasse Husk 3.4 sur ces points (corrections non fusionnées en amont +
   correctifs propres), tout en restant sur les sources GPL-2.0-or-later de Husk 3.4.
3. **Messages de refus honnêtes** : x86/MIPS/RISC-V uniquement, applications web
   (Capacitor/Cordova), APK sans code exécutable, moteur non reconnu ; section
   « Non pris en charge » dans la vue de lancement. Correction : avec Husk 3.4,
   les apps Java-only tournent (runtime Java) et le code ARM 32 bits est traduit
   (`husk-tl-arm32.c`) — ce n'est plus annoncé comme impossible. Mention
   « 32 bits traduit » dans le nom du moteur.
4. **Snapchat** : rien n'est promis ni codé ; l'anti-tamper et Play Integrity ne
   peuvent pas être satisfaits. Expliqué à l'owner dans la réponse de release.

## Reprise du candidat A `2b637a3`

Agent A avait lancé un build 2.8.6 concurrent (`feat/286-tl-native-render`, run
50544185562) 40 s après le claim de B. Candidat unique retenu : le build de B.
Seule l'idée de section « Résolution de rendu » dans Réglages › Android est
reprise, branchée sur la même clé `notes.tl.renderQuality`. L'input
`create_release` de son `build.yml` n'est pas repris : il publierait la release
depuis le job `Notes-IPA` avant la fin des 3 autres variantes.

## Limites

Pas de test appareil possible dans le sandbox : la netteté du texte, les
graisses/italiques et le menu Qualité doivent être vérifiés par l'owner sur QHM
et plusieurs APK (jeu Unity, app Java, APK ARM 32 bits si possible).
