#!/usr/bin/env bash
#
# Note's — installation du serveur de synchronisation en UNE COMMANDE.
#
#   Interactive :
#     curl -fsSL https://notes-sync-server.pages.dev/server/install-notes-sync.sh | sudo bash
#
#   100 % automatique :
#     curl -fsSL https://notes-sync-server.pages.dev/server/install-notes-sync.sh \
#       | sudo bash -s -- --auto --domain sync.example.com --https --email moi@example.com --token 0123456789abcdef0123456789abcdef
#
#   Avec un dossier personnalisé :
#     curl -fsSL https://notes-sync-server.pages.dev/server/install-notes-sync.sh \
#       | sudo bash -s -- --auto --no-https --dir "/srv/notes-sync" --token 0123456789abcdef0123456789abcdef
#
# Tout est installé dans un seul dossier choisi par l'utilisateur (défaut :
# /var/www/Note's) : le serveur (Python 3, sans dépendance externe), la
# configuration, les fichiers synchronisés (sous-dossier data) et l'état HTTPS.
# Le script crée un utilisateur système dédié, le service systemd isolé
# « notes-sync » (activé au démarrage, redémarrage automatique) et — si un nom
# de domaine est fourni avec HTTPS — Caddy pour le certificat Let's Encrypt
# automatique, ou Cloudflare Tunnel (--cloudflare-tunnel) sans certificat ni
# port à ouvrir. Il est idempotent et déplace les données d'une ancienne
# installation vers le nouveau dossier.
#
set -euo pipefail

RAW_BASE="https://notes-sync-server.pages.dev/server"
DEFAULT_SERVER_SOURCE="${RAW_BASE}/notes_sync_server.py"
DEFAULT_ROOT="/var/www/Note's"
DEFAULT_PORT="8787"
LEGACY_CONFIG="/etc/notes-sync/config.json"
LEGACY_INSTALL_DIR="/opt/notes-sync"
LEGACY_DATA_DIR="/var/lib/notes-sync"
STATE_POINTER="/etc/notes-sync/root"
SYSTEMD_DIR="/etc/systemd/system"

AUTO=0
DOMAIN=""
EMAIL=""
HTTPS=""            # "" = automatique, "1" = oui, "0" = non
CLOUDFLARE_TUNNEL=0 # "1" = HTTPS par Cloudflare Tunnel (sans Caddy)
TUNNEL_NAME=""
TUNNEL_NAME_GIVEN=0
PORT="$DEFAULT_PORT"
PORT_GIVEN=0
TOKEN=""
ROOT_DIR="$DEFAULT_ROOT"
DIR_GIVEN=0
CONFIG_PATH=""
SERVER_SOURCE="${NOTES_SYNC_SERVER_SOURCE:-$DEFAULT_SERVER_SOURCE}"
CADDY_VERSION="${CADDY_VERSION:-2.8.4}"

EXISTING_ROOT=""
EXISTING_CONFIG=""
EXISTING_TOKEN=""
EXISTING_PORT=""
LEGACY_TOKEN=""
LEGACY_PORT=""
LEGACY_DATA="$LEGACY_DATA_DIR"
MIGRATE_LEGACY=0
MIGRATED_FROM=""
MIGRATION_MODE=""

say() { printf '%s\n' "$*"; }
warn() { printf 'Attention : %s\n' "$*" >&2; }
die() { printf 'Erreur : %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<'EOF'
Note's — serveur de synchronisation, installation en une commande.

Usage :
  sudo bash install-notes-sync.sh [options]        (ou via curl | sudo bash -s -- [options])

Options :
  --auto                 Installation 100 % automatique (aucune question).
  --domain <domaine>     Nom de domaine qui pointe vers ce serveur (ex. sync.example.com).
                         Vide = pas de domaine (accès par IP et port).
  --email <adresse>      Adresse e-mail pour Let's Encrypt (facultatif).
  --https                Active HTTPS avec certificat Let's Encrypt automatique (Caddy).
  --no-https             Désactive HTTPS (HTTP simple sur le port choisi).
  --cloudflare-tunnel    Active HTTPS via Cloudflare Tunnel (cloudflared) au lieu de Caddy.
                         Demande un domaine géré par Cloudflare ; aucun port entrant à ouvrir.
                         Une page d'autorisation Cloudflare s'ouvre dans le navigateur (une fois).
  --tunnel-name <nom>    Nom du tunnel Cloudflare (défaut : notes-sync-<domaine>).
  --port <port>          Port interne du serveur (défaut : 8787).
  --dir <dossier>        Dossier d'installation de la synchronisation (défaut : /var/www/Note's).
                         Contient le programme, config.json, data/ (fichiers synchronisés)
                         et l'état HTTPS. Un dossier existant est conservé et ses données
                         d'une ancienne installation sont déplacées automatiquement.
  --token <code>         Code d'accès : 16 caractères minimum (lettres, chiffres, . _ -).
                         Défaut : le code d'une installation existante, sinon 32 caractères
                         hexadécimaux aléatoires.
  --config <fichier>     Fichier de configuration (défaut : <dossier>/config.json).
  --server-source <url>  Source du script serveur (https://… ou file:///…).
  -h, --help             Affiche cette aide.

Sans --auto, le script pose les questions (nom de domaine, mode HTTPS Let's Encrypt
ou Cloudflare Tunnel, e-mail, port, dossier d'installation, code d'accès) depuis le terminal.

Exemples :
  Interactive :
    curl -fsSL https://notes-sync-server.pages.dev/server/install-notes-sync.sh | sudo bash

  Automatique avec domaine et HTTPS :
    curl -fsSL https://notes-sync-server.pages.dev/server/install-notes-sync.sh \
      | sudo bash -s -- --auto --domain sync.example.com --https --email moi@example.com --token 0123456789abcdef0123456789abcdef

  Automatique avec domaine et Cloudflare Tunnel (universel, n'importe quel domaine) :
    curl -fsSL https://notes-sync-server.pages.dev/server/install-notes-sync.sh \
      | sudo bash -s -- --auto --domain sync.example.com --cloudflare-tunnel --token 0123456789abcdef0123456789abcdef

  Automatique sans domaine (HTTP sur le port 8787) :
    curl -fsSL https://notes-sync-server.pages.dev/server/install-notes-sync.sh \
      | sudo bash -s -- --auto --no-https --port 8787 --token 0123456789abcdef0123456789abcdef

  Automatique avec un dossier au choix :
    curl -fsSL https://notes-sync-server.pages.dev/server/install-notes-sync.sh \
      | sudo bash -s -- --auto --no-https --dir "/srv/notes-sync" --token 0123456789abcdef0123456789abcdef
EOF
}

# --- Validations -----------------------------------------------------------

valid_domain() {
    local d="$1"
    [ -n "$d" ] || return 1
    [ "${#d}" -le 253 ] || return 1
    [[ "$d" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]] || return 1
    case "$d" in
        *..*|*.-*|*-.*) return 1 ;;
    esac
    return 0
}

valid_email() {
    local e="$1"
    [ -z "$e" ] && return 0
    [[ "$e" =~ ^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$ ]]
}

valid_port() {
    local p="$1"
    [[ "$p" =~ ^[0-9]+$ ]] || return 1
    [ "$p" -ge 1 ] && [ "$p" -le 65535 ]
}

valid_tunnel_name() {
    local n="$1"
    [ -n "$n" ] || return 1
    [ "${#n}" -le 60 ] || return 1
    [[ "$n" =~ ^[A-Za-z0-9._-]+$ ]]
}

valid_token() {
    local t="$1"
    [ -n "$t" ] || return 1
    [ "${#t}" -ge 16 ] || return 1
    [ "${#t}" -le 128 ] || return 1
    [[ "$t" =~ ^[A-Za-z0-9._-]+$ ]]
}

# Chemin absolu, longueur raisonnable, sans caractères qui casseraient les
# fichiers systemd, cron ou shell (guillemets, \, $, %, accent grave, contrôle).
# Les espaces, apostrophes et lettres accentuées sont acceptés.
valid_path() {
    local p="$1"
    [ -n "$p" ] || return 1
    [ "${#p}" -le 512 ] || return 1
    case "$p" in
        /*) ;;
        *) return 1 ;;
    esac
    case "$p" in
        *$'\n'*|*$'\r'*|*$'\t'*) return 1 ;;
    esac
    if printf '%s' "$p" | LC_ALL=C grep -q '[[:cntrl:]"\\$%`]'; then
        return 1
    fi
    return 0
}

# Refuse d'installer directement dans un dossier système ou dans /etc, /usr…
is_system_dir() {
    case "$1" in
        /|/bin|/boot|/dev|/etc|/home|/lib|/lib32|/lib64|/libx32|/media|/mnt|/opt|/proc|/root|/run|/sbin|/srv|/sys|/tmp|/usr|/var|/var/www|/var/lib|/var/tmp|/usr/local)
            return 0 ;;
        /etc/*|/usr/*|/bin/*|/sbin/*|/lib/*|/lib32/*|/lib64/*|/libx32/*|/proc/*|/sys/*|/dev/*|/run/*|/boot/*|/root/*)
            return 0 ;;
    esac
    return 1
}

normalize_dir() {
    local d="$1"
    while [ "${#d}" -gt 1 ] && [ "${d%/}" != "$d" ]; do
        d="${d%/}"
    done
    if command -v realpath >/dev/null 2>&1; then
        local r=""
        r="$(realpath -m -- "$d" 2>/dev/null || true)"
        if [ -n "$r" ]; then
            d="$r"
        fi
    fi
    printf '%s' "$d"
}

dir_has_files() {
    [ -d "$1" ] && [ -n "$(ls -A "$1" 2>/dev/null || true)" ]
}

json_get() {
    # json_get <fichier> <clé> — affiche la valeur (texte ou nombre) ou rien.
    local file="$1" key="$2"
    command -v python3 >/dev/null 2>&1 || return 0
    [ -r "$file" ] || return 0
    python3 - "$file" "$key" <<'PYEOF' 2>/dev/null || true
import json, sys
try:
    with open(sys.argv[1], encoding="utf-8") as f:
        data = json.load(f)
    value = data.get(sys.argv[2]) if isinstance(data, dict) else None
    if isinstance(value, bool) or not isinstance(value, (str, int)):
        value = ""
    sys.stdout.write(str(value))
except Exception:
    pass
PYEOF
}

gen_token() {
    if command -v openssl >/dev/null 2>&1; then
        openssl rand -hex 16
    else
        od -An -N16 -tx1 /dev/urandom 2>/dev/null | tr -d ' \n'
    fi
}

ask() {
    # ask "<question>" "<défaut>" — lit la réponse sur le terminal (/dev/tty),
    # car stdin est le script lui-même quand on fait « curl … | sudo bash ».
    local prompt="$1" default="${2:-}" answer=""
    if [ -n "$default" ]; then
        printf '%s [%s] : ' "$prompt" "$default" >&3
    else
        printf '%s : ' "$prompt" >&3
    fi
    IFS= read -r answer <&3 || answer=""
    if [ -z "$answer" ]; then
        answer="$default"
    fi
    printf '%s' "$answer"
}

stop_pid_file() {
    # Arrête le processus dont le PID est dans le fichier, seulement si sa
    # ligne de commande correspond bien (serveur ou Caddy).
    local file="$1" kind="${2:-server}" pid="" matched=0
    [ -f "$file" ] || return 0
    IFS= read -r pid < "$file" 2>/dev/null || pid=""
    if [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null; then
        local cmdline=""
        if [ -r "/proc/$pid/cmdline" ]; then
            cmdline="$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null || true)"
        fi
        if [ "$kind" = "caddy" ]; then
            if [ -z "$cmdline" ] || printf '%s' "$cmdline" | grep -q "caddy"; then
                matched=1
            fi
        else
            if [ -z "$cmdline" ] || printf '%s' "$cmdline" | grep -q "notes_sync_server.py"; then
                matched=1
            fi
        fi
        if [ "$matched" -eq 1 ]; then
            kill "$pid" 2>/dev/null || true
            local i=0
            while kill -0 "$pid" 2>/dev/null && [ "$i" -lt 20 ]; do
                sleep 0.1
                i=$((i + 1))
            done
            if kill -0 "$pid" 2>/dev/null; then
                kill -9 "$pid" 2>/dev/null || true
            fi
        fi
    fi
    rm -f "$file" 2>/dev/null || true
}

migrate_legacy_data() {
    # migrate_legacy_data <ancien dossier> <nouveau dossier> — déplace (même
    # disque) ou copie (disques différents) les fichiers synchronisés.
    local src="$1" dst="$2"
    [ -d "$src" ] || return 0
    [ -d "${src}/files" ] || return 0
    dir_has_files "${src}/files" || return 0
    MIGRATED_FROM="$src"
    if [ -d "${dst}/files" ] && dir_has_files "${dst}/files"; then
        return 0
    fi
    mkdir -p "$dst"
    local src_dev="" dst_dev=""
    src_dev="$(stat -c %d "$src" 2>/dev/null || true)"
    dst_dev="$(stat -c %d "$dst" 2>/dev/null || true)"
    if [ -n "$src_dev" ] && [ "$src_dev" = "$dst_dev" ]; then
        rmdir "${dst}/files" 2>/dev/null || true
        if mv "${src}/files" "${dst}/files" 2>/dev/null; then
            if [ -f "${src}/index.json" ]; then
                mv "${src}/index.json" "${dst}/index.json" 2>/dev/null || true
            fi
            MIGRATION_MODE="déplacées"
            return 0
        fi
        mkdir -p "${dst}/files"
    fi
    # Copie sur un autre disque : l'ancien dossier est conservé.
    if ! cp -a "${src}/files/." "${dst}/files/" 2>/dev/null; then
        die "copie des données impossible depuis ${src} vers ${dst}"
    fi
    if [ -f "${src}/index.json" ]; then
        if ! cp -a "${src}/index.json" "${dst}/index.json" 2>/dev/null; then
            rm -f "${dst}/index.json" 2>/dev/null || true
        fi
    else
        rm -f "${dst}/index.json" 2>/dev/null || true
    fi
    MIGRATION_MODE="copiées (l'ancien dossier ${src} est conservé)"
}

# --- Lecture des arguments -------------------------------------------------

while [ $# -gt 0 ]; do
    case "$1" in
        --auto) AUTO=1 ;;
        --domain)
            [ $# -ge 2 ] || die "--domain attend une valeur"
            DOMAIN="$2"; shift ;;
        --domain=*) DOMAIN="${1#*=}" ;;
        --email)
            [ $# -ge 2 ] || die "--email attend une valeur"
            EMAIL="$2"; shift ;;
        --email=*) EMAIL="${1#*=}" ;;
        --https) HTTPS="1" ;;
        --no-https) HTTPS="0" ;;
        --cloudflare-tunnel|--tunnel) CLOUDFLARE_TUNNEL=1 ;;
        --tunnel-name)
            [ $# -ge 2 ] || die "--tunnel-name attend une valeur"
            TUNNEL_NAME="$2"; TUNNEL_NAME_GIVEN=1; shift ;;
        --tunnel-name=*) TUNNEL_NAME="${1#*=}"; TUNNEL_NAME_GIVEN=1 ;;
        --port)
            [ $# -ge 2 ] || die "--port attend une valeur"
            PORT="$2"; PORT_GIVEN=1; shift ;;
        --port=*) PORT="${1#*=}"; PORT_GIVEN=1 ;;
        --dir)
            [ $# -ge 2 ] || die "--dir attend une valeur"
            ROOT_DIR="$2"; DIR_GIVEN=1; shift ;;
        --dir=*) ROOT_DIR="${1#*=}"; DIR_GIVEN=1 ;;
        --data-dir|--install-dir)
            warn "option $1 dépréciée : utilise --dir <dossier> (dossier unique d'installation)."
            [ $# -ge 2 ] || die "$1 attend une valeur"
            ROOT_DIR="$2"; DIR_GIVEN=1; shift ;;
        --data-dir=*|--install-dir=*)
            warn "option ${1%%=*} dépréciée : utilise --dir <dossier> (dossier unique d'installation)."
            ROOT_DIR="${1#*=}"; DIR_GIVEN=1 ;;
        --token)
            [ $# -ge 2 ] || die "--token attend une valeur"
            TOKEN="$2"; shift ;;
        --token=*) TOKEN="${1#*=}" ;;
        --config)
            [ $# -ge 2 ] || die "--config attend une valeur"
            CONFIG_PATH="$2"; shift ;;
        --config=*) CONFIG_PATH="${1#*=}" ;;
        --server-source)
            [ $# -ge 2 ] || die "--server-source attend une valeur"
            SERVER_SOURCE="$2"; shift ;;
        --server-source=*) SERVER_SOURCE="${1#*=}" ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; die "option inconnue : $1" ;;
    esac
    shift
done

# --- Droits et installation existante --------------------------------------

[ "$(id -u)" -eq 0 ] || die "ce script doit être lancé en root (sudo)."

if [ -r "$STATE_POINTER" ]; then
    first_line=""
    IFS= read -r first_line < "$STATE_POINTER" 2>/dev/null || first_line=""
    if valid_path "$first_line" && [ -d "$first_line" ] && ! is_system_dir "$first_line"; then
        EXISTING_ROOT="$first_line"
    fi
fi
if [ -z "$EXISTING_ROOT" ] && [ -f "${DEFAULT_ROOT}/config.json" ]; then
    EXISTING_ROOT="$DEFAULT_ROOT"
fi
if [ -n "$CONFIG_PATH" ] && [ -f "$CONFIG_PATH" ]; then
    EXISTING_CONFIG="$CONFIG_PATH"
elif [ -n "$EXISTING_ROOT" ] && [ -f "${EXISTING_ROOT}/config.json" ]; then
    EXISTING_CONFIG="${EXISTING_ROOT}/config.json"
fi
if [ -n "$EXISTING_CONFIG" ]; then
    EXISTING_TOKEN="$(json_get "$EXISTING_CONFIG" token)"
    EXISTING_PORT="$(json_get "$EXISTING_CONFIG" port)"
fi
if [ -f "$LEGACY_CONFIG" ]; then
    LEGACY_TOKEN="$(json_get "$LEGACY_CONFIG" token)"
    LEGACY_PORT="$(json_get "$LEGACY_CONFIG" port)"
    legacy_data="$(json_get "$LEGACY_CONFIG" dataDir)"
    if valid_path "$legacy_data" && ! is_system_dir "$legacy_data"; then
        LEGACY_DATA="$legacy_data"
    fi
fi
if [ -z "$EXISTING_PORT" ] && valid_port "$LEGACY_PORT"; then
    EXISTING_PORT="$LEGACY_PORT"
fi

# --- Questions (mode interactif) ou valeurs par défaut (mode automatique) ---

if [ "$AUTO" -eq 0 ]; then
    if ! exec 3<>/dev/tty 2>/dev/null; then
        die "aucun terminal interactif pour poser les questions. Utilise le mode automatique : --auto --domain <domaine> --https --email <email> --token <code> (ou --auto --no-https)."
    fi
    say "Installation du serveur de synchronisation Note's"
    if [ -n "$EXISTING_ROOT" ]; then
        say "Installation existante détectée : ${EXISTING_ROOT}"
    fi
    say "Appuie sur Entrée pour accepter la valeur entre crochets."
    say ""

    DOMAIN="$(ask "Nom de domaine qui pointe vers ce serveur (vide = sans domaine, accès par IP)" "$DOMAIN")"
    if [ -n "$DOMAIN" ]; then
        if [ "$CLOUDFLARE_TUNNEL" -eq 0 ] && [ "$TUNNEL_NAME_GIVEN" -eq 0 ] && [ -z "$HTTPS" ]; then
            answer="$(ask "Accès HTTPS : Cloudflare Tunnel (o) ou Let's Encrypt via Caddy (n) ?" "n")"
            case "$answer" in
                o|O|oui|Oui|y|Y|yes|YES) CLOUDFLARE_TUNNEL=1 ;;
            esac
        fi
        if [ "$CLOUDFLARE_TUNNEL" -eq 1 ]; then
            HTTPS="0"
        else
            EMAIL="$(ask "Adresse e-mail pour Let's Encrypt (facultatif)" "$EMAIL")"
            if [ -z "$HTTPS" ]; then
                answer="$(ask "Activer HTTPS automatiquement avec Let's Encrypt ? (o/n)" "o")"
                case "$answer" in
                    o|O|oui|Oui|y|Y|yes|YES) HTTPS="1" ;;
                    *) HTTPS="0" ;;
                esac
            fi
        fi
    else
        HTTPS="${HTTPS:-0}"
        if [ "$CLOUDFLARE_TUNNEL" -eq 1 ]; then
            die "--cloudflare-tunnel demande un nom de domaine (--domain)."
        fi
        if [ "$HTTPS" = "1" ]; then
            die "--https demande un nom de domaine (--domain)."
        fi
    fi
    if [ "$PORT_GIVEN" -eq 0 ] && valid_port "$EXISTING_PORT"; then
        PORT="$EXISTING_PORT"
    fi
    PORT="$(ask "Port interne du serveur" "$PORT")"
    ROOT_DIR="$(ask "Dossier d'installation de la synchronisation" "${EXISTING_ROOT:-$ROOT_DIR}")"
    case "$ROOT_DIR" in
        /*) ;;
        *) die "le dossier d'installation doit être un chemin absolu (exemple : /var/www/Note's) : ${ROOT_DIR}" ;;
    esac
    ROOT_DIR="$(normalize_dir "$ROOT_DIR")"
    if ! valid_path "$ROOT_DIR" || is_system_dir "$ROOT_DIR"; then
        die "dossier d'installation invalide : ${ROOT_DIR} — choisis un sous-dossier dédié, par exemple /var/www/Note's (chemin absolu, sans guillemets, \\, \$, % ni caractères de contrôle)."
    fi
    if [ -e "$ROOT_DIR" ] && [ ! -d "$ROOT_DIR" ]; then
        die "un fichier existe déjà à cet emplacement : ${ROOT_DIR}"
    fi
    root_data="${ROOT_DIR}/data"
    default_token="${TOKEN:-${EXISTING_TOKEN:-${LEGACY_TOKEN:-$(gen_token)}}}"
    TOKEN="$(ask "Code d'accès du serveur (saisis le tien ou garde celui proposé)" "$default_token")"
    if [ -n "$LEGACY_DATA" ] && [ "$LEGACY_DATA" != "$root_data" ] && dir_has_files "${LEGACY_DATA}/files" && ! dir_has_files "${root_data}/files"; then
        answer="$(ask "Données existantes trouvées dans ${LEGACY_DATA}. Les déplacer vers ${root_data} ? (o/n)" "o")"
        case "$answer" in
            o|O|oui|Oui|y|Y|yes|YES) MIGRATE_LEGACY=1 ;;
            *) MIGRATE_LEGACY=0 ;;
        esac
    fi
    exec 3<&- 3>&-
    say ""
else
    if [ "$CLOUDFLARE_TUNNEL" -eq 1 ]; then
        [ -n "$DOMAIN" ] || die "--cloudflare-tunnel demande un nom de domaine (--domain)."
        HTTPS="0"
    fi
    if [ -z "$HTTPS" ]; then
        if [ -n "$DOMAIN" ]; then HTTPS="1"; else HTTPS="0"; fi
    fi
    if [ "$HTTPS" = "1" ] && [ -z "$DOMAIN" ]; then
        die "--https demande un nom de domaine (--domain)."
    fi
    if [ "$DIR_GIVEN" -eq 0 ] && [ -n "$EXISTING_ROOT" ]; then
        ROOT_DIR="$EXISTING_ROOT"
    fi
    if [ "$PORT_GIVEN" -eq 0 ] && valid_port "$EXISTING_PORT"; then
        PORT="$EXISTING_PORT"
    fi
    if [ -z "$TOKEN" ]; then
        TOKEN="${EXISTING_TOKEN:-${LEGACY_TOKEN:-$(gen_token)}}"
    fi
    case "$ROOT_DIR" in
        /*) ;;
        *) die "le dossier d'installation doit être un chemin absolu (exemple : /var/www/Note's) : ${ROOT_DIR}" ;;
    esac
    ROOT_DIR="$(normalize_dir "$ROOT_DIR")"
fi

# --- Validations finales et chemins ----------------------------------------

if ! valid_path "$ROOT_DIR"; then
    die "dossier d'installation invalide : ${ROOT_DIR} — exemple : /var/www/Note's (chemin absolu, sans guillemets, \\, \$, % ni caractères de contrôle)."
fi
if is_system_dir "$ROOT_DIR"; then
    die "dossier interdit (dossier système) : ${ROOT_DIR} — choisis un sous-dossier dédié, par exemple /var/www/Note's."
fi
if [ -e "$ROOT_DIR" ] && [ ! -d "$ROOT_DIR" ]; then
    die "un fichier existe déjà à cet emplacement : ${ROOT_DIR}"
fi

if [ -n "$DOMAIN" ] && ! valid_domain "$DOMAIN"; then
    die "nom de domaine invalide : $DOMAIN"
fi
if [ "$CLOUDFLARE_TUNNEL" -eq 1 ]; then
    [ -n "$DOMAIN" ] || die "--cloudflare-tunnel demande un nom de domaine (--domain)."
    case "$DOMAIN" in
        *.*) ;;
        *) die "nom de domaine incomplet : $DOMAIN (ex. sync.exemple.com)" ;;
    esac
    if [ -z "$TUNNEL_NAME" ]; then
        TUNNEL_NAME="notes-sync-$(printf '%s' "$DOMAIN" | tr '[:upper:].' '[:lower:]-' | tr -cd 'a-z0-9-' | cut -c1-45)"
    fi
    valid_tunnel_name "$TUNNEL_NAME" || die "nom de tunnel invalide : $TUNNEL_NAME (lettres, chiffres, . _ - ; 60 caractères max)."
fi
valid_email "$EMAIL" || die "adresse e-mail invalide : $EMAIL"
valid_port "$PORT" || die "port invalide : $PORT (attendu 1-65535)"
[ -n "$TOKEN" ] || die "code d'accès vide"
case "$TOKEN" in
    *$'\n'*|*$'\r'*) die "le code d'accès ne doit pas contenir de retour à la ligne" ;;
esac
valid_token "$TOKEN" || die "code d'accès invalide : au moins 16 caractères, lettres, chiffres, points, tirets et tirets bas uniquement"

DATA_DIR="${ROOT_DIR}/data"
INSTALL_DIR="${ROOT_DIR}"
SERVER_DEST="${ROOT_DIR}/notes_sync_server.py"
CADDYFILE="${ROOT_DIR}/Caddyfile"
CADDY_DATA_DIR="${ROOT_DIR}/.caddy"
if [ -z "$CONFIG_PATH" ]; then
    CONFIG_PATH="${ROOT_DIR}/config.json"
else
    while [ "${#CONFIG_PATH}" -gt 1 ] && [ "${CONFIG_PATH%/}" != "$CONFIG_PATH" ]; do
        CONFIG_PATH="${CONFIG_PATH%/}"
    done
    if ! valid_path "$CONFIG_PATH"; then
        die "chemin de configuration invalide : ${CONFIG_PATH}"
    fi
    if [ "$CONFIG_PATH" = "/" ] || [ -d "$CONFIG_PATH" ]; then
        die "chemin de configuration invalide : ${CONFIG_PATH}"
    fi
fi

if [ "$HTTPS" = "1" ] || [ "$CLOUDFLARE_TUNNEL" -eq 1 ]; then
    BIND_HOST="127.0.0.1"
    PUBLIC_URL="https://${DOMAIN}"
else
    BIND_HOST="0.0.0.0"
    PUBLIC_URL=""
fi

# Migration automatique en mode --auto (sans question).
if [ "$AUTO" -eq 1 ] && [ -n "$LEGACY_DATA" ] && [ "$LEGACY_DATA" != "$DATA_DIR" ] \
    && dir_has_files "${LEGACY_DATA}/files" && ! dir_has_files "${DATA_DIR}/files"; then
    MIGRATE_LEGACY=1
fi

say "→ Préparation du serveur Note's (dossier : ${ROOT_DIR})…"

# --- Dépendances -----------------------------------------------------------

packages=()
command -v python3 >/dev/null 2>&1 || packages+=(python3)
command -v curl >/dev/null 2>&1 || packages+=(curl)
command -v openssl >/dev/null 2>&1 || packages+=(openssl)
[ -d /etc/ssl/certs ] || packages+=(ca-certificates)

if [ "${#packages[@]}" -gt 0 ]; then
    say "→ Installation des paquets manquants : ${packages[*]}"
    if command -v apt-get >/dev/null 2>&1; then
        export DEBIAN_FRONTEND=noninteractive
        apt-get update -qq
        apt-get install -y -qq "${packages[@]}"
    elif command -v dnf >/dev/null 2>&1; then
        dnf install -y -q "${packages[@]}"
    elif command -v yum >/dev/null 2>&1; then
        yum install -y -q "${packages[@]}"
    elif command -v apk >/dev/null 2>&1; then
        apk add --no-cache "${packages[@]}"
    else
        die "installe manuellement ces paquets puis relance : ${packages[*]}"
    fi
fi

PYTHON_BIN="$(command -v python3)" || die "python3 introuvable"
command -v curl >/dev/null 2>&1 || die "curl introuvable"

# --- Détection de systemd --------------------------------------------------

USE_SYSTEMD=0
if [ -d /run/systemd/system ] && command -v systemctl >/dev/null 2>&1; then
    USE_SYSTEMD=1
fi

# --- Téléchargement et vérification du serveur -----------------------------

mkdir -p "$ROOT_DIR"
TMP_SERVER="${SERVER_DEST}.tmp.$$"
rm -f "$TMP_SERVER"
case "$SERVER_SOURCE" in
    file://*)
        src_path="${SERVER_SOURCE#file://}"
        [ -f "$src_path" ] || die "fichier serveur introuvable : $src_path"
        cp "$src_path" "$TMP_SERVER"
        ;;
    http://*|https://*)
        curl -fsSL --retry 3 --connect-timeout 15 -o "$TMP_SERVER" "$SERVER_SOURCE" \
            || die "téléchargement du serveur impossible : $SERVER_SOURCE"
        ;;
    *)
        if [ ! -f "$SERVER_SOURCE" ]; then
            rm -f "$TMP_SERVER"
            die "source serveur introuvable : $SERVER_SOURCE"
        fi
        cp "$SERVER_SOURCE" "$TMP_SERVER"
        ;;
esac
if ! head -n 1 "$TMP_SERVER" | grep -q "python3"; then
    rm -f "$TMP_SERVER"
    die "le fichier serveur téléchargé est invalide"
fi
if ! "$PYTHON_BIN" -m py_compile "$TMP_SERVER" 2>/dev/null; then
    rm -f "$TMP_SERVER"
    die "le fichier serveur téléchargé ne compile pas"
fi
rm -rf "${ROOT_DIR}/__pycache__" 2>/dev/null || true

# --- Arrêt de l'installation précédente ------------------------------------

if [ "$USE_SYSTEMD" -eq 1 ]; then
    for svc in notes-sync.service notes-sync-caddy.service; do
        if [ -f "${SYSTEMD_DIR}/${svc}" ]; then
            systemctl stop "$svc" >/dev/null 2>&1 || true
        fi
    done
fi
# Processus lancés sans systemd (installation actuelle ou ancienne).
stop_pid_file "${ROOT_DIR}/notes_sync.pid" server
stop_pid_file "${ROOT_DIR}/caddy.pid" caddy
stop_pid_file "${LEGACY_INSTALL_DIR}/notes_sync.pid" server
stop_pid_file "${LEGACY_INSTALL_DIR}/caddy.pid" caddy

# --- Dossiers et migration des anciennes données ---------------------------

mkdir -p "$ROOT_DIR" "$DATA_DIR"
if [ "$MIGRATE_LEGACY" -eq 1 ]; then
    say "→ Migration des données : ${LEGACY_DATA} → ${DATA_DIR}…"
    migrate_legacy_data "$LEGACY_DATA" "$DATA_DIR"
    if [ -z "$MIGRATION_MODE" ]; then
        warn "aucune donnée à migrer depuis ${LEGACY_DATA}."
    elif [ -n "$MIGRATION_MODE" ]; then
        say "→ Données ${MIGRATION_MODE}."
    fi
fi
mkdir -p "${DATA_DIR}/files"

# --- Utilisateur système dédié et permissions ------------------------------

SERVICE_USER=""
SERVICE_GROUP=""
if command -v useradd >/dev/null 2>&1; then
    if ! id -u notes-sync >/dev/null 2>&1; then
        useradd --system --no-create-home --shell /usr/sbin/nologin notes-sync >/dev/null 2>&1 \
            || useradd -r -M -s /sbin/nologin notes-sync >/dev/null 2>&1 || true
    fi
elif command -v adduser >/dev/null 2>&1; then
    if ! id -u notes-sync >/dev/null 2>&1; then
        adduser --system --no-create-home --shell /dev/null notes-sync >/dev/null 2>&1 \
            || adduser -S -D -H -s /sbin/nologin notes-sync >/dev/null 2>&1 || true
    fi
fi
if id -u notes-sync >/dev/null 2>&1; then
    SERVICE_USER="notes-sync"
    SERVICE_GROUP="$(id -gn "$SERVICE_USER" 2>/dev/null || echo "$SERVICE_USER")"
    chown -R "$SERVICE_USER":"$SERVICE_GROUP" "$DATA_DIR" 2>/dev/null || warn "chown des données impossible"
    chmod 700 "$DATA_DIR"
    chmod -R go-rwx "$DATA_DIR" 2>/dev/null || true
else
    chmod 700 "$DATA_DIR"
    chmod -R go-rwx "$DATA_DIR" 2>/dev/null || true
    warn "utilisateur système notes-sync indisponible : le service tournera en root (configuration protégée en 600)."
fi
chmod 755 "$ROOT_DIR" 2>/dev/null || true

# --- Programme, configuration et mémo du dossier ---------------------------

mv -f "$TMP_SERVER" "$SERVER_DEST"
chmod 755 "$SERVER_DEST"
chown root:root "$SERVER_DEST" 2>/dev/null || true

mkdir -p "$(dirname "$CONFIG_PATH")"
# Configuration JSON écrite avec Python (échappement sûr du code d'accès).
TOKEN="$TOKEN" DATA_DIR="$DATA_DIR" BIND_HOST="$BIND_HOST" PORT="$PORT" \
"$PYTHON_BIN" - "$CONFIG_PATH" <<'PYEOF'
import json, os, sys
config_path = sys.argv[1]
tmp = config_path + ".tmp"
cfg = {
    "token": os.environ["TOKEN"],
    "dataDir": os.environ["DATA_DIR"],
    "host": os.environ["BIND_HOST"],
    "port": int(os.environ["PORT"]),
}
with open(tmp, "w", encoding="utf-8") as f:
    json.dump(cfg, f, indent=2, ensure_ascii=False)
    f.write("\n")
os.chmod(tmp, 0o600)
os.replace(tmp, config_path)
PYEOF
if [ -n "$SERVICE_USER" ]; then
    if ! chown root:"$SERVICE_GROUP" "$CONFIG_PATH" 2>/dev/null; then
        chown root:root "$CONFIG_PATH" 2>/dev/null || true
    fi
    chmod 640 "$CONFIG_PATH" 2>/dev/null || true
else
    chmod 600 "$CONFIG_PATH" 2>/dev/null || true
fi

if mkdir -p "$(dirname "$STATE_POINTER")" 2>/dev/null && printf '%s\n' "$ROOT_DIR" > "$STATE_POINTER" 2>/dev/null; then
    chmod 600 "$STATE_POINTER" 2>/dev/null || true
else
    warn "mémo du dossier impossible à écrire (${STATE_POINTER})."
fi

# --- Caddy (HTTPS) : binaire, configuration, dossier d'état ----------------

CADDY_BIN=""

install_caddy_binary() {
    local arch url tmpdir
    case "$(uname -m)" in
        x86_64|amd64) arch="amd64" ;;
        aarch64|arm64) arch="arm64" ;;
        armv7l|armv7) arch="armv7" ;;
        *) return 1 ;;
    esac
    url="https://github.com/caddyserver/caddy/releases/download/v${CADDY_VERSION}/caddy_${CADDY_VERSION}_linux_${arch}.tar.gz"
    tmpdir="$(mktemp -d)"
    if curl -fsSL --retry 3 --connect-timeout 15 -o "${tmpdir}/caddy.tar.gz" "$url" \
        && tar -xzf "${tmpdir}/caddy.tar.gz" -C "$tmpdir" caddy 2>/dev/null; then
        install -m 0755 "${tmpdir}/caddy" /usr/local/bin/caddy
        rm -rf "$tmpdir"
        CADDY_BIN="/usr/local/bin/caddy"
        return 0
    fi
    rm -rf "$tmpdir"
    return 1
}

install_caddy_apt() {
    command -v apt-get >/dev/null 2>&1 || return 1
    export DEBIAN_FRONTEND=noninteractive
    apt-get install -y -qq debian-keyring debian-archive-keyring apt-transport-https curl gnupg >/dev/null 2>&1 || true
    curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' \
        | gpg --dearmor --yes -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg || return 1
    curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' \
        > /etc/apt/sources.list.d/caddy-stable.list || return 1
    apt-get update -qq || return 1
    apt-get install -y -qq caddy || return 1
    CADDY_BIN="$(command -v caddy || true)"
    [ -n "$CADDY_BIN" ]
}

open_firewall_https() {
    if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "Status: active"; then
        ufw allow 80/tcp >/dev/null 2>&1 || warn "ufw : impossible d'ouvrir le port 80"
        ufw allow 443/tcp >/dev/null 2>&1 || warn "ufw : impossible d'ouvrir le port 443"
    fi
    if command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
        firewall-cmd --permanent --add-service=http >/dev/null 2>&1 || true
        firewall-cmd --permanent --add-service=https >/dev/null 2>&1 || true
        firewall-cmd --reload >/dev/null 2>&1 || true
    fi
}

open_firewall_port() {
    if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "Status: active"; then
        ufw allow "${PORT}/tcp" >/dev/null 2>&1 || warn "ufw : impossible d'ouvrir le port ${PORT}"
    fi
    if command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
        firewall-cmd --permanent --add-port="${PORT}/tcp" >/dev/null 2>&1 || true
        firewall-cmd --reload >/dev/null 2>&1 || true
    fi
}

if [ "$HTTPS" = "1" ]; then
    CADDY_BIN="$(command -v caddy || true)"
    if [ -z "$CADDY_BIN" ]; then
        say "→ Installation de Caddy (HTTPS automatique)…"
        install_caddy_binary || install_caddy_apt || die "installation de Caddy impossible (télécharge https://caddyserver.com/docs/install puis relance avec --no-https ou installe Caddy)."
    fi
    if [ ! -x "$CADDY_BIN" ] && [ -z "$(command -v "$CADDY_BIN" 2>/dev/null || true)" ]; then
        die "Caddy introuvable"
    fi

    {
        if [ -n "$EMAIL" ]; then
            printf '{\n\temail %s\n}\n\n' "$EMAIL"
        fi
        printf '%s {\n\treverse_proxy 127.0.0.1:%s\n}\n' "$DOMAIN" "$PORT"
    } > "$CADDYFILE"
    chmod 644 "$CADDYFILE" 2>/dev/null || true

    mkdir -p "$CADDY_DATA_DIR" "${CADDY_DATA_DIR}/config"
    if [ -n "$SERVICE_USER" ]; then
        chown -R "$SERVICE_USER":"$SERVICE_GROUP" "$CADDY_DATA_DIR" 2>/dev/null || warn "chown de l'état Caddy impossible"
    fi
    chmod 700 "$CADDY_DATA_DIR" 2>/dev/null || true

    if command -v ss >/dev/null 2>&1 && command -v awk >/dev/null 2>&1; then
        if ss -ltn 2>/dev/null | awk '{print $4}' | grep -Eq '(^|:)(80|443)$'; then
            warn "un service écoute déjà sur le port 80 ou 443. Caddy a besoin de ces ports (arrête l'autre serveur web, ou utilise --no-https)."
        fi
    fi
    open_firewall_https
else
    rm -f "$CADDYFILE" 2>/dev/null || true
    if [ "$CLOUDFLARE_TUNNEL" -eq 0 ]; then
        open_firewall_port
    fi
fi

# --- Service notes-sync ----------------------------------------------------

AUTO_START_DESC="non activé"

if [ "$USE_SYSTEMD" -eq 1 ]; then
    mkdir -p "$SYSTEMD_DIR"
    SERVICE_USER_LINES=""
    if [ -n "$SERVICE_USER" ]; then
        SERVICE_USER_LINES="User=${SERVICE_USER}
Group=${SERVICE_GROUP}
"
    fi
    cat > "${SYSTEMD_DIR}/notes-sync.service" <<EOF
[Unit]
Description=Note's sync server
Wants=network-online.target
After=network-online.target
StartLimitIntervalSec=0

[Service]
Type=simple
${SERVICE_USER_LINES}ExecStart="${PYTHON_BIN}" "${SERVER_DEST}" --config "${CONFIG_PATH}"
Environment=PYTHONUNBUFFERED=1
Restart=always
RestartSec=3
TimeoutStopSec=20
UMask=0077
NoNewPrivileges=true
PrivateTmp=true
PrivateDevices=true
ProtectSystem=strict
ProtectHome=true
ProtectKernelTunables=true
ProtectKernelModules=true
ProtectKernelLogs=true
ProtectControlGroups=true
ProtectHostname=true
ProtectClock=true
RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX
RestrictNamespaces=true
RestrictRealtime=true
RestrictSUIDSGID=true
LockPersonality=true
MemoryDenyWriteExecute=true
CapabilityBoundingSet=
AmbientCapabilities=
SystemCallArchitectures=native
SystemCallFilter=@system-service
SystemCallErrorNumber=EPERM
ReadWritePaths="${DATA_DIR}"

[Install]
WantedBy=multi-user.target
EOF
    chmod 644 "${SYSTEMD_DIR}/notes-sync.service" 2>/dev/null || true
    systemctl daemon-reload
    if systemctl enable notes-sync.service >/dev/null 2>&1; then
        AUTO_START_DESC="activé (systemd : notes-sync.service)"
    else
        warn "activation au démarrage de notes-sync.service impossible (systemctl enable)."
    fi
    systemctl restart notes-sync.service || die "démarrage du service notes-sync impossible (systemctl status notes-sync)"
else
    LOG_FILE="${ROOT_DIR}/notes-sync.log"
    nohup "$PYTHON_BIN" "$SERVER_DEST" --config "$CONFIG_PATH" >> "$LOG_FILE" 2>&1 &
    echo $! > "${ROOT_DIR}/notes_sync.pid"
    chmod 600 "${ROOT_DIR}/notes_sync.pid" 2>/dev/null || true
fi

# Attend que le serveur réponde.
healthy=0
i=0
while [ "$i" -lt 40 ]; do
    if curl -fsS -m 2 "http://127.0.0.1:${PORT}/health" >/dev/null 2>&1; then
        healthy=1
        break
    fi
    sleep 0.5
    i=$((i + 1))
done
if [ "$healthy" -ne 1 ]; then
    if [ "$USE_SYSTEMD" -eq 1 ]; then
        systemctl status notes-sync.service --no-pager >&2 || true
    elif [ -f "${ROOT_DIR}/notes-sync.log" ]; then
        tail -n 20 "${ROOT_DIR}/notes-sync.log" >&2 || true
    fi
    die "le serveur ne répond pas sur 127.0.0.1:${PORT} (consulte les journaux ci-dessus)."
fi
if [ "$USE_SYSTEMD" -eq 1 ]; then
    if ! systemctl is-active --quiet notes-sync.service; then
        systemctl status notes-sync.service --no-pager >&2 || true
        die "le service notes-sync n'est pas actif (systemctl status notes-sync)."
    fi
fi
say "→ Serveur de synchronisation démarré sur 127.0.0.1:${PORT}."

# --- Cloudflare Tunnel (option --cloudflare-tunnel) -------------------------

install_cloudflared() {
    local arch url tmp
    case "$(uname -m)" in
        x86_64|amd64) arch="amd64" ;;
        aarch64|arm64) arch="arm64" ;;
        armv7l|armv7) arch="arm" ;;
        i386|i686) arch="386" ;;
        *) return 1 ;;
    esac
    url="https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-${arch}"
    tmp="$(mktemp)"
    if curl -fsSL --retry 3 --connect-timeout 15 -o "$tmp" "$url" && [ -s "$tmp" ]; then
        if install -m 0755 "$tmp" /usr/local/bin/cloudflared; then
            rm -f "$tmp"
            return 0
        fi
    fi
    rm -f "$tmp"
    return 1
}

setup_cloudflare_tunnel() {
    local cf_etc_dir="/etc/cloudflared"
    local cf_config="${cf_etc_dir}/notes-sync.yml"
    local tunnel_service="notes-sync-tunnel.service"
    local tunnel_cron="/etc/cron.d/notes-sync-tunnel"
    local tunnel_pid="/var/run/notes-sync-tunnel.pid"
    local tunnel_log="/var/log/notes-sync-tunnel.log"
    local cf_bin="" cf_home="" tunnel_id="" cred_src="" cred_dest="" create_out="" route_out=""
    local root_home=""
    root_home="$(getent passwd 0 2>/dev/null | cut -d: -f6 || true)"
    [ -n "$root_home" ] || root_home="/root"
    cf_home="${root_home}/.cloudflared"
    if ! command -v cloudflared >/dev/null 2>&1; then
        say "→ Installation de cloudflared (outil officiel Cloudflare)…"
        install_cloudflared || die "installation de cloudflared impossible. Installe-le manuellement (https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/downloads/) puis relance ce script."
    fi
    cf_bin="$(command -v cloudflared)"
    say "→ cloudflared : $("$cf_bin" --version 2>/dev/null || echo "$cf_bin")"
    mkdir -p "$cf_home"
    chmod 700 "$cf_home" 2>/dev/null || true
    if [ ! -s "${cf_home}/cert.pem" ]; then
        say ""
        say "→ Connexion à Cloudflare (une seule fois)"
        say "  Ouvre le lien affiché ci-dessous dans ton navigateur, connecte-toi à Cloudflare,"
        say "  choisis le domaine de ${DOMAIN}, puis clique sur « Autoriser »."
        say ""
        if ! HOME="$root_home" "$cf_bin" tunnel login; then
            die "connexion à Cloudflare impossible. Relance ce script pour réessayer."
        fi
    fi
    [ -s "${cf_home}/cert.pem" ] || die "connexion Cloudflare incomplète (cert.pem absent). Relance ce script."
    say "→ Tunnel Cloudflare « ${TUNNEL_NAME} »…"
    tunnel_id="$(HOME="$root_home" "$cf_bin" tunnel list --output json 2>/dev/null | "$PYTHON_BIN" -c '
import json, sys
name = sys.argv[1]
try:
    data = json.load(sys.stdin)
except Exception:
    data = []
if isinstance(data, dict):
    data = data.get("tunnels") or data.get("result") or []
for item in data if isinstance(data, list) else []:
    if isinstance(item, dict) and item.get("name") == name:
        print(item.get("id") or item.get("uuid") or "")
        break
' "$TUNNEL_NAME" 2>/dev/null || true)"
    if [ -z "$tunnel_id" ]; then
        create_out="$(HOME="$root_home" "$cf_bin" tunnel create "$TUNNEL_NAME" 2>&1)" || {
            printf '%s\n' "$create_out" >&2
            die "création du tunnel impossible (voir le message Cloudflare ci-dessus)."
        }
        printf '%s\n' "$create_out" | sed 's/^/  /'
        tunnel_id="$(printf '%s' "$create_out" | grep -Eo '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}' | head -n 1 || true)"
    fi
    [ -n "$tunnel_id" ] || die "identifiant du tunnel introuvable."
    cred_src="${cf_home}/${tunnel_id}.json"
    [ -s "$cred_src" ] || die "le tunnel ${TUNNEL_NAME} existe déjà mais son fichier de connexion ${cred_src} est introuvable. Relance avec --tunnel-name notes-sync-2 pour créer un autre tunnel."
    say "  Tunnel : ${TUNNEL_NAME} (${tunnel_id})"
    say "→ Pointage DNS de ${DOMAIN} vers le tunnel…"
    if ! route_out="$(HOME="$root_home" "$cf_bin" tunnel route dns --overwrite-dns "$tunnel_id" "$DOMAIN" 2>&1)"; then
        printf '%s\n' "$route_out" >&2
        die "impossible de pointer ${DOMAIN} vers le tunnel. Vérifie que ${DOMAIN} fait partie du domaine choisi lors de la connexion Cloudflare, supprime l'ancien enregistrement DNS de ${DOMAIN} dans Cloudflare si besoin, puis relance ce script."
    fi
    printf '%s\n' "$route_out" | tail -n 3 | sed 's/^/  /'
    mkdir -p "$cf_etc_dir"
    cred_dest="${cf_etc_dir}/${tunnel_id}.json"
    install -m 600 "$cred_src" "$cred_dest"
    if [ -f "$cf_config" ]; then
        cp -a "$cf_config" "${cf_config}.bak-$(date +%Y%m%d-%H%M%S)" 2>/dev/null || true
    fi
    cat > "$cf_config" <<EOF
tunnel: ${tunnel_id}
credentials-file: ${cred_dest}

ingress:
  - hostname: ${DOMAIN}
    service: http://127.0.0.1:${PORT}
  - service: http_status:404
EOF
    chmod 644 "$cf_config"
    if ! "$cf_bin" --config "$cf_config" tunnel ingress validate >/dev/null; then
        die "configuration du tunnel invalide (${cf_config})."
    fi
    say "→ Configuration écrite : ${cf_config}"
    if [ "$USE_SYSTEMD" -eq 1 ]; then
        cat > "${SYSTEMD_DIR}/${tunnel_service}" <<EOF
[Unit]
Description=Note's sync tunnel (Cloudflare)
Wants=network-online.target
After=network-online.target notes-sync.service
StartLimitIntervalSec=0

[Service]
Type=simple
ExecStart="${cf_bin}" --no-autoupdate --config "${cf_config}" tunnel run
Restart=always
RestartSec=5
TimeoutStopSec=15
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=full
ProtectHome=true

[Install]
WantedBy=multi-user.target
EOF
        chmod 644 "${SYSTEMD_DIR}/${tunnel_service}" 2>/dev/null || true
        rm -f "$tunnel_cron" "$tunnel_pid" 2>/dev/null || true
        systemctl daemon-reload || true
        systemctl enable "$tunnel_service" >/dev/null 2>&1 || warn "activation au démarrage de ${tunnel_service} impossible."
        if ! systemctl restart "$tunnel_service"; then
            systemctl status "$tunnel_service" --no-pager >&2 || true
            die "démarrage du tunnel impossible (systemctl status notes-sync-tunnel)."
        fi
        TUNNEL_DESC="systemd (${tunnel_service})"
        sleep 3
        if ! systemctl is-active --quiet "$tunnel_service"; then
            systemctl status "$tunnel_service" --no-pager >&2 || true
            die "le service du tunnel n'est pas actif (systemctl status notes-sync-tunnel)."
        fi
    else
        if [ -f "$tunnel_pid" ]; then
            local old_pid=""
            old_pid="$(cat "$tunnel_pid" 2>/dev/null || true)"
            if [[ "$old_pid" =~ ^[0-9]+$ ]] && kill -0 "$old_pid" 2>/dev/null; then
                local old_cmd=""
                old_cmd="$(tr '\0' ' ' < "/proc/${old_pid}/cmdline" 2>/dev/null || true)"
                case "$old_cmd" in
                    *cloudflared*"$cf_config"*) kill "$old_pid" 2>/dev/null || true; sleep 0.5 ;;
                esac
            fi
            rm -f "$tunnel_pid"
        fi
        nohup "$cf_bin" --no-autoupdate --config "$cf_config" tunnel run >> "$tunnel_log" 2>&1 &
        echo $! > "$tunnel_pid"
        chmod 600 "$tunnel_pid" 2>/dev/null || true
        if mkdir -p "$(dirname "$tunnel_cron")" 2>/dev/null && \
            printf '@reboot root nohup "%s" --no-autoupdate --config "%s" tunnel run >> "%s" 2>&1 &\n' \
                "$cf_bin" "$cf_config" "$tunnel_log" > "$tunnel_cron" 2>/dev/null; then
            chmod 644 "$tunnel_cron" 2>/dev/null || true
        else
            warn "redémarrage automatique du tunnel non configuré (${tunnel_cron})."
        fi
        TUNNEL_DESC="arrière-plan (sans systemd, journal : ${tunnel_log})"
    fi
    say "→ Vérification de https://${DOMAIN}/health…"
    local public_ok=0 i=0
    while [ "$i" -lt 30 ]; do
        if curl -fsS -m 8 "https://${DOMAIN}/health" 2>/dev/null | grep -Eq '"ok"[[:space:]]*:[[:space:]]*true'; then
            public_ok=1
            break
        fi
        sleep 2
        i=$((i + 1))
    done
    if [ "$public_ok" -ne 1 ]; then
        warn "le tunnel est lancé, mais https://${DOMAIN}/health ne répond pas encore."
        say "Attends quelques secondes puis vérifie : curl -fsS https://${DOMAIN}/health"
        if [ "$USE_SYSTEMD" -eq 1 ]; then
            say "Journaux : journalctl -u ${tunnel_service} -n 50 --no-pager"
        else
            say "Journaux : tail -n 50 ${tunnel_log}"
        fi
        exit 1
    fi
    TUNNEL_PUBLIC_URL="https://${DOMAIN}"
    say "→ Tunnel Cloudflare actif : https://${DOMAIN}/health répond."
}

TUNNEL_DESC=""
TUNNEL_PUBLIC_URL=""
if [ "$CLOUDFLARE_TUNNEL" -eq 1 ]; then
    setup_cloudflare_tunnel
fi

# --- Service Caddy (si HTTPS) ---------------------------------------------

if [ "$HTTPS" = "1" ]; then
    if [ "$USE_SYSTEMD" -eq 1 ]; then
        CADDY_USER_LINES=""
        CADDY_CAP_LINES=""
        if [ -n "$SERVICE_USER" ]; then
            CADDY_USER_LINES="User=${SERVICE_USER}
Group=${SERVICE_GROUP}
"
            CADDY_CAP_LINES="AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
"
        fi
        cat > "${SYSTEMD_DIR}/notes-sync-caddy.service" <<EOF
[Unit]
Description=Note's sync HTTPS (Caddy)
Wants=network-online.target
After=network-online.target notes-sync.service
StartLimitIntervalSec=0

[Service]
Type=simple
${CADDY_USER_LINES}Environment="HOME=${CADDY_DATA_DIR}"
Environment="XDG_DATA_HOME=${CADDY_DATA_DIR}"
Environment="XDG_CONFIG_HOME=${CADDY_DATA_DIR}/config"
ExecStart="${CADDY_BIN}" run --config "${CADDYFILE}" --adapter caddyfile
Restart=always
RestartSec=3
TimeoutStopSec=10
UMask=0077
${CADDY_CAP_LINES}NoNewPrivileges=true
PrivateTmp=true
PrivateDevices=true
ProtectSystem=strict
ProtectHome=true
ProtectKernelTunables=true
ProtectKernelModules=true
ProtectControlGroups=true
ProtectHostname=true
RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX
RestrictRealtime=true
RestrictSUIDSGID=true
LockPersonality=true
SystemCallArchitectures=native
ReadWritePaths="${CADDY_DATA_DIR}"

[Install]
WantedBy=multi-user.target
EOF
        chmod 644 "${SYSTEMD_DIR}/notes-sync-caddy.service" 2>/dev/null || true
        systemctl daemon-reload
        systemctl enable notes-sync-caddy.service >/dev/null 2>&1 || warn "activation au démarrage de notes-sync-caddy.service impossible."
        systemctl restart notes-sync-caddy.service || die "démarrage de Caddy impossible (systemctl status notes-sync-caddy)"
    else
        CADDY_LOG="${ROOT_DIR}/caddy.log"
        nohup "$CADDY_BIN" run --config "$CADDYFILE" --adapter caddyfile >> "$CADDY_LOG" 2>&1 &
        echo $! > "${ROOT_DIR}/caddy.pid"
        chmod 600 "${ROOT_DIR}/caddy.pid" 2>/dev/null || true
    fi
    say "→ Caddy lancé : certificat HTTPS automatique pour ${DOMAIN} (premier démarrage : quelques secondes)."
else
    # Si une ancienne installation HTTPS existait, on arrête son service Caddy.
    if [ "$USE_SYSTEMD" -eq 1 ] && [ -f "${SYSTEMD_DIR}/notes-sync-caddy.service" ]; then
        systemctl disable --now notes-sync-caddy.service >/dev/null 2>&1 || true
        rm -f "${SYSTEMD_DIR}/notes-sync-caddy.service"
        systemctl daemon-reload
    fi
    rm -f "${ROOT_DIR}/caddy.pid" 2>/dev/null || true
    if [ -z "$PUBLIC_URL" ]; then
        pub_ip="$(curl -fsS -m 5 https://api.ipify.org 2>/dev/null || true)"
        if [ -n "$pub_ip" ]; then
            PUBLIC_URL="http://${pub_ip}:${PORT}"
        else
            PUBLIC_URL="http://<IP-du-serveur>:${PORT}"
        fi
    fi
fi

# --- Démarrage automatique sans systemd (cron @reboot) ---------------------

if [ "$USE_SYSTEMD" -eq 1 ]; then
    rm -f /etc/cron.d/notes-sync 2>/dev/null || true
else
    CRON_FILE="/etc/cron.d/notes-sync"
    if [ -d /etc/cron.d ]; then
        {
            printf '@reboot root "%s" "%s" --config "%s" >> "%s/notes-sync.log" 2>&1 &\n' \
                "$PYTHON_BIN" "$SERVER_DEST" "$CONFIG_PATH" "$ROOT_DIR"
            if [ "$HTTPS" = "1" ]; then
                printf '@reboot root "%s" run --config "%s" --adapter caddyfile >> "%s/caddy.log" 2>&1 &\n' \
                    "$CADDY_BIN" "$CADDYFILE" "$ROOT_DIR"
            fi
        } > "$CRON_FILE" 2>/dev/null || warn "écriture de ${CRON_FILE} impossible."
        chmod 644 "$CRON_FILE" 2>/dev/null || true
        if [ -s "$CRON_FILE" ]; then
            AUTO_START_DESC="activé (cron @reboot, systemd absent)"
        fi
    else
        warn "systemd et /etc/cron.d absents : le serveur ne redémarrera pas tout seul après un redémarrage."
    fi
fi

# --- Résumé ---------------------------------------------------------------

say ""
say "=============================================================="
say " Note's — serveur de synchronisation installé"
say "=============================================================="
say " Adresse du serveur : ${PUBLIC_URL}"
say " Code d'accès       : ${TOKEN}"
if [ "$CLOUDFLARE_TUNNEL" -eq 1 ]; then
    say " Sécurité           : HTTPS via Cloudflare Tunnel (${TUNNEL_NAME})"
    say " Tunnel Cloudflare  : ${TUNNEL_DESC}"
    say " Vérification       : curl -fsS ${PUBLIC_URL}/health"
    say " Page web           : ${PUBLIC_URL}/  (« Le serveur est actif »)"
elif [ "$HTTPS" = "1" ]; then
    say " Sécurité           : HTTPS automatique (Let's Encrypt via Caddy)"
    say " Vérification       : curl -fsS ${PUBLIC_URL}/health"
else
    say " Sécurité           : HTTP (aucun chiffrement). Pour HTTPS : relance avec --domain <domaine> --https."
    say " Vérification       : curl -fsS http://127.0.0.1:${PORT}/health"
fi
if [ -n "$SERVICE_USER" ]; then
    say " Service isolé      : utilisateur système ${SERVICE_USER}, données privées (700)"
else
    say " Service isolé      : utilisateur dédié indisponible (service en root)"
fi
say " Durcissement       : en-têtes de sécurité, essais de code limités (10/min puis blocage 5 min), envoi max 8 Gio, réserve disque 256 Mio"
say " Démarrage auto     : ${AUTO_START_DESC}"
if [ "$USE_SYSTEMD" -eq 1 ]; then
    say " Service            : systemctl status notes-sync"
    if [ "$CLOUDFLARE_TUNNEL" -eq 1 ]; then
        say " Service tunnel     : systemctl status notes-sync-tunnel"
    elif [ "$HTTPS" = "1" ]; then
        say " Service HTTPS      : systemctl status notes-sync-caddy"
    fi
else
    say " Mode               : sans systemd (processus en arrière-plan, PID dans ${ROOT_DIR}/notes_sync.pid)"
    say " Journaux           : ${ROOT_DIR}/notes-sync.log"
fi
say " Dossier            : ${ROOT_DIR}"
say " Fichiers           : ${DATA_DIR}"
say " Configuration      : ${CONFIG_PATH}"
if [ -n "$MIGRATION_MODE" ]; then
    say " Anciennes données  : ${MIGRATION_MODE} depuis ${MIGRATED_FROM}"
fi
say "--------------------------------------------------------------"
say " Dans Note's : Réglages › Sauvegarde, serveur & stockage › Connexion & synchronisation"
say " Entre l'adresse du serveur et le code d'accès ci-dessus, puis appuie sur « Tester la connexion »."
say " La sauvegarde reste grisée tant que le serveur n'est pas connecté."
if [ "$HTTPS" = "1" ] && [ "$CLOUDFLARE_TUNNEL" -eq 0 ]; then
    say " Si le certificat n'est pas encore prêt, attends quelques secondes puis relance le test."
fi
say " Pour changer de dossier plus tard : relance l'installation avec --dir <dossier>"
say " (les données existantes sont déplacées automatiquement vers le nouveau dossier)."
say "=============================================================="
