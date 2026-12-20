# Plan — survie multi-instance (Note's / Note's 2 / Note's 3)

Objectif owner : le GPS simulé (et la future boucle iCTRL) doivent continuer si une
app est tuée. Les trois variantes Note's sont des apps séparées (bundle ids
`com.anonymousdev-1.note-s`, `-s2`, `-s3`) qui partagent le même code et les mêmes
App Groups (`group.com.SideStore.SideStore<team>`, `group.com.rileytestut.AltStore<team>`).

## Fait (2.9.1/276)
- Les 4 variantes sont construites du même code à chaque CI et la release publie
  désormais **tous** les IPA : `Notes-<v>.ipa`, `Notes-2-<v>.ipa`, `Notes-3-<v>.ipa`,
  `Notes-LiveContainer-<v>.ipa`.
- Outils › Contrôle à distance (iCTRL) détecte les variantes installées
  (`canOpenURL` : `livecontainer://` = Note's, `notes2://`, `notes3://` — schémas déjà
  autorisés dans `LSApplicationQueriesSchemes`).

## Architecture (à coder — 2.9.2/2.10)
1. **Registre partagé** (App Group, fichier JSON + écriture atomique) :
   `sessions/survie.json` = `{kind: "gps-hold" | "gps-route" | "ictrl-boucle",
   payload, startedAt, owner: <variant>, leaseJusquA}`.
2. **Battement de cœur** : l'instance qui possède la tâche réécrit `leaseJusquA`
   toutes les 2 s (Timer + `CFNotificationCenterGetDarwinNotifyCenter` pour réveiller
   les autres). Un fichier par variante : `sessions/<variant>.json`.
3. **Démarrage sur les autres Note's** : quand une tâche longue démarre et que des
   variantes sont installées, la primaire appelle `UIApplication.open(notes2://survie?id=…)`
   / `notes3://…` (schéma `notes://` pour la variante d'origine). Le handler d'URL
   livre le payload et la variante secondaire démarre la **même** tâche (idempotente :
   deux clients qui posent la même position GPS / rejouent la même boucle ne se gênent pas).
4. **Bascule** : si `owner` n'a pas renouvelé sa lease (> 6 s) et que la secondaire est
   vivante (audio silencieux `BackgroundAudioManager` + `beginBackgroundTask`), elle
   devient propriétaire et continue la tâche depuis le payload (même point de départ
   horaire pour un itinéraire : `t = maintenant − startedAt`, donc position identique).
5. **Arrêt propre** : Stop explicite → efface le registre + notifie les autres ;
   une secondaire ne reprend pas après un Stop volontaire.

## Contraintes
- iOS peut suspendre l'app secondaire : garder l'audio de fond (`StikKeepAliveShim`)
  actif et demander `beginBackgroundTask` au moment du handoff.
- Ne jamais utiliser d'app group pour un secret : uniquement l'état de session.
- Test appareil obligatoire : lancer le GPS, tuer Note's (swipe), vérifier que la
  position continue d'être tenue par Note's 2 ; puis inverser.
