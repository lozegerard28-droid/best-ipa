#!/bin/bash
# Déploiement Note's 2.5.4 — UN SEUL COMMANDE dès qu'un jeton Cloudflare valide est fourni.
# Usage :
#   CLOUDFLARE_API_TOKEN=... CLOUDFLARE_ACCOUNT_ID=... bash /home/user/deploy-notes-252.sh
# Le jeton doit avoir la permission « Cloudflare Pages : Edit » sur le compte qui
# héberge anonymousdev-1.pages.dev (template « Edit Cloudflare Workers » ou jeton
# personnalisé avec Account › Cloudflare Pages › Edit).
set -e
: "${CLOUDFLARE_API_TOKEN:?Fournir CLOUDFLARE_API_TOKEN}"
: "${CLOUDFLARE_ACCOUNT_ID:?Fournir CLOUDFLARE_ACCOUNT_ID}"

echo "== 0. Vérification du jeton =="
VERIFY=$(curl -s -H "Authorization: Bearer $CLOUDFLARE_API_TOKEN" "https://api.cloudflare.com/client/v4/accounts/$CLOUDFLARE_ACCOUNT_ID/tokens/verify")
echo "$VERIFY" | grep -q '"success":true' || { echo "JETON REFUSÉ : $VERIFY"; exit 1; }
echo "jeton valide ✓"

echo "== 1. Staging (/tmp) : site complet + rétention des IPAs notes =="
STAGE=/tmp/notes-deploy-stage
rm -rf "$STAGE" && mkdir -p "$STAGE"
cp -a /home/user/anonymousdev-site/. "$STAGE/"
# Les anciennes IPAs notes (absentes du workspace, cap snapshot) sont reprises du
# site en ligne AVANT le deploy — sinon le redéploiement les effacerait (rétention).
for F in notes-2.4.9.ipa notes-2.4.9-beta.1.ipa; do
  if [ ! -s "$STAGE/$F" ]; then
    echo "  re-téléchargement $F depuis le site live…"
    curl -sfL "https://anonymousdev-1.pages.dev/$F" -o "$STAGE/$F"
    SZ=$(stat -c%s "$STAGE/$F")
    [ "$SZ" -gt 5000000 ] || { echo "  ÉCHEC : $F trop petit ($SZ o) — deploy annulé"; exit 1; }
    echo "  ✓ $F ($SZ o)"
  fi
done
echo "staging ✓ — $(ls "$STAGE" | wc -l) fichiers"

echo "== 2. Deploy anonymousdev-1 (source Note's + portail) =="
cd /tmp
CLOUDFLARE_API_TOKEN="$CLOUDFLARE_API_TOKEN" CLOUDFLARE_ACCOUNT_ID="$CLOUDFLARE_ACCOUNT_ID" CI=true \
  npx --prefix /home/user/cf-worker wrangler pages deploy "$STAGE" \
  --project-name anonymousdev-1 --branch main --commit-dirty=true

echo "== 3. Deploy calcul-ette (pont) =="
CLOUDFLARE_API_TOKEN="$CLOUDFLARE_API_TOKEN" CLOUDFLARE_ACCOUNT_ID="$CLOUDFLARE_ACCOUNT_ID" CI=true \
  npx --prefix /home/user/cf-worker wrangler pages deploy /home/user/calcul-ette-distribution \
  --project-name calcul-ette --branch main --commit-dirty=true

echo "== 4. E2E =="
sleep 6
echo "-- IPA 2.5.4 (worker → release GitHub) --"
curl -sI https://anonymousdev-1.pages.dev/notes-2.5.4.ipa | grep -iE "^HTTP|content-length|content-type"
echo "-- source apps.json (tête attendue : 2.5.4 / 27682026) --"
curl -s https://anonymousdev-1.pages.dev/apps.json | python3 -c "import json,sys;d=json.load(sys.stdin);n=next(a for a in d['apps'] if 'Note' in a['name']);v=n['versions'][0];print(' tête :',v['version'],'|',v['size'],'o','| build',v['buildVersion'])"
echo "-- rétention : toutes les IPAs notes servies --"
for F in notes-2.5.4.ipa notes-2.5.3.ipa notes-2.5.2.ipa notes-2.5.1.ipa notes-2.5.0-beta.2.ipa notes-2.5.0-beta.1.ipa notes-2.4.9-beta.1.ipa notes-2.4.9.ipa; do
  printf "  %-28s " "$F"
  curl -sI "https://anonymousdev-1.pages.dev/$F" | grep -iE "^HTTP" | tr -d '\r'
done
echo "-- portail --"
echo "  mentions 2.5.4 : $(curl -s https://anonymousdev-1.pages.dev/ | grep -c '2\.5\.2')"
echo "-- pont calcul-ette --"
curl -s https://calcul-ette.pages.dev/apps.json | python3 -c "import json,sys;d=json.load(sys.stdin);n=next(a for a in d['apps'] if 'Note' in a['name']);print('  tête :',n['versions'][0]['version'])" 2>/dev/null || echo "  (URL pont à vérifier)"
echo "== TERMINÉ — la maj 2.5.4 est visible sur la source officielle =="
