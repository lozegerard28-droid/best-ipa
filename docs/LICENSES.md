# Licences et reconnaissances (R8)

Note's repose sur des projets open source. Ce fichier liste chaque composant,
sa licence, et comment obtenir le code source correspondant. Approche à
confirmer par le propriétaire (voir ruling R8, issue #1) — ceci n'est pas un
avis juridique.

| Composant | Emplacement | Licence | Source correspondante |
|---|---|---|---|
| LiveContainer (base de l'app : hôte d'apps invitées, infusions, multitâche) | cœur de l'app | **GPL-3.0** | github.com/LiveContainer/LiveContainer |
| Intégration StikKit (activation JIT, appairage on-device, console, VPN local) | `LiveContainerSwiftUI/StikKit/` | **AGPL-3.0** (portage) | github.com/StikDebug/StikDebug |
| idevice FFI (libidevice_ffi.a + en-tête) | `LiveContainerSwiftUI/StikKit/idevice/` | vendu via StikDebug (licence du projet amont) | github.com/StikDebug/StikDebug (dossier `StikDebug/idevice`) |
| Extraction de métadonnées/icônes APK (`ApkMetadata.swift`, `AndroidIconExtractor.swift`) | `LiveContainerSwiftUI/StikKit/Support/` | **GPL-2.0-or-later** (adapté) | github.com/Leviidev/Husk (`src/app/Husk`) |
| Paquet moteur Android (téléchargé à l'exécution, PAS distribué dans l'IPA) | Documents/Android/HuskEngine.ipa | GPL-2.0 (combinaison QEMU GPLv2) | github.com/Leviidev/Husk (releases) |
| LocalDevVPN (app externe, jamais embarquée) | App Store | app tierce | Coxson Engineering LLC |
| Clash Mi + `loopback.yaml` (repli boucle locale, jamais embarqué par défaut) | externe | app tierce | dépôt du projet amont |

## Comment les destinataires obtiennent le code source

- Les sources intégrées à l'IPA (LiveContainer, StikKit, adaptés Husk) sont
  disponibles dans ce dépôt (`branche ipa-source` et branches de travail) et
  dans le dépôt de construction, conformément aux GPL/AGPL.
- Le paquet moteur Android est téléchargé depuis les releases du projet amont
  (GPL) ; son code source complet est sur le dépôt du projet amont.
- Les apps externes (LocalDevVPN, Clash Mi) ne sont ni modifiées ni redistribuées
  par Note's ; l'utilisateur les installe depuis leur source officielle.

## Crédits visibles dans l'app

La section bas de page des réglages de Note's mentionne les projets d'origine
(seule mention autorisée par les règles produit).
