#!/usr/bin/env bash
#
# Note's — accès HTTPS simple par Cloudflare Tunnel (installation guidée).
#
#   curl -fsSL https://raw.githubusercontent.com/lozegerard28-droid/best-ipa/main/server/setup-cloudflare-tunnel.sh \
#     | sudo bash -s -- --domain note-s.martincloud.fr
#
# Ce script publie le serveur de synchronisation Note's (déjà installé sur
# cette machine) sur un nom de domaine géré par Cloudflare, sans certificat à
# copier et sans modifier nginx :
#   1. vérifie que le serveur Note's répond localement ;
#   2. installe cloudflared (outil officiel Cloudflare) s'il manque ;
#   3. demande une autorisation Cloudflare dans le navigateur (une seule fois) ;
#   4. crée un tunnel « notes-sync » et un service dédié qui redémarre tout seul ;
#   5. pointe le domaine vers ce tunnel (enregistrement DNS Cloudflare) ;
#   6. vérifie que https://<domaine>/health répond.
#
# Options :
#   --domain <domaine>   Nom de domaine public (ex. note-s.martincloud.fr).
#                        Demandé à la question si absent (terminal interactif).
#   --port <port>        Port local du serveur Note's (sinon lu dans config.json).
#   --name <nom>         Nom du tunnel Cloudflare (défaut : notes-sync).
#   -h, --help           Affiche cette aide.
#
set -euo pipefail

DEFAULT_PORT="8787"
TUNNEL_NAME="notes-sync"
DOMAIN=""
PORT=""
PORT_GIVEN=0
SYSTEMD_DIR="/etc/systemd/system"
CF_ETC_DIR="/etc/cloudflared"
CF_CONFIG="${CF_ETC_DIR}/notes-sync.yml"
SERVICE_NAME="notes-sync-tunnel.service"
CRON_FILE="/etc/cron.d/notes-sync-tunnel"
PID_FILE="/var/run/notes-sync-tunnel.pid"
LOG_FILE="/var/log/notes-sync-tunnel.log"

say() { printf '%s\n' "$*"; }
warn() { printf 'Attention : %s\n' "$*" >&2; }
die() { printf 'Erreur : %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<'EOF'
Note's — accès HTTPS simple par Cloudflare Tunnel.

Usage :
  sudo bash setup-cloudflare-tunnel.sh --domain <domaine> [options]

Options :
  --domain <domaine>   Nom de domaine public (ex. note-s.martincloud.fr).
                       Demandé à la question si absent.
  --port <port>        Port local du serveur Note's.
                       Par défaut : le port de config.json, sinon 8787.
  --name <nom>         Nom du tunnel Cloudflare (défaut : notes-sync).
  -h, --help           Affiche cette aide.

Exemple :
  curl -fsSL https://raw.githubusercontent.com/lozegerard28-droid/best-ipa/main/server/setup-cloudflare-tunnel.sh \
    | sudo bash -s -- --domain note-s.martincloud.fr

Le script ouvre une page Cloudflare dans ton navigateur (lien affiché à
l'écran) pour autoriser ton domaine. Ensuite, tout est automatique : tunnel,
service au démarrage, DNS et vérification de https://<domaine>/.
EOF
}

ask() {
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

valid_domain() {
    local d="$1"
    [ -n "$d" ] || return 1
    [ "${#d}" -le 253 ] || return 1
    [[ "$d" =~ ^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$ ]] || return 1
    case "$d" in
        *..*|*.-*|*-.*) return 1 ;;
    esac
    return 0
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

# --- Lecture des arguments -------------------------------------------------

while [ $# -gt 0 ]; do
    case "$1" in
        --domain)
            [ $# -ge 2 ] || die "--domain attend une valeur"
            DOMAIN="$2"; shift ;;
        --domain=*) DOMAIN="${1#*=}" ;;
        --port)
            [ $# -ge 2 ] || die "--port attend une valeur"
            PORT="$2"; PORT_GIVEN=1; shift ;;
        --port=*) PORT="${1#*=}"; PORT_GIVEN=1 ;;
        --name)
            [ $# -ge 2 ] || die "--name attend une valeur"
            TUNNEL_NAME="$2"; shift ;;
        --name=*) TUNNEL_NAME="${1#*=}" ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; die "option inconnue : $1" ;;
    esac
    shift
done

[ "$(id -u)" -eq 0 ] || die "ce script doit être lancé en root (sudo)."

# cloudflared utilise $HOME/.cloudflared : force le dossier de root.
ROOT_HOME="$(getent passwd 0 2>/dev/null | cut -d: -f6 || true)"
[ -n "$ROOT_HOME" ] || ROOT_HOME="/root"
export HOME="$ROOT_HOME"
CF_HOME="${HOME}/.cloudflared"

if [ -z "$DOMAIN" ]; then
    if exec 3<>/dev/tty 2>/dev/null; then
        say "Note's — accès HTTPS par Cloudflare Tunnel"
        say ""
        DOMAIN="$(ask "Nom de domaine public (ex. note-s.martincloud.fr)" "")"
        exec 3<&- 3>&-
    fi
fi
[ -n "$DOMAIN" ] || die "indique le nom de domaine avec --domain (ex. --domain note-s.martincloud.fr)."
DOMAIN="$(printf '%s' "$DOMAIN" | tr '[:upper:]' '[:lower:]' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
DOMAIN="${DOMAIN%.}"
valid_domain "$DOMAIN" || die "nom de domaine invalide : $DOMAIN"
case "$DOMAIN" in
    *.*) ;;
    *) die "nom de domaine incomplet : $DOMAIN (ex. note-s.martincloud.fr)" ;;
esac
valid_tunnel_name "$TUNNEL_NAME" || die "nom de tunnel invalide : $TUNNEL_NAME"
if [ "$PORT_GIVEN" -eq 1 ]; then
    valid_port "$PORT" || die "port invalide : $PORT (attendu 1-65535)"
fi

# --- Serveur Note's local --------------------------------------------------

find_notes_config() {
    local root="" cfg=""
    if [ -r /etc/notes-sync/root ]; then
        IFS= read -r root < /etc/notes-sync/root || root=""
        if [ -n "$root" ] && [ -f "${root}/config.json" ]; then
            printf '%s' "${root}/config.json"
            return 0
        fi
    fi
    for cfg in "/var/www/Note's/config.json" "/opt/notes-sync/config.json" "/etc/notes-sync/config.json"; do
        if [ -f "$cfg" ]; then
            printf '%s' "$cfg"
            return 0
        fi
    done
    return 1
}

config_get() {
    # config_get <fichier> <clé> — affiche la valeur ou rien.
    command -v python3 >/dev/null 2>&1 || return 0
    [ -r "$1" ] || return 0
    python3 - "$1" "$2" <<'PYEOF' 2>/dev/null || true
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

CONFIG_PATH="$(find_notes_config || true)"
TARGET_HOST="127.0.0.1"
if [ "$PORT_GIVEN" -eq 0 ]; then
    if [ -n "$CONFIG_PATH" ]; then
        cfg_port="$(config_get "$CONFIG_PATH" port || true)"
        if valid_port "$cfg_port"; then
            PORT="$cfg_port"
        fi
        cfg_host="$(config_get "$CONFIG_PATH" host || true)"
        case "$cfg_host" in
            ""|"0.0.0.0"|"::"|"*"|"localhost"|"127.0.0.1") TARGET_HOST="127.0.0.1" ;;
            *) TARGET_HOST="$cfg_host" ;;
        esac
    fi
    [ -n "$PORT" ] || PORT="$DEFAULT_PORT"
fi
valid_port "$PORT" || die "port invalide : $PORT (attendu 1-65535)"

if ! command -v curl >/dev/null 2>&1; then
    say "→ Installation de curl…"
    if command -v apt-get >/dev/null 2>&1; then
        export DEBIAN_FRONTEND=noninteractive
        apt-get update -qq && apt-get install -y -qq curl ca-certificates || die "installation de curl impossible."
    elif command -v dnf >/dev/null 2>&1; then
        dnf install -y -q curl ca-certificates || die "installation de curl impossible."
    elif command -v yum >/dev/null 2>&1; then
        yum install -y -q curl ca-certificates || die "installation de curl impossible."
    elif command -v apk >/dev/null 2>&1; then
        apk add --no-cache curl ca-certificates || die "installation de curl impossible."
    else
        die "curl est introuvable."
    fi
fi

say "→ Vérification du serveur Note's (http://${TARGET_HOST}:${PORT}/health)…"
if ! curl -fsS -m 5 "http://${TARGET_HOST}:${PORT}/health" 2>/dev/null | grep -q '"ok"'; then
    die "le serveur Note's ne répond pas sur http://${TARGET_HOST}:${PORT}. Vérifie qu'il est démarré (sudo systemctl status notes-sync), puis relance ce script."
fi

# --- cloudflared -----------------------------------------------------------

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

if ! command -v cloudflared >/dev/null 2>&1; then
    say "→ Installation de cloudflared (outil officiel Cloudflare)…"
    install_cloudflared || die "installation de cloudflared impossible. Installe-le manuellement (https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/downloads/) puis relance ce script."
fi
CF_BIN="$(command -v cloudflared)"
say "→ cloudflared : $("$CF_BIN" --version 2>/dev/null || echo "$CF_BIN")"

# --- Connexion Cloudflare (une seule fois) ---------------------------------

mkdir -p "$CF_HOME"
chmod 700 "$CF_HOME" 2>/dev/null || true
if [ ! -s "${CF_HOME}/cert.pem" ]; then
    say ""
    say "→ Connexion à Cloudflare (une seule fois)"
    say "  Un lien va s'afficher ci-dessous. Ouvre-le dans ton navigateur, connecte-toi à"
    say "  Cloudflare, choisis le domaine de ${DOMAIN}, puis clique sur « Autoriser »."
    say ""
    if ! "$CF_BIN" tunnel login; then
        die "connexion à Cloudflare impossible. Relance ce script pour réessayer."
    fi
fi
[ -s "${CF_HOME}/cert.pem" ] || die "connexion Cloudflare incomplète (cert.pem absent). Relance ce script."

# --- Tunnel et DNS ---------------------------------------------------------

say "→ Tunnel Cloudflare « ${TUNNEL_NAME} »…"
TUNNEL_ID=""
if command -v python3 >/dev/null 2>&1; then
    TUNNEL_ID="$("$CF_BIN" tunnel list --output json 2>/dev/null | python3 -c '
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
fi
if [ -z "$TUNNEL_ID" ]; then
    create_out="$("$CF_BIN" tunnel create "$TUNNEL_NAME" 2>&1)" || {
        printf '%s\n' "$create_out" >&2
        die "création du tunnel impossible (voir le message Cloudflare ci-dessus)."
    }
    printf '%s\n' "$create_out" | sed 's/^/  /'
    TUNNEL_ID="$(printf '%s' "$create_out" | grep -Eo '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}' | head -n 1 || true)"
fi
[ -n "$TUNNEL_ID" ] || die "identifiant du tunnel introuvable."
CRED_SRC="${CF_HOME}/${TUNNEL_ID}.json"
[ -s "$CRED_SRC" ] || die "le tunnel ${TUNNEL_NAME} existe déjà mais son fichier de connexion ${CRED_SRC} est introuvable. Relance avec --name notes-sync-2 pour créer un autre tunnel."
say "  Tunnel : ${TUNNEL_NAME} (${TUNNEL_ID})"

say "→ Pointage DNS de ${DOMAIN} vers le tunnel…"
if ! route_out="$("$CF_BIN" tunnel route dns --overwrite-dns "$TUNNEL_ID" "$DOMAIN" 2>&1)"; then
    printf '%s\n' "$route_out" >&2
    die "impossible de pointer ${DOMAIN} vers le tunnel. Vérifie que ${DOMAIN} fait partie du domaine choisi lors de la connexion Cloudflare, supprime l'ancien enregistrement DNS de ${DOMAIN} dans Cloudflare si besoin, puis relance ce script."
fi
printf '%s\n' "$route_out" | tail -n 3 | sed 's/^/  /'

# --- Configuration du tunnel et service -----------------------------------

mkdir -p "$CF_ETC_DIR"
CRED_DEST="${CF_ETC_DIR}/${TUNNEL_ID}.json"
install -m 600 "$CRED_SRC" "$CRED_DEST"
if [ -f "$CF_CONFIG" ]; then
    cp -a "$CF_CONFIG" "${CF_CONFIG}.bak-$(date +%Y%m%d-%H%M%S)" 2>/dev/null || true
fi
cat > "$CF_CONFIG" <<EOF
tunnel: ${TUNNEL_ID}
credentials-file: ${CRED_DEST}

ingress:
  - hostname: ${DOMAIN}
    service: http://${TARGET_HOST}:${PORT}
  - service: http_status:404
EOF
chmod 644 "$CF_CONFIG"
if ! "$CF_BIN" --config "$CF_CONFIG" tunnel ingress validate >/dev/null; then
    die "configuration du tunnel invalide (${CF_CONFIG})."
fi
say "→ Configuration écrite : ${CF_CONFIG}"

USE_SYSTEMD=0
if [ -d /run/systemd/system ] && command -v systemctl >/dev/null 2>&1; then
    USE_SYSTEMD=1
fi

if [ "$USE_SYSTEMD" -eq 1 ]; then
    mkdir -p "$SYSTEMD_DIR"
    cat > "${SYSTEMD_DIR}/${SERVICE_NAME}" <<EOF
[Unit]
Description=Note's sync tunnel (Cloudflare)
Wants=network-online.target
After=network-online.target notes-sync.service
StartLimitIntervalSec=0

[Service]
Type=simple
ExecStart="${CF_BIN}" --no-autoupdate --config "${CF_CONFIG}" tunnel run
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
    chmod 644 "${SYSTEMD_DIR}/${SERVICE_NAME}" 2>/dev/null || true
    rm -f "$CRON_FILE" "$PID_FILE" 2>/dev/null || true
    systemctl daemon-reload || true
    systemctl enable "$SERVICE_NAME" >/dev/null 2>&1 || warn "activation au démarrage de ${SERVICE_NAME} impossible."
    if ! systemctl restart "$SERVICE_NAME"; then
        systemctl status "$SERVICE_NAME" --no-pager >&2 || true
        die "démarrage du tunnel impossible (systemctl status notes-sync-tunnel)."
    fi
    AUTO_DESC="systemd (${SERVICE_NAME})"
else
    if [ -f "$PID_FILE" ]; then
        old_pid="$(cat "$PID_FILE" 2>/dev/null || true)"
        if [[ "$old_pid" =~ ^[0-9]+$ ]] && kill -0 "$old_pid" 2>/dev/null; then
            old_cmd="$(tr '\0' ' ' < "/proc/${old_pid}/cmdline" 2>/dev/null || true)"
            case "$old_cmd" in
                *cloudflared*"$CF_CONFIG"*)
                    kill "$old_pid" 2>/dev/null || true
                    sleep 0.5 ;;
            esac
        fi
        rm -f "$PID_FILE"
    fi
    nohup "$CF_BIN" --no-autoupdate --config "$CF_CONFIG" tunnel run >> "$LOG_FILE" 2>&1 &
    echo $! > "$PID_FILE"
    chmod 600 "$PID_FILE" 2>/dev/null || true
    if mkdir -p "$(dirname "$CRON_FILE")" 2>/dev/null && \
        printf '@reboot root nohup "%s" --no-autoupdate --config "%s" tunnel run >> "%s" 2>&1 &\n' \
            "$CF_BIN" "$CF_CONFIG" "$LOG_FILE" > "$CRON_FILE" 2>/dev/null; then
        chmod 644 "$CRON_FILE" 2>/dev/null || true
    else
        warn "redémarrage automatique non configuré (${CRON_FILE})."
    fi
    AUTO_DESC="arrière-plan (sans systemd, journal : ${LOG_FILE})"
fi

say "→ Démarrage du tunnel (${AUTO_DESC})…"
if [ "$USE_SYSTEMD" -eq 1 ]; then
    sleep 3
    if ! systemctl is-active --quiet "$SERVICE_NAME"; then
        systemctl status "$SERVICE_NAME" --no-pager >&2 || true
        die "le service du tunnel n'est pas actif (systemctl status notes-sync-tunnel)."
    fi
fi

say "→ Vérification de https://${DOMAIN}/health…"
PUBLIC_OK=0
i=0
while [ "$i" -lt 30 ]; do
    if curl -fsS -m 8 "https://${DOMAIN}/health" 2>/dev/null | grep -Eq '"ok"[[:space:]]*:[[:space:]]*true'; then
        PUBLIC_OK=1
        break
    fi
    sleep 2
    i=$((i + 1))
done
if [ "$PUBLIC_OK" -ne 1 ]; then
    warn "le tunnel est lancé, mais https://${DOMAIN}/health ne répond pas encore."
    say "Attends quelques secondes puis vérifie : curl -fsS https://${DOMAIN}/health"
    if [ "$USE_SYSTEMD" -eq 1 ]; then
        say "Journaux : journalctl -u ${SERVICE_NAME} -n 50 --no-pager"
    else
        say "Journaux : tail -n 50 ${LOG_FILE}"
    fi
    exit 1
fi

say ""
say "=============================================================="
say " Note's — serveur accessible en HTTPS avec Cloudflare Tunnel"
say "=============================================================="
say " Adresse publique   : https://${DOMAIN}"
say " Page web           : https://${DOMAIN}/  (« Le serveur est actif »)"
say " Vérification       : https://${DOMAIN}/health"
say " Serveur local      : http://${TARGET_HOST}:${PORT}"
say " Tunnel             : ${TUNNEL_NAME} (${TUNNEL_ID})"
say " Configuration      : ${CF_CONFIG}"
if [ "$USE_SYSTEMD" -eq 1 ]; then
    say " Service            : systemctl status notes-sync-tunnel"
else
    say " Mode               : ${AUTO_DESC}"
fi
say "--------------------------------------------------------------"
say " Dans Note's : Réglages › Sauvegarde, serveur & stockage › Connexion & synchronisation"
say " Adresse du serveur : https://${DOMAIN}"
say " Code d'accès       : celui déjà configuré sur le serveur"
say "=============================================================="
