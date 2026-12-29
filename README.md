<div align="center">

<img src="docs/screenshots/icon.png" width="128" height="128" alt="Note's icon" />

# Note's

**Run iOS apps (.ipa) without installing them, hidden behind a real Notes app, with an iOS 27-style home screen.**

**Lancez des apps iOS (.ipa) sans les installer, cachées derrière une vraie app Notes, avec un écran d'accueil façon iOS 27.**

[![Latest release](https://img.shields.io/github/v/release/anonymousdev-1/Note-s?include_prereleases&label=version&color=orange)](https://github.com/anonymousdev-1/Note-s/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/anonymousdev-1/Note-s/total?color=brightgreen)](https://github.com/anonymousdev-1/Note-s/releases)
![iOS](https://img.shields.io/badge/iOS-15%2B-black?logo=apple)
![iPhone & iPad](https://img.shields.io/badge/iPhone%20SE%20%E2%86%92%20iPad%20Pro%2013%22-adaptive-blue)
![Languages](https://img.shields.io/badge/languages-34-green)
[![License](https://img.shields.io/badge/license-AGPL--3.0-lightgrey)](LICENSE)

[**⬇️ Download the latest IPA / Télécharger la dernière IPA**](https://github.com/anonymousdev-1/Note-s/releases/latest)

[English](#-english) · [Français](#-français)

</div>

---

## 📸 Screenshots / Captures

| Decoy — folders<br>Leurre — dossiers | Decoy — notes<br>Leurre — notes | Secret code setup<br>Création du code | What's new<br>Nouveautés |
|:---:|:---:|:---:|:---:|
| <img src="docs/screenshots/01-decoy-folders.png" width="200"/> | <img src="docs/screenshots/02-decoy-notes.png" width="200"/> | <img src="docs/screenshots/03-setup-code.png" width="200"/> | <img src="docs/screenshots/04-whats-new.png" width="200"/> |

| Home screen<br>Écran d'accueil | Sources | Tweaks | Settings<br>Réglages |
|:---:|:---:|:---:|:---:|
| <img src="docs/screenshots/05-home.png" width="200"/> | <img src="docs/screenshots/06-sources.png" width="200"/> | <img src="docs/screenshots/07-tweaks.png" width="200"/> | <img src="docs/screenshots/08-settings.png" width="200"/> |

| Security<br>Sécurité | JIT-Less signing<br>Signature JIT-Less | Appearance<br>Apparence | Support<br>Soutien |
|:---:|:---:|:---:|:---:|
| <img src="docs/screenshots/09-security.png" width="200"/> | <img src="docs/screenshots/10-signing.png" width="200"/> | <img src="docs/screenshots/11-appearance.png" width="200"/> | <img src="docs/screenshots/12-support.png" width="200"/> |

---

## 🇬🇧 English

### Table of contents
1. [What is Note's?](#what-is-notes)
2. [Features](#features)
3. [Requirements](#requirements)
4. [Installation](#installation)
5. [First launch](#first-launch)
6. [Running apps inside Note's](#running-apps-inside-notes)
7. [Customising the home screen](#customising-the-home-screen)
8. [Security & privacy](#security--privacy)
9. [Languages](#languages)
10. [Troubleshooting / FAQ](#troubleshooting--faq)
11. [Building from source](#building-from-source)
12. [Credits](#credits)

### What is Note's?

Note's is an iOS app based on [LiveContainer](https://github.com/LiveContainer/LiveContainer). It lets you run iOS apps from `.ipa` files **without installing them on the system**, each in its own isolated container.

When it opens, Note's looks and works exactly like a simple notes app. Behind it, your secret code opens a full home screen with your apps, in an iOS 27 style with Liquid Glass.

Note's is also the **host** for [calculette_vault (Calculatrice)](https://github.com/anonymousdev-1/calculette_vault): Calculatrice can run nested inside Note's.

### Features

#### 🗒️ Decoy & lock
- **Real local Notes app** shown at launch: create, edit and delete notes. Nothing is sent to iCloud.
- **Secret code**, stored in the Keychain, with optional **Face ID / Touch ID**.
- **Progressive delay after wrong codes:** after 5 wrong codes, input is blocked for 30 s, then 1, 2, 5 and 15 minutes.
- **Unlock attempt log** with the date of the last successful unlock.
- **Optional "wrong code opens Notes"**: a wrong code just shows the decoy.
- **Screen protection:** content is covered as soon as a recording, AirPlay mirroring or screen sharing is detected. Note's can also lock itself after a screenshot.

#### 📱 iOS 27-style home screen
- App grid **inspired by the iPhone home screen**, with a **Liquid Glass** floating dock (iOS 26+).
- **Custom wallpapers from any photo**, with **one image for light mode and one for dark mode**, an option to darken in dark mode, and gradients when no image is set. No photo library permission is required.
- **Bigger icons by default** ("Standard"), plus a **"Large" mode** that enlarges them further and hides the names, like iPhone's Large icons option.
- **Favourites dock:** long-press an icon › "Add to Dock". Also a **Search button** and **haptics**.
- **Adapts to every screen**, from iPhone SE to iPad Pro 13", in portrait, landscape and Split View.

#### 🚀 Running apps without installing them
- Import an `.ipa` / `.tipa`. It is **signed on device** (ZSign, JIT-less) with your SideStore / AltStore certificate.
- **Multiple isolated containers** per app (separate data and accounts).
- **Multitasking:** several apps open at the same time, in windows (iOS 16+ / iPad).
- **Tweaks:** inject `.dylib`, `.framework` and `.deb` files, globally or per app.
- **Sources:** AltStore / SideStore JSON catalogues to browse and install apps.
- **Nested LiveContainer:** run Calculatrice inside Note's. The certificate is shared automatically.
- **Storage manager:** space used by apps, data, app groups and tweaks, with cleanup tools.
- **Advanced:** per-app settings, JIT engine / JIT server, 32-bit emulator, PiP windows, data backups.

#### 🌍 Everything else
- **34 languages**, translated in the app (works offline).
- **Light / dark / automatic** theme.
- **Server backup & sync:** self-hosted Note's server (one-command setup with HTTPS, security hardening and auto-start); backup stays greyed out until the server is connected.
- **Licences & credits** screen listing every project used.
- **Support** (Ko-fi) and **GitHub** buttons at the bottom of the Settings.

### Requirements

| | Minimum |
|---|---|
| iOS / iPadOS | **15.0** or later (Liquid Glass effects on iOS 26+) |
| Devices | Every iPhone and iPad that runs iOS 15, from iPhone SE / 6s to iPad Pro 13" |
| Sideloading | [SideStore](https://sidestore.io) (recommended), AltStore, or a developer certificate |
| JIT | Not required (JIT-less signing). Optional, for some emulators |

### Installation

#### With SideStore (recommended)
1. Download **`Notes.ipa`** from [the latest release](https://github.com/anonymousdev-1/Note-s/releases/latest).
2. Open SideStore › **My Apps** › **+** and choose `Notes.ipa`.
3. When SideStore asks about app extensions, choose **Keep extensions** (needed for multitasking).
4. Open Note's. That's it.

#### With AltStore
Same steps as SideStore. Choose **Keep extensions** if asked.

#### With your own certificate (Sideloadly, ESign, Feather…)
Sign `Notes.ipa` with your tool, keeping the app extensions, then import your `.p12` certificate in **Settings › JIT-Less signing**.

> ℹ️ **Bundle ID:** `com.anonymousdev-1.note-s`. Versions before 2.2.2 used `com.kdt.livecontainer`. The new version installs as a separate app, so export your apps and data from the old one first if you need them.

### First launch
1. Note's opens on the **Notes** decoy. Use it like a normal notes app.
2. Create your **secret code** in the onboarding. You can turn on Face ID / Touch ID.
3. From the Notes screen, enter your secret code to open the **home screen**.
4. In **Settings › JIT-Less signing**, import your certificate from SideStore (SideStore opens and returns automatically), or tap **Import a certificate (.p12)**.
5. Check that everything is green in **Settings › JIT-Less diagnostic**.

### Running apps inside Note's
1. Tap **+** on the home screen (or long-press › Add) and choose an `.ipa` from Files, Safari or a source.
2. Note's signs the app. Its icon then appears on the home screen.
3. Tap the icon to launch the app. To come back to Note's, close the app from the app switcher, or use the floating button if you enabled multitasking.
4. Long-press an icon for: Settings, Containers, Add to Dock, Hide, Duplicate, Delete…

**Calculatrice nested in Note's:** install `Calculatrice.ipa` inside Note's like any other app. It automatically uses Note's certificate, and its admin console has a **"Take Note's certificate"** button.

### Customising the home screen
- **Settings › Customise the home screen › Wallpaper:** choose one image for light mode and one for dark mode, or a gradient.
- **Settings › Customise the home screen › Icons:** **Standard** (big icons with names) or **Large** (even bigger, names hidden).
- **Dock:** long-press an app › *Add to Dock*.
- **Theme:** Settings › Appearance › Automatic / Light / Dark.

### Security & privacy
- **No analytics, no tracking, no account.** Note's only goes online for what you ask it to do: downloading an IPA, browsing a source, and SideStore actions.
- The secret code is stored in the **iOS Keychain**.
- Each app runs in its **own container**, so apps cannot see each other's data.
- Screen recording / mirroring protection is optional, and so is the lock after a screenshot.

### Languages
Français (default), English, Deutsch, Español, Italiano, Português (Brasil), Português (Portugal), Nederlands, Polski, Русский, Українська, Türkçe, العربية, 简体中文, 繁體中文, 日本語, 한국어, Català, Svenska, Dansk, Norsk, Suomi, Čeština, Slovenčina, Hrvatski, Română, Magyar, Ελληνικά, עברית, हिन्दी, ไทย, Tiếng Việt, Bahasa Indonesia, Bahasa Melayu.

### Troubleshooting / FAQ

<details>
<summary><b>"The code signature is invalid" / the app does not open</b></summary>

In **Settings › JIT-Less signing**, import the certificate from SideStore again. Check the **JIT-Less diagnostic**. If the certificate was revoked (refreshed from another device), refresh Note's in SideStore and import the certificate again.
</details>

<details>
<summary><b>"LiveProcess extension not found" (multitasking)</b></summary>

Reinstall Note's from SideStore and choose **Keep extensions**.
</details>

<details>
<summary><b>An app crashes at launch</b></summary>

Long-press the app › Settings and try: *Don't inject TweakLoader*, a different container, or turn off the tweaks for this app. Some apps need JIT (see the LiveContainer documentation).
</details>

<details>
<summary><b>I forgot my secret code</b></summary>

For security, there is no back door. Delete and reinstall Note's (the data inside Note's will be lost).
</details>

<details>
<summary><b>Does Note's need a jailbreak?</b></summary>

No. Note's is a normal sideloaded app.
</details>

### Building from source
Requirements: macOS with **Xcode 26** (iOS 26 SDK for Liquid Glass).
```bash
git clone https://github.com/anonymousdev-1/Note-s.git
cd Note-s
.github/prepare_dependencies.sh      # OpenSSL & dependencies
xcodebuild -project Note-s.xcodeproj -scheme Note-s \
  -configuration Release -sdk iphoneos CODE_SIGNING_ALLOWED=NO
```
The GitHub Actions workflow `.github/workflows/build.yml` produces an unsigned `Notes.ipa` on every run.

### Credits
- [**LiveContainer**](https://github.com/LiveContainer/LiveContainer) by Duy Tran (khanhduytran0) and contributors, the engine Note's is built on (AGPL-3.0).
- Debug, JIT and multitasking: [StikDebug](https://github.com/StikDebug/StikDebug) (AGPL-3.0), [StikJIT](https://github.com/StikDebug/StikJIT) (MPL-2.0), [Henge](https://github.com/Leviidev/Henge) and [Husk](https://github.com/Leviidev/Husk) (GPL-2.0-or-later), [idevice](https://github.com/jkcoxson/idevice) (MIT), libplist (LGPL-2.1-or-later).
- VPN, sideloading and signing: [StosVPN](https://github.com/SideStore/StosVPN) by SideStore Team (permissive licence), [SideStore](https://sidestore.io) and [AltStore](https://github.com/altstoreio/AltStore) (AGPL-3.0), [ZSign](https://github.com/zhlynn/zsign) (MIT), [litehook](https://github.com/opa334/litehook) (MIT), OpenSSL (Apache-2.0), libarchive (BSD-2-Clause).
- Downloads, automation and maps: [Prism](https://github.com/FortoGraphy/prism-download-manager) (MIT), [iCTRL](https://github.com/OpenMinis/iCTRL) (Apache-2.0), OpenStreetMap contributors (ODbL 1.0), Overpass API.
- Server: Python (PSF License), [Caddy](https://github.com/caddyserver/caddy) (Apache-2.0).
- Design, Note's features and translations: **anonymousdev-1**.

---

## 🇫🇷 Français

### Sommaire
1. [Qu'est-ce que Note's ?](#quest-ce-que-notes-)
2. [Fonctionnalités](#fonctionnalités)
3. [Configuration requise](#configuration-requise)
4. [Installation](#installation-1)
5. [Premier lancement](#premier-lancement)
6. [Lancer des apps dans Note's](#lancer-des-apps-dans-notes)
7. [Personnaliser l'écran d'accueil](#personnaliser-lécran-daccueil)
8. [Sécurité & confidentialité](#sécurité--confidentialité)
9. [Langues](#langues)
10. [Dépannage / FAQ](#dépannage--faq)
11. [Compiler soi-même](#compiler-soi-même)
12. [Crédits](#crédits)

### Qu'est-ce que Note's ?

Note's est une app iOS basée sur [LiveContainer](https://github.com/LiveContainer/LiveContainer). Elle permet de lancer des apps iOS à partir de fichiers `.ipa` **sans les installer sur le système**, chacune dans son propre conteneur isolé.

À l'ouverture, Note's ressemble à une simple app de notes et fonctionne comme elle. Derrière, votre code secret ouvre un véritable écran d'accueil avec vos apps, façon iOS 27 avec Liquid Glass.

Note's est aussi l'**hôte** de [calculette_vault (Calculatrice)](https://github.com/anonymousdev-1/calculette_vault) : Calculatrice peut tourner à l'intérieur de Note's.

### Fonctionnalités

#### 🗒️ Leurre & verrouillage
- **Vraie app Notes locale** affichée au lancement : création, modification et suppression de notes. Rien ne part sur iCloud.
- **Code secret** stocké dans le trousseau iOS, avec **Face ID / Touch ID** en option.
- **Délai progressif après erreurs :** après 5 codes erronés, la saisie est bloquée 30 s, puis 1, 2, 5 et 15 minutes.
- **Journal des tentatives** avec la date du dernier déverrouillage réussi.
- **Option « Code erroné ouvre Notes »** : un mauvais code affiche simplement le leurre.
- **Protection de l'écran :** le contenu est recouvert dès qu'un enregistrement, une recopie AirPlay ou un partage d'écran est détecté. Note's peut aussi se verrouiller après une capture d'écran.

#### 📱 Écran d'accueil façon iOS 27
- Grille d'apps **inspirée de l'écran d'accueil de l'iPhone**, avec un Dock flottant en **Liquid Glass** (iOS 26+).
- **Fonds d'écran personnalisés à partir de n'importe quelle photo**, avec **une image pour le mode clair et une pour le mode sombre**, une option pour assombrir en mode sombre, et des dégradés quand aucune image n'est choisie. Aucune autorisation d'accès aux photos n'est demandée.
- **Icônes plus grandes par défaut**, plus un **mode « Grandes »** qui les agrandit encore et masque leur nom, comme l'option Grandes icônes de l'iPhone.
- **Dock de favoris :** appui long sur une icône › « Ajouter au Dock ». Aussi un **bouton Rechercher** et des **retours haptiques**.
- **S'adapte à tous les écrans**, de l'iPhone SE à l'iPad Pro 13", en portrait, en paysage et en Split View.

#### 🚀 Lancer des apps sans les installer
- Import d'un `.ipa` / `.tipa`, **signé directement sur l'appareil** (ZSign, sans JIT) avec votre certificat SideStore / AltStore.
- **Plusieurs conteneurs isolés** par app (données et comptes séparés).
- **Multitâche :** plusieurs apps ouvertes en même temps, dans des fenêtres (iOS 16+ / iPad).
- **Tweaks :** injection de fichiers `.dylib`, `.framework` et `.deb`, pour toutes les apps ou une seule.
- **Sources :** catalogues JSON AltStore / SideStore pour parcourir et installer des apps.
- **LiveContainer imbriqué :** lancez Calculatrice dans Note's. Le certificat est partagé automatiquement.
- **Gestion du stockage :** espace utilisé par les apps, les données, les groupes d'apps et les tweaks, avec des outils de nettoyage.
- **Options avancées :** réglages par app, moteur JIT / serveur JIT, émulateur 32-bit, fenêtres PiP, sauvegardes des données.

#### 🌍 Et aussi
- **34 langues**, traduites dans l'app (fonctionne hors ligne).
- Thème **clair / sombre / automatique**.
- **Sauvegarde & synchro serveur :** serveur Note's auto-hébergé (installation en une commande, HTTPS, durcissement, démarrage automatique) ; la sauvegarde reste grisée tant que le serveur n'est pas connecté.
- Écran **Licences & crédits** qui cite chaque projet utilisé.
- Boutons **Ko-fi** (soutien) et **GitHub** en bas des Réglages.

### Configuration requise

| | Minimum |
|---|---|
| iOS / iPadOS | **15.0** ou plus récent (effets Liquid Glass sur iOS 26+) |
| Appareils | Tous les iPhone et iPad sous iOS 15, de l'iPhone SE / 6s à l'iPad Pro 13" |
| Sideload | [SideStore](https://sidestore.io) (recommandé), AltStore ou certificat développeur |
| JIT | Pas nécessaire (signature sans JIT). Optionnel pour certains émulateurs |

### Installation

#### Avec SideStore (recommandé)
1. Téléchargez **`Notes.ipa`** depuis [la dernière version](https://github.com/anonymousdev-1/Note-s/releases/latest).
2. Ouvrez SideStore › **Mes apps** › **+** et choisissez `Notes.ipa`.
3. Quand SideStore pose la question des extensions, choisissez **Garder les extensions** (nécessaire pour le multitâche).
4. Ouvrez Note's. C'est tout.

#### Avec AltStore
Mêmes étapes que SideStore. Choisissez **Garder les extensions** si la question est posée.

#### Avec votre propre certificat (Sideloadly, ESign, Feather…)
Signez `Notes.ipa` avec votre outil en gardant les extensions, puis importez votre certificat `.p12` dans **Réglages › Signature JIT-Less**.

> ℹ️ **Identifiant (bundle ID) :** `com.anonymousdev-1.note-s`. Les versions antérieures à la 2.2.2 utilisaient `com.kdt.livecontainer`. La nouvelle version s'installe comme une app distincte : si vous avez besoin de vos apps et de vos données, exportez-les d'abord depuis l'ancienne.

### Premier lancement
1. Note's s'ouvre sur le leurre **Notes**. Utilisez-le comme une app de notes normale.
2. Créez votre **code secret** dans l'écran d'accueil. Vous pouvez activer Face ID / Touch ID.
3. Depuis l'écran Notes, saisissez votre code secret pour ouvrir l'**écran d'accueil**.
4. Dans **Réglages › Signature JIT-Less**, importez votre certificat depuis SideStore (SideStore s'ouvre puis revient tout seul), ou touchez **Importer un certificat (.p12)**.
5. Vérifiez que tout est au vert dans **Réglages › Diagnostic JIT-Less**.

### Lancer des apps dans Note's
1. Touchez **+** sur l'écran d'accueil (ou appui long › Ajouter) et choisissez un `.ipa` depuis Fichiers, Safari ou une source.
2. Note's signe l'app. Son icône apparaît ensuite sur l'écran d'accueil.
3. Touchez l'icône pour lancer l'app. Pour revenir à Note's, fermez l'app depuis le sélecteur d'apps, ou utilisez le bouton flottant si le multitâche est activé.
4. Appui long sur une icône pour : Réglages, Conteneurs, Ajouter au Dock, Masquer, Dupliquer, Supprimer…

**Calculatrice dans Note's :** installez `Calculatrice.ipa` dans Note's comme n'importe quelle app. Elle utilise automatiquement le certificat de Note's, et sa console d'administration propose un bouton **« Reprendre le certificat de Note's »**.

### Personnaliser l'écran d'accueil
- **Réglages › Personnaliser l'écran d'accueil › Fond d'écran :** une image pour le mode clair, une pour le mode sombre, ou un dégradé.
- **Réglages › Personnaliser l'écran d'accueil › Icônes :** **Standard** (grandes icônes avec leur nom) ou **Grandes** (encore plus grandes, sans nom).
- **Dock :** appui long sur une app › *Ajouter au Dock*.
- **Thème :** Réglages › Apparence › Automatique / Clair / Sombre.

### Sécurité & confidentialité
- **Aucune statistique, aucun pistage, aucun compte.** Note's ne se connecte que pour ce que vous lui demandez : télécharger une IPA, parcourir une source, actions SideStore.
- Le code secret est stocké dans le **trousseau iOS**.
- Chaque app tourne dans **son propre conteneur** : les apps ne voient pas les données des autres.
- La protection contre l'enregistrement et la recopie d'écran est optionnelle, tout comme le verrouillage après capture.

### Langues
Français (par défaut), English, Deutsch, Español, Italiano, Português (Brasil), Português (Portugal), Nederlands, Polski, Русский, Українська, Türkçe, العربية, 简体中文, 繁體中文, 日本語, 한국어, Català, Svenska, Dansk, Norsk, Suomi, Čeština, Slovenčina, Hrvatski, Română, Magyar, Ελληνικά, עברית, हिन्दी, ไทย, Tiếng Việt, Bahasa Indonesia, Bahasa Melayu.

### Dépannage / FAQ

<details>
<summary><b>« La signature du code n'est pas valide » / l'app ne s'ouvre pas</b></summary>

Dans **Réglages › Signature JIT-Less**, réimportez le certificat depuis SideStore. Vérifiez le **Diagnostic JIT-Less**. Si le certificat a été révoqué (rafraîchi depuis un autre appareil), rafraîchissez Note's dans SideStore puis réimportez le certificat.
</details>

<details>
<summary><b>« LiveProcess extension not found » (multitâche)</b></summary>

Réinstallez Note's depuis SideStore en choisissant **Garder les extensions**.
</details>

<details>
<summary><b>Une app plante au lancement</b></summary>

Appui long sur l'app › Réglages, puis essayez : *Ne pas injecter TweakLoader*, un autre conteneur, ou désactivez les tweaks pour cette app. Certaines apps ont besoin du JIT (voir la documentation de LiveContainer).
</details>

<details>
<summary><b>J'ai oublié mon code secret</b></summary>

Par sécurité, il n'existe aucune porte dérobée. Supprimez et réinstallez Note's (les données internes à Note's seront perdues).
</details>

<details>
<summary><b>Faut-il un jailbreak ?</b></summary>

Non. Note's est une app classique installée par sideload.
</details>

### Compiler soi-même
Prérequis : macOS avec **Xcode 26** (SDK iOS 26 pour Liquid Glass).
```bash
git clone https://github.com/anonymousdev-1/Note-s.git
cd Note-s
.github/prepare_dependencies.sh      # OpenSSL & dépendances
xcodebuild -project Note-s.xcodeproj -scheme Note-s \
  -configuration Release -sdk iphoneos CODE_SIGNING_ALLOWED=NO
```
Le workflow GitHub Actions `.github/workflows/build.yml` produit une `Notes.ipa` non signée à chaque exécution.

### Crédits
- [**LiveContainer**](https://github.com/LiveContainer/LiveContainer) de Duy Tran (khanhduytran0) et ses contributeurs, le moteur sur lequel Note's est construit (AGPL-3.0).
- Débogage, JIT et multitâche : [StikDebug](https://github.com/StikDebug/StikDebug) (AGPL-3.0), [StikJIT](https://github.com/StikDebug/StikJIT) (MPL-2.0), [Henge](https://github.com/Leviidev/Henge) et [Husk](https://github.com/Leviidev/Husk) (GPL-2.0-or-later), [idevice](https://github.com/jkcoxson/idevice) (MIT), libplist (LGPL-2.1-or-later).
- VPN, sideload et signature : [StosVPN](https://github.com/SideStore/StosVPN) (SideStore Team, licence permissive), [SideStore](https://sidestore.io) et [AltStore](https://github.com/altstoreio/AltStore) (AGPL-3.0), [ZSign](https://github.com/zhlynn/zsign) (MIT), [litehook](https://github.com/opa334/litehook) (MIT), OpenSSL (Apache-2.0), libarchive (BSD-2-Clause).
- Téléchargements, automatisation et cartes : [Prism](https://github.com/FortoGraphy/prism-download-manager) (MIT), [iCTRL](https://github.com/OpenMinis/iCTRL) (Apache-2.0), contributeurs OpenStreetMap (ODbL 1.0), Overpass API.
- Serveur : Python (PSF License), [Caddy](https://github.com/caddyserver/caddy) (Apache-2.0).
- Design, fonctionnalités de Note's et traductions : **anonymousdev-1**.

---

<div align="center">

**Other apps / Autres apps :** [calculette_vault (Calculatrice)](https://github.com/anonymousdev-1/calculette_vault) · [calcul'ette](https://github.com/anonymousdev-1/calcul-ette)

If you like Note's, you can support its development ❤️ / Si Note's vous plaît, vous pouvez soutenir son développement ❤️

[![ko-fi](https://ko-fi.com/img/githubbutton_sm.svg)](https://ko-fi.com/T6S12AUCBR)

</div>
