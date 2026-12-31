#!/usr/bin/env python3
"""Note's — serveur de synchronisation auto-hébergé.

Serveur HTTP léger (bibliothèque standard Python uniquement) pour synchroniser
les sauvegardes de Note's entre plusieurs appareils. Les fichiers sont stockés
tels quels sous <dataDir>/files/<clé> (clés de la forme « Documents/... »,
« AppSupport/... », « Group/Documents/... »).

Points d'entrée :
  GET    /                      page web « Le serveur est actif »
  GET    /health                 état du serveur (sans code d'accès)
  GET    /api/manifest           liste des fichiers : { size, mtimeMs }
  GET    /api/file?path=<clé>    télécharge un fichier
  PUT    /api/file?path=<clé>    envoie un fichier (corps brut)
  DELETE /api/file?path=<clé>    supprime un fichier

Serveur parent (contrôle parental, indépendant des fichiers synchronisés) :
  POST   /api/parent/setup       configure le mot de passe spécial (code d'accès principal requis)
  GET    /api/parent/state       lit l'état parental partagé (en-tête X-Notes-Parent-Password)
  PUT    /api/parent/state       remplace l'état parental partagé (même en-tête)

Les routes /api/manifest et /api/file (et /api/parent/setup) exigent
« Authorization: Bearer <code> » ou « X-Notes-Token: <code> ».

Durcissement : en-têtes de sécurité, limitation des essais de code par IP,
taille maximale par fichier, réserve d'espace disque, permissions privées
(umask 077) et service systemd isolé (voir install-notes-sync.sh).

Par défaut, l'installation se trouve dans /var/www/Note's : le programme et
config.json à la racine, les fichiers synchronisés dans data/.
"""

import argparse
import hashlib
import hmac
import json
import os
import re
import secrets
import shutil
import signal
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlsplit

SERVICE_NAME = "notes-sync"
PROTOCOL_VERSION = 1
CHUNK_SIZE = 1024 * 1024
MAX_KEY_LENGTH = 1024
MAX_FILE_BYTES = 8 * 1024 * 1024 * 1024   # 8 Gio par fichier
MAX_PARENT_BYTES = 4 * 1024 * 1024        # 4 Mio pour l'état du contrôle parental
PARENT_PASSWORD_RE = re.compile(r"^[A-Za-z0-9_-]{12,128}$")
PARENT_PBKDF2_ITERATIONS = 120000
MIN_FREE_BYTES = 256 * 1024 * 1024        # réserve d'espace disque
AUTH_FAILURE_LIMIT = 10                   # essais ratés autorisés…
AUTH_FAILURE_WINDOW = 60.0                # …par fenêtre de 60 secondes
AUTH_LOCKOUT_SECONDS = 300.0              # puis blocage temporaire de 5 minutes
SECURITY_HEADERS = (
    ("X-Content-Type-Options", "nosniff"),
    ("X-Frame-Options", "DENY"),
    ("Referrer-Policy", "no-referrer"),
    ("Content-Security-Policy", "default-src 'none'; frame-ancestors 'none'"),
)
HTML_SECURITY_HEADERS = (
    ("X-Content-Type-Options", "nosniff"),
    ("X-Frame-Options", "DENY"),
    ("Referrer-Policy", "no-referrer"),
    ("Content-Security-Policy",
     "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"),
)
ROOT_PAGE = ("""<!DOCTYPE html>
<html lang="fr">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<title>Le serveur est actif</title>
<style>
  :root { color-scheme: light dark; }
  * { box-sizing: border-box; }
  html, body { height: 100%; margin: 0; }
  body {
    display: flex; align-items: center; justify-content: center;
    padding: 24px;
    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Helvetica, Arial, sans-serif;
    color: #111827;
    background: radial-gradient(circle at 20% 10%, #e8f0ff 0%, #f5f6fb 45%, #eef1f8 100%);
  }
  .card {
    display: flex; align-items: center; gap: 18px;
    padding: 28px 36px;
    border: 1px solid rgba(15, 23, 42, 0.08);
    border-radius: 24px;
    background: rgba(255, 255, 255, 0.82);
    box-shadow: 0 24px 60px rgba(15, 23, 42, 0.12);
    -webkit-backdrop-filter: blur(18px);
    backdrop-filter: blur(18px);
  }
  .dot {
    position: relative; flex: 0 0 auto;
    width: 18px; height: 18px;
    border-radius: 50%;
    background: #22c55e;
    box-shadow: 0 0 0 6px rgba(34, 197, 94, 0.16);
  }
  .dot::after {
    content: ""; position: absolute; inset: -8px;
    border: 2px solid rgba(34, 197, 94, 0.45);
    border-radius: 50%;
    animation: pulse 2.2s ease-out infinite;
  }
  @keyframes pulse {
    0% { transform: scale(0.5); opacity: 0.9; }
    100% { transform: scale(1.5); opacity: 0; }
  }
  h1 {
    margin: 0;
    font-size: clamp(22px, 4vw, 30px);
    font-weight: 700;
    letter-spacing: -0.02em;
  }
  @media (prefers-color-scheme: dark) {
    body {
      color: #f8fafc;
      background: radial-gradient(circle at 20% 10%, #172554 0%, #0b1220 50%, #060913 100%);
    }
    .card {
      border-color: rgba(148, 163, 184, 0.18);
      background: rgba(15, 23, 42, 0.72);
      box-shadow: 0 24px 60px rgba(0, 0, 0, 0.45);
    }
  }
  @media (prefers-reduced-motion: reduce) {
    .dot::after { animation: none; opacity: 0; }
  }
</style>
</head>
<body>
  <main class="card">
    <span class="dot" aria-hidden="true"></span>
    <h1>Le serveur est actif</h1>
  </main>
</body>
</html>
""").encode("utf-8")


class InsufficientStorage(Exception):
    """Espace disque insuffisant pour accepter un envoi."""

DEFAULT_INSTALL_DIR = "/var/www/Note's"
DEFAULT_CONFIG = os.path.join(DEFAULT_INSTALL_DIR, "config.json")
DEFAULTS = {
    "token": "",
    "dataDir": os.path.join(DEFAULT_INSTALL_DIR, "data"),
    "host": "127.0.0.1",
    "port": 8787,
}
TEMP_FILE_MAX_AGE = 6 * 3600                 # restes d'un envoi interrompu
AUTH_FAILURE_DELAY = 0.25                    # ralentit les essais de code


def log_event(message):
    """Écrit un événement important sur la sortie d'erreur (journal systemd)."""
    try:
        stamp = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
        sys.stderr.write("[notes-sync %s] %s\n" % (stamp, message))
        sys.stderr.flush()
    except Exception:
        pass


def log(message):
    if os.environ.get("NOTES_SYNC_DEBUG"):
        log_event(message)


def load_config(path, overrides):
    cfg = dict(DEFAULTS)
    if path and os.path.isfile(path):
        try:
            with open(path, "r", encoding="utf-8") as f:
                data = json.load(f)
            if isinstance(data, dict):
                for key in DEFAULTS:
                    if key in data:
                        cfg[key] = data[key]
        except Exception as exc:
            sys.stderr.write("notes-sync: config illisible (%s): %s\n" % (path, exc))
            sys.exit(2)
    for key, value in overrides.items():
        if value is not None:
            cfg[key] = value
    try:
        cfg["port"] = int(cfg["port"])
    except Exception:
        sys.stderr.write("notes-sync: port invalide\n")
        sys.exit(2)
    if not (1 <= cfg["port"] <= 65535):
        sys.stderr.write("notes-sync: port hors limites (1-65535)\n")
        sys.exit(2)
    cfg["token"] = str(cfg.get("token") or "")
    cfg["dataDir"] = str(cfg.get("dataDir") or DEFAULTS["dataDir"])
    cfg["host"] = str(cfg.get("host") or DEFAULTS["host"])
    if not cfg["dataDir"].startswith("/") or "\x00" in cfg["dataDir"]:
        sys.stderr.write("notes-sync: dataDir invalide (chemin absolu attendu)\n")
        sys.exit(2)
    if not cfg["host"] or any(ch.isspace() for ch in cfg["host"]):
        sys.stderr.write("notes-sync: adresse d'écoute invalide\n")
        sys.exit(2)
    if not cfg["token"]:
        sys.stderr.write("notes-sync: aucun code d'accès (token) configuré\n")
        sys.exit(2)
    if any(ord(ch) < 32 or ord(ch) == 127 for ch in cfg["token"]):
        sys.stderr.write("notes-sync: code d'accès invalide (caractère de contrôle)\n")
        sys.exit(2)
    if len(cfg["token"]) > 512:
        sys.stderr.write("notes-sync: code d'accès trop long (512 caractères maximum)\n")
        sys.exit(2)
    return cfg


def validate_key(raw):
    """Renvoie la clé normalisée ou None si elle est invalide."""
    if raw is None:
        return None
    if not isinstance(raw, str):
        return None
    if not raw or len(raw) > MAX_KEY_LENGTH:
        return None
    if raw.startswith("/") or "\\" in raw or "\x00" in raw:
        return None
    parts = raw.split("/")
    for part in parts:
        if part == "" or part == "." or part == "..":
            return None
        if len(part) > 255:
            return None
        # Noms réservés aux envois temporaires (jamais visibles dans le manifeste).
        if part.startswith(".notes-tmp-"):
            return None
    key = "/".join(parts)
    if not re.match(r"^[A-Za-z0-9._\-/ @()+,'\[\]&=~%!#$^;{}]+$", key):
        # Autorise les noms courants (y compris espaces et caractères accentués)
        # tout en refusant les caractères de contrôle.
        for ch in key:
            if ord(ch) < 32 or ch in ("\\", "\x7f"):
                return None
    return key


class FileStore:
    """Stockage fichiers + index, sûr en accès concurrent."""

    def __init__(self, data_dir):
        self.data_dir = os.path.abspath(data_dir)
        self.files_dir = os.path.join(self.data_dir, "files")
        self.index_path = os.path.join(self.data_dir, "index.json")
        self.lock = threading.RLock()
        os.makedirs(self.files_dir, exist_ok=True)
        self.files_root_real = os.path.realpath(self.files_dir)
        self.index = {}
        self._cleanup_stale_temps()
        self._load_index()

    # --- Index ---

    def _cleanup_stale_temps(self):
        """Supprime les fichiers temporaires laissés par un arrêt brutal."""
        now = time.time()
        try:
            for name in os.listdir(self.data_dir):
                if not name.startswith(".index-"):
                    continue
                full = os.path.join(self.data_dir, name)
                try:
                    if os.path.isfile(full) and now - os.path.getmtime(full) > TEMP_FILE_MAX_AGE:
                        os.unlink(full)
                except OSError:
                    pass
        except OSError:
            pass
        for dirpath, dirnames, filenames in os.walk(self.files_dir):
            for name in filenames:
                if not name.startswith(".notes-tmp-"):
                    continue
                full = os.path.join(dirpath, name)
                try:
                    if now - os.path.getmtime(full) > TEMP_FILE_MAX_AGE:
                        os.unlink(full)
                except OSError:
                    pass

    def _load_index(self):
        loaded = None
        try:
            with open(self.index_path, "r", encoding="utf-8") as f:
                data = json.load(f)
            if isinstance(data, dict) and isinstance(data.get("files"), dict):
                loaded = {}
                for key, value in data["files"].items():
                    if isinstance(key, str) and isinstance(value, dict):
                        try:
                            loaded[key] = {
                                "size": int(value.get("size", 0)),
                                "mtimeMs": int(value.get("mtimeMs", 0)),
                            }
                        except Exception:
                            continue
        except Exception:
            loaded = None
        if loaded is None:
            self.index = self._scan_files()
            self._save_index_locked()
        else:
            self.index = loaded
            # Retire les entrées dont le fichier n'existe plus.
            missing = [k for k in self.index if not os.path.isfile(self.local_path(k) or "")]
            if missing:
                for k in missing:
                    self.index.pop(k, None)
                self._save_index_locked()

    def _scan_files(self):
        result = {}
        root = self.files_dir
        for dirpath, dirnames, filenames in os.walk(root):
            dirnames[:] = [d for d in dirnames if not d.startswith(".notes-tmp-")]
            for name in filenames:
                if name.startswith(".notes-tmp-"):
                    continue
                full = os.path.join(dirpath, name)
                if os.path.islink(full) or not os.path.isfile(full):
                    continue
                rel = os.path.relpath(full, root).replace(os.sep, "/")
                if validate_key(rel) is None:
                    continue
                try:
                    st = os.stat(full)
                    result[rel] = {
                        "size": int(st.st_size),
                        "mtimeMs": int(round(st.st_mtime * 1000)),
                    }
                except OSError:
                    continue
        return result

    def _save_index_locked(self):
        try:
            os.makedirs(self.data_dir, exist_ok=True)
            fd, tmp = tempfile.mkstemp(prefix=".index-", dir=self.data_dir)
            try:
                with os.fdopen(fd, "w", encoding="utf-8") as f:
                    json.dump(
                        {"version": PROTOCOL_VERSION, "files": self.index},
                        f,
                        ensure_ascii=False,
                        separators=(",", ":"),
                    )
                    f.write("\n")
                os.replace(tmp, self.index_path)
            finally:
                if os.path.exists(tmp):
                    try:
                        os.unlink(tmp)
                    except OSError:
                        pass
        except OSError as exc:
            log("index non enregistré : %s" % exc)

    # --- Chemins ---

    def local_path(self, key):
        normalized = validate_key(key)
        if normalized is None:
            return None
        candidate = os.path.join(self.files_root_real, *normalized.split("/"))
        real = os.path.realpath(candidate)
        try:
            if os.path.commonpath([real, self.files_root_real]) != self.files_root_real:
                return None
        except ValueError:
            return None
        if real == self.files_root_real:
            return None
        return candidate

    # --- API ---

    def manifest(self):
        with self.lock:
            files = {}
            stale = []
            for key, meta in self.index.items():
                path = self.local_path(key)
                if path is None or not os.path.isfile(path):
                    stale.append(key)
                    continue
                try:
                    st = os.stat(path)
                except OSError:
                    stale.append(key)
                    continue
                files[key] = {
                    "size": int(st.st_size),
                    "mtimeMs": int(meta.get("mtimeMs", int(round(st.st_mtime * 1000)))),
                }
            if stale:
                for key in stale:
                    self.index.pop(key, None)
                self._save_index_locked()
            return files

    def stat(self, key):
        path = self.local_path(key)
        if path is None:
            return None
        with self.lock:
            if not os.path.isfile(path):
                return None
            try:
                st = os.stat(path)
            except OSError:
                return None
            meta = self.index.get(key) or {}
            return {
                "size": int(st.st_size),
                "mtimeMs": int(meta.get("mtimeMs", int(round(st.st_mtime * 1000)))),
                "path": path,
            }

    def store(self, key, length, mtime_ms, reader):
        """Écrit un fichier de façon atomique en lisant exactement `length` octets."""
        path = self.local_path(key)
        if path is None:
            return None
        if length < 0 or length > MAX_FILE_BYTES:
            raise InsufficientStorage()
        parent = os.path.dirname(path)
        os.makedirs(parent, exist_ok=True)
        # Vérifie à nouveau après création des dossiers (symlinks éventuels).
        if self.local_path(key) is None:
            return None
        try:
            free = shutil.disk_usage(parent).free
        except OSError:
            free = None
        if free is not None and free - length < MIN_FREE_BYTES:
            raise InsufficientStorage()
        fd, tmp = tempfile.mkstemp(prefix=".notes-tmp-", dir=parent)
        remaining = length
        try:
            with os.fdopen(fd, "wb") as out:
                while remaining > 0:
                    chunk = reader.read(min(CHUNK_SIZE, remaining))
                    if not chunk:
                        raise IOError("corps incomplet")
                    out.write(chunk)
                    remaining -= len(chunk)
                out.flush()
                os.fsync(out.fileno())
            os.replace(tmp, path)
        except Exception:
            try:
                if os.path.exists(tmp):
                    os.unlink(tmp)
            except OSError:
                pass
            raise
        with self.lock:
            self.index[key] = {"size": int(length), "mtimeMs": int(mtime_ms)}
            self._save_index_locked()
        return {"size": int(length), "mtimeMs": int(mtime_ms)}

    def delete(self, key):
        path = self.local_path(key)
        if path is None:
            return False
        with self.lock:
            removed = False
            try:
                if os.path.isfile(path):
                    os.unlink(path)
                    removed = True
            except OSError:
                pass
            self.index.pop(key, None)
            self._save_index_locked()
            # Nettoie les dossiers vides (sans remonter au-dessus de files/).
            parent = os.path.dirname(path)
            while parent and parent.startswith(self.files_root_real + os.sep):
                try:
                    os.rmdir(parent)
                except OSError:
                    break
                parent = os.path.dirname(parent)
            return removed


class AuthLimiter:
    """Limite les essais de code d'accès par adresse IP."""

    def __init__(self, limit=AUTH_FAILURE_LIMIT, window=AUTH_FAILURE_WINDOW, lockout=AUTH_LOCKOUT_SECONDS):
        self.limit = limit
        self.window = window
        self.lockout = lockout
        self.lock = threading.Lock()
        self.failures = {}
        self.locked_until = {}

    def _prune_locked(self, ip, now):
        times = self.failures.get(ip)
        if not times:
            return
        cutoff = now - self.window
        kept = [t for t in times if t >= cutoff]
        if kept:
            self.failures[ip] = kept
        else:
            self.failures.pop(ip, None)

    def retry_after(self, ip):
        now = time.monotonic()
        with self.lock:
            until = self.locked_until.get(ip, 0.0)
            if until > now:
                return max(1, int(until - now + 0.999))
            if until:
                self.locked_until.pop(ip, None)
            self._prune_locked(ip, now)
            return 0

    def _prune_all_locked(self, now):
        # Évite que la table grossisse sans fin (beaucoup d'adresses différentes).
        if len(self.failures) + len(self.locked_until) < 1024:
            return
        horizon = now - self.lockout
        for ip in list(self.failures):
            kept = [t for t in self.failures[ip] if t >= horizon]
            if kept:
                self.failures[ip] = kept
            else:
                self.failures.pop(ip, None)
        for ip in list(self.locked_until):
            if self.locked_until[ip] <= now:
                self.locked_until.pop(ip, None)

    def record_failure(self, ip):
        """Enregistre un échec ; renvoie True si l'adresse vient d'être bloquée."""
        now = time.monotonic()
        with self.lock:
            self._prune_all_locked(now)
            self._prune_locked(ip, now)
            times = self.failures.setdefault(ip, [])
            times.append(now)
            if len(times) >= self.limit:
                self.locked_until[ip] = now + self.lockout
                self.failures[ip] = []
                return True
        return False

    def record_success(self, ip):
        with self.lock:
            self.failures.pop(ip, None)
            self.locked_until.pop(ip, None)


class ParentalStore:
    """Espace du serveur parent : mot de passe spécial (haché) et état JSON.

    Stocké sous <dataDir>/parent/, séparé des fichiers synchronisés et de leur
    index. Le mot de passe spécial n'est jamais écrit en clair.
    """

    def __init__(self, data_dir):
        self.dir = os.path.join(os.path.abspath(data_dir), "parent")
        self.auth_path = os.path.join(self.dir, "auth.json")
        self.state_path = os.path.join(self.dir, "state.json")
        self.lock = threading.RLock()
        os.makedirs(self.dir, exist_ok=True)

    def _write_atomic(self, path, data):
        tmp = path + ".tmp-%d-%d" % (os.getpid(), threading.get_ident())
        with open(tmp, "wb") as f:
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
        try:
            os.chmod(tmp, 0o600)
        except OSError:
            pass
        os.replace(tmp, path)

    def configured(self):
        return os.path.isfile(self.auth_path)

    def set_password(self, password):
        salt = secrets.token_bytes(16)
        iterations = PARENT_PBKDF2_ITERATIONS
        digest = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), salt, iterations)
        payload = {"version": 1, "iterations": iterations, "salt": salt.hex(), "hash": digest.hex()}
        with self.lock:
            self._write_atomic(self.auth_path, json.dumps(payload).encode("utf-8"))

    def verify_password(self, password):
        with self.lock:
            try:
                with open(self.auth_path, "r", encoding="utf-8") as f:
                    auth = json.load(f)
                salt = bytes.fromhex(auth["salt"])
                iterations = int(auth["iterations"])
                expected = bytes.fromhex(auth["hash"])
            except Exception:
                return False
        if iterations < 10000 or iterations > 2000000 or len(expected) != 32:
            return False
        actual = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), salt, iterations)
        return hmac.compare_digest(actual, expected)

    def get_state(self):
        with self.lock:
            try:
                with open(self.state_path, "r", encoding="utf-8") as f:
                    return json.load(f)
            except FileNotFoundError:
                return None
            except Exception:
                return None

    def set_state(self, state):
        data = json.dumps(state, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        with self.lock:
            self._write_atomic(self.state_path, data)


class SyncHTTPServer(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True
    request_queue_size = 128

    def __init__(self, address, handler, store, token):
        self.store = store
        self.token = token
        self.limiter = AuthLimiter()
        self.parental = ParentalStore(store.data_dir)
        self.parentLimiter = AuthLimiter()
        super().__init__(address, handler)


class SyncHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = "NotesSync/3"
    sys_version = ""
    timeout = 60  # protège contre les connexions bloquées (slowloris)

    # Journal minimal.
    def log_message(self, fmt, *args):
        log((fmt % args) if args else fmt)

    # --- Utilitaires ---

    def _send_security_headers(self, headers=SECURITY_HEADERS):
        for name, value in headers:
            self.send_header(name, value)
        self.send_header("Cache-Control", "no-store")
        if self.headers.get("X-Forwarded-Proto", "").lower() == "https":
            self.send_header("Strict-Transport-Security", "max-age=31536000; includeSubDomains")

    def _send_html(self, status, body, headers=HTML_SECURITY_HEADERS, close=False):
        try:
            self.send_response(status)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self._send_security_headers(headers)
            if close:
                self.send_header("Connection", "close")
                self.close_connection = True
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError, OSError):
            self.close_connection = True

    def _send_json(self, status, payload, extra_headers=None, close=False):
        body = json.dumps(payload, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        try:
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self._send_security_headers()
            if extra_headers:
                for name, value in extra_headers.items():
                    self.send_header(name, value)
            if close:
                self.send_header("Connection", "close")
                self.close_connection = True
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError, OSError):
            self.close_connection = True

    def _send_error_json(self, status, message, close=False):
        self._send_json(status, {"ok": False, "error": message}, close=close)

    def _token_from_request(self):
        auth = self.headers.get("Authorization", "")
        if auth:
            parts = auth.strip().split(None, 1)
            if len(parts) == 2 and parts[0].lower() == "bearer":
                return parts[1].strip()
            return ""
        return self.headers.get("X-Notes-Token", "").strip()

    def _authorized(self):
        supplied = self._token_from_request()
        if not supplied:
            return False
        try:
            return hmac.compare_digest(supplied.encode("utf-8"), self.server.token.encode("utf-8"))
        except Exception:
            return False

    def _client_ip(self):
        ip = self.client_address[0] if self.client_address else ""
        # Derrière Caddy (écoute sur 127.0.0.1), l'adresse réelle du client est
        # ajoutée en dernier dans X-Forwarded-For. On garde donc la dernière
        # entrée (la seule que le mandataire a vue) : un client ne peut pas
        # usurper une adresse pour contourner la limitation des essais.
        if ip in ("127.0.0.1", "::1"):
            forwarded = self.headers.get("X-Forwarded-For", "")
            if forwarded:
                candidate = forwarded.split(",")[-1].strip()
                if candidate and len(candidate) <= 64 and re.match(r"^[0-9A-Fa-f:.]+$", candidate):
                    ip = candidate
        return ip or "inconnue"

    def _require_auth(self):
        ip = self._client_ip()
        limiter = self.server.limiter
        retry = limiter.retry_after(ip)
        close = self.command in ("PUT", "POST", "PATCH")
        if retry > 0:
            log_event("trop d'essais depuis %s — nouveau essai dans %ds" % (ip, retry))
            self._send_json(429, {"ok": False, "error": "too many attempts"},
                            extra_headers={"Retry-After": str(retry)}, close=close)
            return False
        if self._authorized():
            limiter.record_success(ip)
            return True
        locked = limiter.record_failure(ip)
        log_event("code d'accès refusé depuis %s%s" % (
            ip, " — essais bloqués temporairement" if locked else ""))
        time.sleep(AUTH_FAILURE_DELAY)
        # Ferme la connexion si un corps n'a pas été lu (évite de corrompre keep-alive).
        self._send_error_json(401, "unauthorized", close=close)
        return False

    def _parent_password(self):
        return self.headers.get("X-Notes-Parent-Password", "").strip()

    def _require_parent_auth(self):
        if not self.server.parental.configured():
            self._send_error_json(404, "parent server not configured")
            return False
        ip = self._client_ip()
        limiter = self.server.parentLimiter
        retry = limiter.retry_after(ip)
        close = self.command in ("PUT", "POST", "PATCH")
        if retry > 0:
            log_event("trop d'essais parentaux depuis %s — nouveau essai dans %ds" % (ip, retry))
            self._send_json(429, {"ok": False, "error": "too many attempts"},
                            extra_headers={"Retry-After": str(retry)}, close=close)
            return False
        supplied = self._parent_password()
        if supplied and self.server.parental.verify_password(supplied):
            limiter.record_success(ip)
            return True
        locked = limiter.record_failure(ip)
        log_event("mot de passe spécial refusé depuis %s%s" % (
            ip, " — essais bloqués temporairement" if locked else ""))
        time.sleep(AUTH_FAILURE_DELAY)
        self._send_error_json(401, "unauthorized", close=close)
        return False

    def _read_json_body(self, max_bytes):
        length_header = self.headers.get("Content-Length")
        if length_header is None:
            self._send_error_json(411, "length required", close=True)
            return None
        try:
            length = int(length_header)
        except Exception:
            self._send_error_json(400, "invalid length", close=True)
            return None
        if length < 0 or length > max_bytes:
            self._send_json(413, {"ok": False, "error": "payload too large"}, close=True)
            return None
        data = self.rfile.read(length)
        if len(data) != length:
            self._send_error_json(400, "incomplete body", close=True)
            return None
        try:
            obj = json.loads(data.decode("utf-8"))
        except Exception:
            self._send_error_json(400, "invalid json", close=True)
            return None
        if not isinstance(obj, dict):
            self._send_error_json(400, "invalid json", close=True)
            return None
        return obj

    def _query(self):
        try:
            parsed = urlsplit(self.path)
            query = parse_qs(parsed.query, keep_blank_values=True)
            return parsed.path, query
        except Exception:
            return "", {}

    def _path_key(self, query):
        values = query.get("path")
        if not values:
            return None, "missing path"
        raw = values[0]
        key = validate_key(raw)
        if key is None:
            return None, "invalid path"
        return key, None

    # --- Routes ---

    def do_GET(self):
        path, query = self._query()
        if path == "/health":
            self._send_json(200, {"ok": True, "service": SERVICE_NAME, "version": PROTOCOL_VERSION})
            return
        if path == "/":
            self._send_html(200, ROOT_PAGE)
            return
        if path == "/api/manifest":
            if not self._require_auth():
                return
            files = self.server.store.manifest()
            self._send_json(200, {"version": PROTOCOL_VERSION, "files": files})
            return
        if path == "/api/parent/state":
            if not self._require_parent_auth():
                return
            self._send_json(200, {"ok": True, "state": self.server.parental.get_state()})
            return
        if path == "/api/file":
            if not self._require_auth():
                return
            key, err = self._path_key(query)
            if key is None:
                self._send_error_json(400, err or "invalid path")
                return
            meta = self.server.store.stat(key)
            if meta is None:
                self._send_error_json(404, "not found")
                return
            try:
                f = open(meta["path"], "rb")
            except OSError:
                self._send_error_json(404, "not found")
                return
            with f:
                self.send_response(200)
                self.send_header("Content-Type", "application/octet-stream")
                self.send_header("Content-Length", str(meta["size"]))
                self.send_header("X-Notes-Mtime", str(meta["mtimeMs"]))
                self._send_security_headers()
                self.end_headers()
                try:
                    while True:
                        chunk = f.read(CHUNK_SIZE)
                        if not chunk:
                            break
                        self.wfile.write(chunk)
                except (BrokenPipeError, ConnectionResetError, OSError):
                    self.close_connection = True
            return
        self._send_error_json(404, "not found")

    def do_HEAD(self):
        path, query = self._query()
        if path == "/":
            self._send_html(200, ROOT_PAGE)
            return
        if path == "/health":
            body = json.dumps({"ok": True, "service": SERVICE_NAME, "version": PROTOCOL_VERSION}).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self._send_security_headers()
            self.end_headers()
            return
        self._send_error_json(404, "not found")

    def do_PUT(self):
        path, query = self._query()
        if path == "/api/parent/state":
            if not self._require_parent_auth():
                return
            obj = self._read_json_body(MAX_PARENT_BYTES)
            if obj is None:
                return
            try:
                self.server.parental.set_state(obj)
            except Exception:
                self._send_error_json(500, "write failed", close=True)
                return
            self._send_json(200, {"ok": True})
            return
        if path != "/api/file":
            self._send_error_json(404, "not found")
            return
        if not self._require_auth():
            return
        key, err = self._path_key(query)
        if key is None:
            self._send_error_json(400, err or "invalid path", close=True)
            return
        length_header = self.headers.get("Content-Length")
        if length_header is None:
            self._send_error_json(411, "length required", close=True)
            return
        try:
            length = int(length_header)
        except Exception:
            self._send_error_json(400, "invalid length", close=True)
            return
        if length < 0 or length > MAX_FILE_BYTES:
            self._send_json(413, {"ok": False, "error": "file too large"}, close=True)
            return
        mtime_header = self.headers.get("X-Notes-Mtime")
        if mtime_header is None or mtime_header == "":
            mtime_ms = int(round(time.time() * 1000))
        else:
            try:
                mtime_ms = int(mtime_header)
            except Exception:
                self._send_error_json(400, "invalid mtime", close=True)
                return
            if mtime_ms < 0:
                self._send_error_json(400, "invalid mtime", close=True)
                return
        try:
            result = self.server.store.store(key, length, mtime_ms, self.rfile)
        except InsufficientStorage:
            self._send_error_json(507, "insufficient storage", close=True)
            return
        except IOError:
            self._send_error_json(400, "incomplete body", close=True)
            return
        except OSError as exc:
            log("écriture impossible : %s" % exc)
            self._send_error_json(500, "write failed", close=True)
            return
        if result is None:
            self._send_error_json(400, "invalid path", close=True)
            return
        self._send_json(200, {"ok": True, "size": result["size"], "mtimeMs": result["mtimeMs"]})

    def do_DELETE(self):
        path, query = self._query()
        if path != "/api/file":
            self._send_error_json(404, "not found")
            return
        if not self._require_auth():
            return
        key, err = self._path_key(query)
        if key is None:
            self._send_error_json(400, err or "invalid path")
            return
        self.server.store.delete(key)
        self._send_json(200, {"ok": True})

    def do_POST(self):
        path, _ = self._query()
        if path == "/api/parent/setup":
            if not self._require_auth():
                return
            obj = self._read_json_body(4096)
            if obj is None:
                return
            password = obj.get("password")
            if not isinstance(password, str) or not PARENT_PASSWORD_RE.match(password):
                self._send_error_json(400, "invalid parent password", close=True)
                return
            try:
                self.server.parental.set_password(password)
            except Exception:
                self._send_error_json(500, "write failed", close=True)
                return
            log_event("mot de passe spécial du serveur parent configuré")
            self._send_json(200, {"ok": True, "configured": True}, close=True)
            return
        self._send_json(405, {"ok": False, "error": "method not allowed"},
                        extra_headers={"Allow": "GET, HEAD, PUT, DELETE, POST"}, close=True)

    def do_PATCH(self):
        self._send_json(405, {"ok": False, "error": "method not allowed"},
                        extra_headers={"Allow": "GET, HEAD, PUT, DELETE, POST"}, close=True)

    def do_OPTIONS(self):
        self._send_json(405, {"ok": False, "error": "method not allowed"},
                        extra_headers={"Allow": "GET, HEAD, PUT, DELETE, POST"}, close=True)


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser(description="Note's sync server")
    parser.add_argument("--config", default=DEFAULT_CONFIG, help="chemin du fichier config.json")
    parser.add_argument("--host", default=None, help="adresse d'écoute")
    parser.add_argument("--port", default=None, type=int, help="port d'écoute")
    parser.add_argument("--token", default=None, help="code d'accès")
    parser.add_argument("--data-dir", default=None, help="dossier des données")
    args = parser.parse_args()

    overrides = {
        "host": args.host,
        "port": args.port,
        "token": args.token,
        "dataDir": args.data_dir,
    }
    cfg = load_config(args.config, overrides)
    if len(cfg["token"]) < 16:
        sys.stderr.write("notes-sync: attention — code d'accès court (%d caractères) : utilise au moins 16 caractères\n" % len(cfg["token"]))
    try:
        mode = os.stat(args.config).st_mode
        if mode & 0o007 or mode & 0o020:
            sys.stderr.write("notes-sync: attention — %s est accessible ou modifiable par d'autres utilisateurs (chmod 640 ou 600 recommandé)\n" % args.config)
    except OSError:
        pass
    store = FileStore(cfg["dataDir"])
    try:
        httpd = SyncHTTPServer((cfg["host"], cfg["port"]), SyncHandler, store, cfg["token"])
    except OSError as exc:
        sys.stderr.write("notes-sync: écoute impossible sur %s:%s (%s)\n" % (cfg["host"], cfg["port"], exc))
        sys.exit(1)

    def stop(signum, frame):
        log("arrêt demandé (%s)" % signum)
        threading.Thread(target=httpd.shutdown, daemon=True).start()

    try:
        signal.signal(signal.SIGTERM, stop)
        signal.signal(signal.SIGINT, stop)
    except Exception:
        pass

    print("notes-sync listening on %s:%s (data: %s)" % (cfg["host"], cfg["port"], store.data_dir), flush=True)
    try:
        httpd.serve_forever(poll_interval=0.25)
    finally:
        try:
            httpd.server_close()
        except Exception:
            pass
        print("notes-sync stopped", flush=True)


if __name__ == "__main__":
    main()
