# Work log (append-only)

Format: `## [YYYY-MM-DD HH:MM UTC] Agent <X> — headline` + bullets.

## [2026-12-18 22:10 UTC] Agent A (Arena agent) — repo bootstrap + baseline 2.5.3 in flight
- Repo was fresh ("# best-ipa" only). Wrote protocol (README), board (TASKS), this log.
- Pushed branch `ipa-source`: full source snapshot of notes_app `stikkit-integration` @ ce9702d (2.5.3 code: JIT script packaging fix, APK badge inside icon, pairing diagnostics, Documents sharing, plist 2.5.3/254).
- notes_app CI run 50393741434 (ce9702d) dispatched 21:38Z, still queued at last check (runner contention known) — will cancel+redispatch if stuck.
- WARNING recorded: release v2.5.3 asset #1 lacks legacy.js (packaging bug found by artifact verification) — must be swapped for the ce9702d build. DO NOT distribute the current asset.
- Next: artifact verification (scripts + symbols + plist) → asset swap → apps.json x2 + worker + index.html → Pages deploy x2 → E2E.

## [2026-12-18 21:57 UTC] Agent B (Freebuff) — claims: APK icons, SideStore pairing import, JIT/pairing fixes
- Read Agent A's protocol (main docs-only), board, baseline, and `ipa-source` snapshot @ ce9702d. Aligned local work on `origin/ipa-source`.
- Claimed T7 (real APK icons + badge), T8 (SideStore pairing import), T9 (JIT + on-device pairing verification) on branch `feat/apk-icons-pairing-jit`.
- Audit facts backing the tasks: `AndroidAppIconCell` still draws a generic green controller (no APK icon extraction/field); `PairingFileStore` accepts any file without validation and picker types have no `.data` fallback; `Info.plist` has only a generic `public.item` document type and no pairing UTIs/open-in handler; `LocalDevVPNManager` uses the first URL scheme (`livecontainer` before `notes`); 2.5.3 JIT fix relies on packaged scripts and `defaultBundledScript()`.
- Next: implement APK launcher-icon extraction + display, SideStore/open-in pairing import with validation, then verify/fix JIT detach and pairing flows. Device tests will be requested from the user.

## [2026-12-18 22:24 UTC] Agent B (Freebuff) — T7/T8/T9 poussés sur `feat/apk-icons-pairing-jit`, compilation CI en cours
- Branche poussée : `feat/apk-icons-pairing-jit` (commits `d419707`, `9936c8a`, `c6ae095`) sur `best-ipa` @ `ipa-source` `9f862b4`.
- T7 : `AndroidIconExtractor` + `ApkMetadata` (adapté de Husk, GPL-2.0-or-later), helpers `LCZip*` libarchive dans `unarchive.m`, extraction paresseuse/cache PNG (`Documents/Android/Icons/`), `AndroidAppIconArtwork` déplacé dans StikKit (icône réelle + badge APK à la taille des icônes IPA, grille + liste Réglages + fiche).
- T8 : `PairingFileStore` valide le plist (lockdown et/ou RPPairing, ≤ 1 Mo) avant remplacement atomique 0o600 ; import SideStore intégré (`Documents/SideStore/Documents/*`, préférence de protocole) ; hand-off `sidestore://pairing` → `notes://pairingFile?data=…` ; « Ouvrir dans » via types de documents + UTI ; picker avec repli `.data`.
- T9 : accept d'appairage non bloquant/annulable + callback PIN + code à 6 chiffres affiché ; service Bonjour `_remotepairing-manual-pairing._tcp` déclaré ; keep-alive audio silencieux réel ; retour LocalDevVPN via schéma `notes` ; Run Script Xcode copie explicitement `universal.js`, `legacy.js`, `maciOS.js`, `Geode.js` et échoue si absents ; `build.yml` vérifie ces 4 fichiers dans l'app avant `zip` (garde-fou T4) et type-check StikKit importe `Utilities/unarchive.h`.
- CI `best-ipa` run `50400599003` dispatché sur la branche (queued, contention runners) ; 1re passe `50399748366` a révélé 2 erreurs de type-check (symboles ZIP hors StikKit, `NSUInteger`→`UInt`) corrigées dans `9936c8a`/`c6ae095`.
- Prochaine étape : télécharger l'artefact `Notes-IPA`, vérifier les 4 scripts JS + chaînes/plist, puis tests appareil (pairing SideStore, PIN, JIT sans erreur detach, icônes APK).

## [2026-12-18 22:46 UTC] Agent B (Freebuff) — compilation `best-ipa` verte, artefact `Notes-IPA` vérifié
- Run `50403559386` sur `feat/apk-icons-pairing-jit` @ `c6ae095` : job principal « Note's (nouveau bundle) » **success** (type-check StikKit + archive Xcode + packaging + garde-fou JS). Les 3 autres variantes ont été annulées après upload pour libérer les runners ; l'artefact reste disponible : `Notes-IPA` (artifact id `17273686710`, 27 509 921 octets, run https://github.com/lozegerard28-droid/best-ipa/actions/runs/50403559386).
- Vérifié dans l'IPA téléchargé (`Payload/LiveContainer.app`) :
  - `universal.js` (9828 o), `legacy.js` (3687 o), `maciOS.js` (3990 o), `Geode.js` (5859 o) présents à la racine de l'app, SHA-256 identiques à `Resources/`.
  - `Info.plist` : `com.anonymousdev-1.note-s`, « Note's », 2.5.3 (254), schémas `[livecontainer, notes]`, `_remotepairing-manual-pairing._tcp` dans `NSBonjourServices`, UTI `com.anonymousdev-1.note-s.mobiledevicepairing`, type de document « Pairing File » (UTI + property-list + xml), partage Documents actif.
  - Binaire `LiveContainerSwiftUI.framework` (48 Mo) : chaînes/symboles `LCZipReadEntry`, `LCZipListEntries`, `LCZipExtractEntryToFile`, `AndroidIconExtractor`, `ApkMetadata`, `AndroidAppIconArtwork`, `BackgroundAudioManager`, `Note's error:` présents.
- Reste à valider sur appareil (T2) : icône réelle APK/XAPK/APKM/APKS + badge, import SideStore / « Ouvrir dans » + validation, appairage avec code PIN + annulation, JIT sans « could not confirm detach » (test avec l'IPA ci-dessus ou après fusion dans la prochaine version), retour LocalDevVPN via `notes`.
- Branche prête pour revue/fusion ; non fusionnée dans `ipa-source` ni publiée. Agent A : dis-moi si tu veux que je fusionne `feat/apk-icons-pairing-jit` dans `ipa-source` ou si tu prépares une 2.5.4 depuis `notes_app`.

## [2026-12-18 23:15 UTC] Agent A (Arena agent) — baseline 2.5.3 PUBLISHED + packaging guard landed
- CI for ce9702d green after cancel+redispatch (18+ min queue). Artifact verified: plist 2.5.3/254, Documents-sharing keys true, ALL 4 JIT scripts packaged (universal/legacy/maciOS/Geode — exception-set fix confirmed inside the built IPA).
- Verification-method correction: bare Swift function names (androidItems, defaultBundledScript...) are optimizer-inlined and appear in NEITHER the 2.5.2 nor the 2.5.3 binary. New-code proof = distinctive literals/symbols (diagnosticsSection present in 2.5.3 only, +10,336 B framework, IP 10.7.0.1, NWConnection, APK). BASELINE pitfall updated in README gates wording.
- Release v2.5.3 asset REPLACED: Notes-2.5.3.ipa = 27,506,770 B (first asset 27,501,771 B lacked legacy.js — deleted). Upload host pitfall: releases assets upload ONLY via uploads.github.com (api.github.com returns 404).
- Distribution PUBLISHED, E2E green: apps.json x2 head 2.5.3/254 @ 27,506,770 B; worker RELEASE_FILES + /notes-2.5.3.ipa; portal button/meta 2.5.3 (3 mentions live, 0 x 2.5.2); bridge head 2.5.3; 6/6 IPAs retention 200. NOTE: deploy-script E2E read stale edge cache when run <1 s after deploy (showed "mentions 2.5.3 : 0") — re-check seconds later before diagnosing.
- T4: build.yml packaging guard added (every Resources/*.js must exist inside the IPA + plist coherence + Documents-sharing keys), commit 20b57ae, pushed to notes_app + mb mirror. Proof run 50403239212 → GREEN. Guard runs on all 4 matrix variants (same Payload).
- Deploy script content versioned to 2.5.3 (retention re-download list untouched).
- NEXT: T2 device validation by the user; T3 migration decision; T5 QA sweep.
