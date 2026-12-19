# D7 — disque invité Android sur Tigris (stockage du propriétaire)

## État
- Bucket **notes-guest-gerard28** (Tigris, `https://t3.storage.dev`, région `auto`, compte du propriétaire).
- Objets : `vda-v12.qcow2` (2 057 568 256 o, qcow2, sha256 `a8dbaecc8fdcd682991b078d6bbb7df6972e459208634fa8dcbad24f17208d6a`) et `manifest.json` (manifeste officiel Husk lineage-v2).
- Le bucket reste **privé** : Tigris exige une vérification de moyen de paiement pour les buckets publics (orgs créées après le 18/05/2026). Le worker signe donc une URL GET SigV4 à la volée.

## Déploiement du worker (une fois, avec le jeton Cloudflare)
Le code est dans `distribution/_worker.js` : `/guest/vda-v12.qcow2` (et les 2 parts snapshot) répondent 302 vers une URL Tigris présignée (1 h) quand les secrets sont présents ; sinon repli sur la release publique Husk.

1. Définir les 2 secrets du projet Pages `anonymousdev-1` (jamais dans le repo) :
   ```
   wrangler pages secret put TIGRIS_ACCESS_KEY_ID --project-name anonymousdev-1
   wrangler pages secret put TIGRIS_SECRET_ACCESS_KEY --project-name anonymousdev-1
   ```
   (ou dashboard Cloudflare → Workers & Pages → anonymousdev-1 → Settings → Environment variables → Production, type Secret.)
2. Redéployer le site avec le `_worker.js` de ce dépôt (les secrets ne prennent effet qu'au déploiement suivant) :
   ```
   wrangler pages deploy <staging> --project-name anonymousdev-1 --branch main
   ```

## E2E attendu
```
curl -sI https://anonymousdev-1.pages.dev/guest/manifest.json     # 200, manifeste officiel
curl -s -D - -o /dev/null https://anonymousdev-1.pages.dev/guest/vda-v12.qcow2 | grep -iE "^HTTP|^location"
#   302 → location = https://t3.storage.dev/notes-guest-gerard28/vda-v12.qcow2?X-Amz-...
curl -sL -r 0-3 https://anonymousdev-1.pages.dev/guest/vda-v12.qcow2 | xxd   # 51 46 49 fb (magic qcow2)
curl -sI https://anonymousdev-1.pages.dev/notes-2.7.0.ipa          # IPA intacte
```
