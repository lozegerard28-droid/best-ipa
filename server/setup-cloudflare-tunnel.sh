#!/usr/bin/env bash
#
# Note's — accès HTTPS par Cloudflare Tunnel.
#
# Le tunnel Cloudflare est maintenant intégré au script principal
# d'installation du serveur (install-notes-sync.sh) avec l'option
# --cloudflare-tunnel : installation du serveur, cloudflared, tunnel, DNS et
# vérification HTTPS en une seule commande, pour n'importe quel domaine.
#
#   curl -fsSL https://notes-sync-server.pages.dev/server/install-notes-sync.sh \
#     | sudo bash -s -- --auto --domain sync.exemple.com --cloudflare-tunnel
#
# Ce script de compatibilité relance simplement l'installateur principal avec
# --cloudflare-tunnel. Il accepte les mêmes options que l'installateur, ainsi
# que --name <nom> (équivalent de --tunnel-name).
#
set -euo pipefail

INSTALLER_URL="${NOTES_SYNC_INSTALLER_URL:-https://notes-sync-server.pages.dev/server/install-notes-sync.sh}"

say() { printf '%s\n' "$*"; }
die() { printf 'Erreur : %s\n' "$*" >&2; exit 1; }

args=()
has_auto=0
has_domain=0
has_help=0
while [ $# -gt 0 ]; do
    case "$1" in
        --name)
            [ $# -ge 2 ] || die "--name attend une valeur"
            args+=("--tunnel-name" "$2"); shift ;;
        --name=*) args+=("--tunnel-name=${1#*=}") ;;
        --auto) has_auto=1; args+=("$1") ;;
        --domain|--domain=*) has_domain=1; args+=("$1") ;;
        -h|--help) has_help=1; args+=("$1") ;;
        *) args+=("$1") ;;
    esac
    shift
done

if [ "$has_help" -eq 1 ]; then
    say "Note's — Cloudflare Tunnel (intégré au script principal install-notes-sync.sh)."
    say ""
    say "Usage :"
    say "  curl -fsSL ${INSTALLER_URL} | sudo bash -s -- --auto --domain <domaine> --cloudflare-tunnel"
    say ""
    say "Ce script de compatibilité ajoute --cloudflare-tunnel et relance l'installateur"
    say "principal (installation/mise à jour du serveur + tunnel + DNS + vérification HTTPS)."
    say "Options transmises : --domain <domaine>, --email <adresse>, --https, --no-https,"
    say "  --port <port>, --dir <dossier>, --token <code>, --config <fichier>,"
    say "  --tunnel-name <nom> (ou --name <nom>), --auto, --server-source <url>."
    say ""
    say "Exemple universel (remplace sync.exemple.com par ton domaine géré par Cloudflare) :"
    say "  curl -fsSL ${INSTALLER_URL} \\"
    say "    | sudo bash -s -- --auto --domain sync.exemple.com --cloudflare-tunnel"
    exit 0
fi

# Sans --auto, si un domaine est fourni, on reste non interactif (comme
# l'ancien script guidé qui ne posait que la question du domaine).
if [ "$has_domain" -eq 1 ] && [ "$has_auto" -eq 0 ]; then
    for a in "${args[@]+"${args[@]}"}"; do
        if [ "$a" = "--auto" ]; then has_auto=1; break; fi
    done
    if [ "$has_auto" -eq 0 ]; then
        args=("--auto" "${args[@]+"${args[@]}"}")
    fi
fi

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd || true)"
if [ -n "${SELF_DIR:-}" ] && [ -f "${SELF_DIR}/install-notes-sync.sh" ]; then
    exec bash "${SELF_DIR}/install-notes-sync.sh" --cloudflare-tunnel "${args[@]+"${args[@]}"}"
fi

tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT
curl -fsSL "$INSTALLER_URL" -o "$tmp" || die "téléchargement de l'installateur impossible : $INSTALLER_URL"
set +e
bash "$tmp" --cloudflare-tunnel "${args[@]+"${args[@]}"}"
status=$?
set -e
rm -f "$tmp"
trap - EXIT
exit "$status"
