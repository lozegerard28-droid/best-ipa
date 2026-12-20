# Plan — survie multi-instance (Note's / Note's 2 / Note's 3)

Objectif owner : le GPS simulé (et la future boucle iCTRL) doivent continuer si une
app est tuée. Les trois variantes Note's sont des apps séparées (bundle ids
`com.anonymousdev-1.note-s`, `-s2`, `-s3`) qui partagent le même code et les mêmes
App Groups (`group.com.SideStore.SideStore<team>`, `group.com.rileytestut.AltStore<team>`).

## Fait

### 2.9.1/276
- Les 4 variantes sont construites du même code à chaque CI et la release publie
  **tous** les IPA : `Notes-<v>.ipa`, `Notes-2-<v>.ipa`, `Notes-3-<v>.ipa`,
  `Notes-LiveContainer-<v>.ipa`.
- Outils › Contrôle à distance (iCTRL) détecte les variantes installées
  (`canOpenURL` : `livecontainer://` = Note's, `notes2://`, `notes3://`).

### 2.9.2/277 — codée
- `StikKit/Services/SurvieCoordinator.swift` :
  - **Registre partagé** (App Group trouvé via les entitlements du profil
    `embedded.mobileprovision`) : `Survie/session.json` = `{id, kind, owner, createdAt,
    leaseUntil, latitude/longitude | samples[], progressIndex/Lat/Lon/Elapsed,
    trimFactor, multiplier}` + `Survie/presence-<variante>.json` (secours actifs).
  - **Battement** : l'instance propriétaire réécrit `leaseUntil` (+6 s) toutes les 2 s
    depuis un timer 1 s sur le thread principal ; progression d'itinéraire mise à jour
    par l'écran GPS (`updateRouteProgress`).
  - **Réveil des autres Note's** : au démarrage d'une session, la primaire ouvre
    `notes2://survie?id=…` / `notes3://survie?id=…` (et `livecontainer://survie?id=…`
    depuis Note's 2/3) pour les variantes détectées (`canOpenURL`). Une variante
    lancée manuellement rejoint aussi la session active (`activate` / `join`).
  - **Secours** : la variante rejointe garde l'audio silencieux
    (`BackgroundAudioManager`) et surveille la lease ; si elle expire (> 6 s sans
    battement : app tuée), elle devient propriétaire et rejoue la tâche :
    - `gps-hold` : `simulate_location` immédiat puis toutes les 4 s
      (`LocationSimulationSession.startResending`) ;
    - `gps-route` : reprise au dernier échantillon atteint (`progressIndex`) avec les
      mêmes délais (`delayFromPrevious × trimFactor / multiplier`), puis position du
      point d'arrivée tenue.
  - **Arrêt propre** : « Arrêter » dans l'écran GPS efface `session.json` + présences ;
    chaque instance voit la disparition du fichier et s'arrête (la variante qui
    rejouait la tâche appelle `LocationSimulationSession.stop()` +
    `clear_simulated_location()`).
- Hooks : `LocationSimulationView` (`beginLocalHold`, `beginLocalRoute`, `clear`,
  `updateRouteProgress`), `AppDelegate` (`activate` + URL au démarrage),
  `LCTabView.dispatchURL` (`…://survie?id=…`), `RemoteAutomationView` (état
  « Survie multi-instance » : variante, tâche, pilote, rôle, secours actifs).

### 2.11.0/280 — codée
- **Panneau déplacé** : écran dédié `SurvieMultiInstanceView` (variante, registre, session, rôle, secours actifs, Note's installés, fichier d'appairage), lié directement dans le menu de base de l'onglet Outils (section « Survie ») ; retiré de Contrôle à distance.
- **Registre** : `SurvieCoordinator` prend d'abord le conteneur App Group de LiveContainer (`LCSharedUtils.appGroupPath()`, le même pour toutes les variantes de l'équipe), puis les groupes du profil, puis repli local ; le libellé du registre est affiché sur l'écran Survie (« App Group partagé (…) » en vert, sinon orange).
- **Fichier d'appairage** : `ensurePairingAvailable()` — si la variante n'a pas son `pairingFile.plist`, il est importé depuis les conteneurs SideStore/AltStore partagés (`PairingFileStore.sideStorePairingURLs()`), appelé au lancement (`activate`) et avant toute reprise (`takeOver`). Note's 2 peut donc simuler la position sans import manuel.
- **Journal** : lignes « Survie : … » dans la Console (session ouverte, suit la session, reprise, arrêt, appairage importé).
- **Serveur local** : démarre tout seul au lancement (`AppDelegate`) ; garde Note's éveillé (audio silencieux) tant qu'il écoute ; `survie.state` exposé en RPC (état affiché dans `/remote`).

## Reste à faire / vérifier sur appareil
- Test réel : lancer le GPS (position tenue puis itinéraire) avec Note's 2 installé,
  tuer Note's (swipe), vérifier que la position continue d'être tenue par Note's 2
  (écran Outils › Contrôle à distance de Note's 2 : « Pilote : Note's 2 », « Reprise
  en cours »), puis inverser.
- Étendre la reprise à la boucle de macros iCTRL (`ictrl-boucle`) quand le moteur
  iCTRL sera complet (gestes HID / arbre d'accessibilité).
- iOS peut suspendre une variante sans audio actif : garder l'audio silencieux
  (réglage keep-alive par défaut) et ne pas tuer les apps de secours.
- Ne jamais utiliser d'app group pour un secret : uniquement l'état de session.
