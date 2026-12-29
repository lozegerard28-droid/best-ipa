#!/usr/bin/env bash
#
# Note's — installation du serveur de synchronisation en UNE COMMANDE.
#
#   Interactive :
#     curl -fsSL https://raw.githubusercontent.com/lozegerard28-droid/best-ipa/main/server/install-notes-sync.sh | sudo bash
#
#   100 % automatique :
#     curl -fsSL https://raw.githubusercontent.com/lozegerard28-droid/best-ipa/main/server/install-notes-sync.sh \
#       | sudo bash -s -- --auto --domain sync.example.com --https --email moi@example.com --token 0123456789abcdef0123456789abcdef
#
# Le script installe le serveur (Python 3, sans dépendance externe), un
# utilisateur système dédié, le service systemd isolé « notes-sync » (activé
# au démarrage, redémarrage automatique) et — si un nom de domaine est fourni
# avec HTTPS — Caddy pour le certificat Let's Encrypt automatique. Il est
# idempotent.
#
set -euo pipefail

RAW_BASE="https://raw.githubusercontent.com/lozegerard28-droid/best-ipa/main/server"
DEFAULT_SERVER_SOURCE="${RAW_BASE}/notes_sync_server.py"

AUTO=0
DOMAIN=""
EMAIL=""
HTTPS=""            # "" = automatique, "1" = oui, "0" = non
PORT="8787"
TOKEN=""
DATA_DIR="/var/lib/notes-sync"
INSTALL_DIR="/opt/notes-sync"
CONFIG_PATH="/etc/notes-sync/config.json"
SERVER_SOURCE="${NOTES_SYNC_SERVER_SOURCE:-$DEFAULT_SERVER_SOURCE}"
CADDY_VERSION="${CADDY_VERSION:-2.8.4}"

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
  --port <port>          Port interne du serveur (défaut : 8787).
  --token <code>         Code d'accès : 16 caractères minimum (lettres, chiffres, . _ -).
                         Défaut : 32 caractères hexadécimaux aléatoires.
  --data-dir <dossier>   Dossier des fichiers (défaut : /var/lib/notes-sync).
  --install-dir <dossier> Programme installé (défaut : /opt/notes-sync).
  --config <fichier>     Fichier de configuration (défaut : /etc/notes-sync/config.json).
  --server-source <url>  Source du script serveur (https://… ou file:///…).
  -h, --help             Affiche cette aide.

Sans --auto, le script pose les questions (nom de domaine, e-mail, HTTPS,
port, code d'accès) depuis le terminal.

Exemples :
  Interactive :
    curl -fsSL https://raw.githubusercontent.com/lozegerard28-droid/best-ipa/main/server/install-notes-sync.sh | sudo bash

  Automatique avec domaine et HTTPS :
    curl -fsSL https://raw.githubusercontent.com/lozegerard28-droid/best-ipa/main/server/install-notes-sync.sh \
      | sudo bash -s -- --auto --domain sync.example.com --https --email moi@example.com --token 0123456789abcdef0123456789abcdef

  Automatique sans domaine (HTTP sur le port 8787) :
    curl -fsSL https://raw.githubusercontent.com/lozegerard28-droid/best-ipa/main/server/install-notes-sync.sh \
      | sudo bash -s -- --auto --no-https --port 8787 --token 0123456789abcdef0123456789abcdef
EOF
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
        --port)
            [ $# -ge 2 ] || die "--port attend une valeur"
            PORT="$2"; shift ;;
        --port=*) PORT="${1#*=}" ;;
        --token)
            [ $# -ge 2 ] || die "--token attend une valeur"
            TOKEN="$2"; shift ;;
        --token=*) TOKEN="${1#*=}" ;;
        --data-dir)
            [ $# -ge 2 ] || die "--data-dir attend une valeur"
            DATA_DIR="$2"; shift ;;
        --data-dir=*) DATA_DIR="${1#*=}" ;;
        --install-dir)
            [ $# -ge 2 ] || die "--install-dir attend une valeur"
            INSTALL_DIR="$2"; shift ;;
        --install-dir=*) INSTALL_DIR="${1#*=}" ;;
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

# --- Validations de base ---------------------------------------------------

[ "$(id -u)" -eq 0 ] || die "ce script doit être lancé en root (sudo)."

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

valid_token() {
    local t="$1"
    [ -n "$t" ] || return 1
    [ "${#t}" -ge 16 ] || return 1
    [ "${#t}" -le 128 ] || return 1
    [[ "$t" =~ ^[A-Za-z0-9._-]+$ ]]
}

check_no_newline() {
    case "$1" in
        *$'\n'*|*$'\r'*) return 1 ;;
    esac
    return 0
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

# --- Questions (mode interactif) -------------------------------------------

if [ "$AUTO" -eq 0 ]; then
    if ! exec 3<>/dev/tty 2>/dev/null; then
        die "aucun terminal interactif pour poser les questions. Utilise le mode automatique : --auto --domain <domaine> --https --email <email> --token <code> (ou --auto --no-https)."
    fi
    say "Installation du serveur de synchronisation Note's"
    say "Appuie sur Entrée pour accepter la valeur entre crochets."
    say ""

    DOMAIN="$(ask "Nom de domaine qui pointe vers ce serveur (vide = sans domaine, accès par IP)" "$DOMAIN")"
    if [ -n "$DOMAIN" ]; then
        EMAIL="$(ask "Adresse e-mail pour Let's Encrypt (facultatif)" "$EMAIL")"
        if [ -z "$HTTPS" ]; then
            answer="$(ask "Activer HTTPS automatiquement avec Let's Encrypt ? (o/n)" "o")"
            case "$answer" in
                o|O|oui|Oui|y|Y|yes|YES) HTTPS="1" ;;
                *) HTTPS="0" ;;
            esac
        fi
    else
        HTTPS="${HTTPS:-0}"
        if [ "$HTTPS" = "1" ]; then
            die "--https demande un nom de domaine (--domain)."
        fi
    fi
    PORT="$(ask "Port interne du serveur" "$PORT")"
    default_token="${TOKEN:-$(gen_token)}"
    TOKEN="$(ask "Code d'accès du serveur (saisis le tien ou garde celui proposé)" "$default_token")"
    exec 3<&- 3>&-
    say ""
else
    if [ -z "$HTTPS" ]; then
        if [ -n "$DOMAIN" ]; then HTTPS="1"; else HTTPS="0"; fi
    fi
    if [ "$HTTPS" = "1" ] && [ -z "$DOMAIN" ]; then
        die "--https demande un nom de domaine (--domain)."
    fi
    if [ -z "$TOKEN" ]; then
        TOKEN="$(gen_token)"
    fi
fi

# --- Validations finales ---------------------------------------------------

if [ -n "$DOMAIN" ] && ! valid_domain "$DOMAIN"; then
    die "nom de domaine invalide : $DOMAIN"
fi
valid_email "$EMAIL" || die "adresse e-mail invalide : $EMAIL"
valid_port "$PORT" || die "port invalide : $PORT (attendu 1-65535)"
[ -n "$TOKEN" ] || die "code d'accès vide"
check_no_newline "$TOKEN" || die "le code d'accès ne doit pas contenir de retour à la ligne"
valid_token "$TOKEN" || die "code d'accès invalide : au moins 16 caractères, lettres, chiffres, points, tirets et tirets bas uniquement"
[ -n "$DATA_DIR" ] && [ -n "$INSTALL_DIR" ] && [ -n "$CONFIG_PATH" ] || die "chemins vides interdits"
for p in "$DATA_DIR" "$INSTALL_DIR" "$CONFIG_PATH"; do
    check_no_newline "$p" || die "chemin invalide"
done

if [ "$HTTPS" = "1" ]; then
    BIND_HOST="127.0.0.1"
    PUBLIC_URL="https://${DOMAIN}"
else
    BIND_HOST="0.0.0.0"
    PUBLIC_URL=""
fi

say "→ Préparation du serveur Note's…"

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

# --- Installation des fichiers --------------------------------------------

mkdir -p "$INSTALL_DIR" "$(dirname "$CONFIG_PATH")" "$DATA_DIR/files"
chmod 700 "$DATA_DIR" 2>/dev/null || true

SERVER_DEST="${INSTALL_DIR}/notes_sync_server.py"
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
        [ -f "$SERVER_SOURCE" ] || die "source serveur introuvable : $SERVER_SOURCE"
        cp "$SERVER_SOURCE" "$TMP_SERVER"
        ;;
esac
head -n 1 "$TMP_SERVER" | grep -q "python3" || die "le fichier serveur téléchargé est invalide"
"$PYTHON_BIN" -m py_compile "$TMP_SERVER" || die "le fichier serveur téléchargé ne compile pas"
rm -rf "${INSTALL_DIR}/__pycache__" 2>/dev/null || true
mv "$TMP_SERVER" "$SERVER_DEST"
chmod 755 "$SERVER_DEST"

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

# --- Utilisateur système dédié et permissions -----------------------------

SERVICE_USER=""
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
SERVICE_GROUP=""
if id -u notes-sync >/dev/null 2>&1; then
    SERVICE_USER="notes-sync"
    SERVICE_GROUP="$(id -gn "$SERVICE_USER" 2>/dev/null || echo "$SERVICE_USER")"
    chown -R "$SERVICE_USER":"$SERVICE_GROUP" "$DATA_DIR" || warn "chown des données impossible"
    chmod 700 "$DATA_DIR"
    chown root:"$SERVICE_GROUP" "$CONFIG_PATH" 2>/dev/null || true
    chmod 640 "$CONFIG_PATH"
else
    chmod 600 "$CONFIG_PATH"
    chmod 700 "$DATA_DIR"
    warn "utilisateur système notes-sync indisponible : le service tournera en root (configuration protégée en 600)."
fi
chmod 755 "$INSTALL_DIR"
chmod 755 "$SERVER_DEST"

# --- Détection systemd -----------------------------------------------------

USE_SYSTEMD=0
if [ -d /run/systemd/system ] && command -v systemctl >/dev/null 2>&1; then
    USE_SYSTEMD=1
fi

# --- Installation de Caddy (HTTPS) ----------------------------------------

CADDY_BIN=""
CADDYFILE="$(dirname "$CONFIG_PATH")/Caddyfile"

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

if [ "$HTTPS" = "1" ]; then
    CADDY_BIN="$(command -v caddy || true)"
    if [ -z "$CADDY_BIN" ]; then
        say "→ Installation de Caddy (HTTPS automatique)…"
        install_caddy_binary || install_caddy_apt || die "installation de Caddy impossible (télécharge https://caddyserver.com/docs/install puis relance avec --no-https ou installe Caddy)."
    fi
    [ -x "$CADDY_BIN" ] || [ -n "$(command -v "$CADDY_BIN" 2>/dev/null || true)" ] || die "Caddy introuvable"

    {
        if [ -n "$EMAIL" ]; then
            printf '{\n\temail %s\n}\n\n' "$EMAIL"
        fi
        printf '%s {\n\treverse_proxy 127.0.0.1:%s\n}\n' "$DOMAIN" "$PORT"
    } > "$CADDYFILE"
    chmod 644 "$CADDYFILE"

    if command -v ss >/dev/null 2>&1; then
        if ss -ltn 2>/dev/null | awk '{print $4}' | grep -Eq '(^|:)(80|443)$'; then
            warn "un service écoute déjà sur le port 80 ou 443. Caddy a besoin de ces ports (arrête l'autre serveur web, ou utilise --no-https)."
        fi
    fi

    if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "Status: active"; then
        ufw allow 80/tcp >/dev/null 2>&1 || warn "ufw : impossible d'ouvrir le port 80"
        ufw allow 443/tcp >/dev/null 2>&1 || warn "ufw : impossible d'ouvrir le port 443"
    fi
    if command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
        firewall-cmd --permanent --add-service=http >/dev/null 2>&1 || true
        firewall-cmd --permanent --add-service=https >/dev/null 2>&1 || true
        firewall-cmd --reload >/dev/null 2>&1 || true
    fi
else
    if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "Status: active"; then
        ufw allow "${PORT}/tcp" >/dev/null 2>&1 || warn "ufw : impossible d'ouvrir le port ${PORT}"
    fi
    if command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
        firewall-cmd --permanent --add-port="${PORT}/tcp" >/dev/null 2>&1 || true
        firewall-cmd --reload >/dev/null 2>&1 || true
    fi
fi

# --- Service notes-sync ----------------------------------------------------

SYSTEMD_DIR="/etc/systemd/system"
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
${SERVICE_USER_LINES}ExecStart=${PYTHON_BIN} ${SERVER_DEST} --config ${CONFIG_PATH}
Environment=PYTHONUNBUFFERED=1
Restart=always
RestartSec=3
UMask=0077
NoNewPrivileges=true
PrivateTmp=true
PrivateDevices=true
ProtectSystem=strict
ProtectHome=true
ProtectKernelTunables=true
ProtectKernelModules=true
ProtectControlGroups=true
ProtectHostname=true
RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX
RestrictNamespaces=true
RestrictRealtime=true
RestrictSUIDSGID=true
LockPersonality=true
MemoryDenyWriteExecute=true
CapabilityBoundingSet=
AmbientCapabilities=
SystemCallArchitectures=native
ReadWritePaths=${DATA_DIR}

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    if systemctl enable notes-sync.service >/dev/null 2>&1; then
        AUTO_START_DESC="activé (systemd : notes-sync.service)"
    else
        warn "activation au démarrage de notes-sync.service impossible (systemctl enable)."
    fi
    systemctl restart notes-sync.service || die "démarrage du service notes-sync impossible (systemctl status notes-sync)"
else
    PID_FILE="${INSTALL_DIR}/notes_sync.pid"
    if [ -f "$PID_FILE" ]; then
        old_pid="$(cat "$PID_FILE" 2>/dev/null || true)"
        if [[ "$old_pid" =~ ^[0-9]+$ ]] && kill -0 "$old_pid" 2>/dev/null; then
            kill "$old_pid" 2>/dev/null || true
            sleep 0.5
            kill -9 "$old_pid" 2>/dev/null || true
        fi
        rm -f "$PID_FILE"
    fi
    nohup "$PYTHON_BIN" "$SERVER_DEST" --config "$CONFIG_PATH" \
        > "${INSTALL_DIR}/notes-sync.log" 2>&1 &
    echo $! > "$PID_FILE"
    CRON_FILE="/etc/cron.d/notes-sync"
    if [ -d /etc/cron.d ]; then
        printf '@reboot root %s %s --config %s >> %s/notes-sync.log 2>&1 &\n' \
            "$PYTHON_BIN" "$SERVER_DEST" "$CONFIG_PATH" "$INSTALL_DIR" > "$CRON_FILE" 2>/dev/null || true
        chmod 644 "$CRON_FILE" 2>/dev/null || true
        AUTO_START_DESC="activé (cron @reboot, systemd absent)"
    fi
fi

# Attend que le serveur réponde.
healthy=0
for _ in $(seq 1 24); do
    if curl -fsS -m 2 "http://127.0.0.1:${PORT}/health" >/dev/null 2>&1; then
        healthy=1
        break
    fi
    sleep 0.5
done
if [ "$healthy" -ne 1 ]; then
    if [ "$USE_SYSTEMD" -eq 1 ]; then
        systemctl status notes-sync.service --no-pager >&2 || true
    elif [ -f "${INSTALL_DIR}/notes-sync.log" ]; then
        tail -n 20 "${INSTALL_DIR}/notes-sync.log" >&2 || true
    fi
    die "le serveur ne répond pas sur 127.0.0.1:${PORT} (consulte les journaux ci-dessus)."
fi
say "→ Serveur synchronisation démarré sur 127.0.0.1:${PORT}."

# --- Service Caddy (si HTTPS) ---------------------------------------------

if [ "$HTTPS" = "1" ]; then
    if [ "$USE_SYSTEMD" -eq 1 ]; then
        cat > "${SYSTEMD_DIR}/notes-sync-caddy.service" <<EOF
[Unit]
Description=Note's sync HTTPS (Caddy)
After=network-online.target notes-sync.service
Wants=network-online.target

[Service]
Type=simple
ExecStart=${CADDY_BIN} run --config ${CADDYFILE} --adapter caddyfile
Restart=always
RestartSec=3
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=full
ProtectHome=true

[Install]
WantedBy=multi-user.target
EOF
        systemctl daemon-reload
        systemctl enable notes-sync-caddy.service >/dev/null 2>&1 || warn "activation au démarrage de notes-sync-caddy.service impossible."
        systemctl restart notes-sync-caddy.service || die "démarrage de Caddy impossible (systemctl status notes-sync-caddy)"
    else
        CADDY_PID_FILE="${INSTALL_DIR}/caddy.pid"
        if [ -f "$CADDY_PID_FILE" ]; then
            old_pid="$(cat "$CADDY_PID_FILE" 2>/dev/null || true)"
            if [[ "$old_pid" =~ ^[0-9]+$ ]] && kill -0 "$old_pid" 2>/dev/null; then
                kill "$old_pid" 2>/dev/null || true
                sleep 0.5
                kill -9 "$old_pid" 2>/dev/null || true
            fi
            rm -f "$CADDY_PID_FILE"
        fi
        nohup "$CADDY_BIN" run --config "$CADDYFILE" --adapter caddyfile \
            > "${INSTALL_DIR}/caddy.log" 2>&1 &
        echo $! > "$CADDY_PID_FILE"
    fi
    say "→ Caddy lancé : certificat HTTPS automatique pour ${DOMAIN} (premier démarrage : quelques secondes)."
else
    # Si une ancienne installation HTTPS existait, on arrête son service Caddy.
    if [ "$USE_SYSTEMD" -eq 1 ] && [ -f "${SYSTEMD_DIR}/notes-sync-caddy.service" ]; then
        systemctl disable --now notes-sync-caddy.service >/dev/null 2>&1 || true
        rm -f "${SYSTEMD_DIR}/notes-sync-caddy.service"
        systemctl daemon-reload
    fi
    if [ -f "${INSTALL_DIR}/caddy.pid" ]; then
        old_pid="$(cat "${INSTALL_DIR}/caddy.pid" 2>/dev/null || true)"
        if [[ "$old_pid" =~ ^[0-9]+$ ]] && kill -0 "$old_pid" 2>/dev/null; then
            kill "$old_pid" 2>/dev/null || true
        fi
        rm -f "${INSTALL_DIR}/caddy.pid"
    fi
    if [ -z "$PUBLIC_URL" ]; then
        pub_ip="$(curl -fsS -m 5 https://api.ipify.org 2>/dev/null || true)"
        if [ -n "$pub_ip" ]; then
            PUBLIC_URL="http://${pub_ip}:${PORT}"
        else
            PUBLIC_URL="http://<IP-du-serveur>:${PORT}"
        fi
    fi
fi

# --- Résumé ---------------------------------------------------------------

say ""
say "=============================================================="
say " Note's — serveur de synchronisation installé"
say "=============================================================="
say " Adresse du serveur : ${PUBLIC_URL}"
say " Code d'accès       : ${TOKEN}"
if [ "$HTTPS" = "1" ]; then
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
    if [ "$HTTPS" = "1" ]; then
        say " Service HTTPS      : systemctl status notes-sync-caddy"
    fi
else
    say " Mode               : sans systemd (processus en arrière-plan, PID dans ${INSTALL_DIR}/notes_sync.pid)"
    say " Journaux           : ${INSTALL_DIR}/notes-sync.log"
fi
say " Fichiers           : ${DATA_DIR}"
say " Configuration      : ${CONFIG_PATH}"
say "--------------------------------------------------------------"
say " Dans Note's : Réglages › Sauvegarde, serveur & stockage › Connexion & synchronisation"
say " Entre l'adresse du serveur et le code d'accès ci-dessus, puis appuie sur « Tester la connexion »."
say " La sauvegarde reste grisée tant que le serveur n'est pas connecté."
if [ "$HTTPS" = "1" ]; then
    say " Si le certificat n'est pas encore prêt, attends quelques secondes puis relance le test."
fi
say "=============================================================="
