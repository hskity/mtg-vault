#!/usr/bin/env python3
"""Servidor leve de autenticação e sincronização de decks para o MTG Vault (CasaOS)."""

import argparse
import base64
import copy
import hashlib
import hmac
import html
import http.client
import json
import math
import os
import re
import secrets
import select
import shutil
import smtplib
import socket
import sqlite3
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from collections import OrderedDict, deque
from datetime import datetime, timezone
from email.message import EmailMessage
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

DB_PATH = os.environ.get("SYNC_DB_PATH", "/data/mtg_sync.db")
INSECURE_PLACEHOLDER_SECRETS = frozenset(
    {"", "troque-por-uma-chave-secreta-longa", "changeme", "secret"}
)
TOKEN_TTL_SECONDS = int(os.environ.get("SYNC_TOKEN_TTL_SECONDS", "3600"))
REFRESH_TOKEN_TTL_SECONDS = int(
    os.environ.get("SYNC_REFRESH_TOKEN_TTL_SECONDS", str(30 * 86400))
)
MIN_PASSWORD_LENGTH = int(os.environ.get("MIN_PASSWORD_LENGTH", "8"))
MAX_PROXY_RESPONSE_BYTES = 4 * 1024 * 1024
DECK_PROXY_CACHE_TTL_SECONDS = int(
    os.environ.get("DECK_PROXY_CACHE_TTL_SECONDS", "21600")
)
DECK_PROXY_CACHE_MAX_ENTRIES = 256
_DECK_PROXY_CACHE_LOCK = threading.Lock()
_DECK_PROXY_CACHE: OrderedDict[str, tuple[float, int, bytes, str]] = OrderedDict()
MAX_PENDING_TRADE_INTERESTS = 100
RATE_LIMIT_LOGIN_PER_MIN = int(os.environ.get("RATE_LIMIT_LOGIN_PER_MIN", "15"))
RATE_LIMIT_REGISTER_PER_MIN = int(os.environ.get("RATE_LIMIT_REGISTER_PER_MIN", "10"))
RATE_LIMIT_PASSWORD_PER_MIN = int(os.environ.get("RATE_LIMIT_PASSWORD_PER_MIN", "10"))
RATE_LIMIT_EMAIL_PER_MIN = int(os.environ.get("RATE_LIMIT_EMAIL_PER_MIN", "10"))
RATE_LIMIT_OCR_PER_MIN = int(os.environ.get("RATE_LIMIT_OCR_PER_MIN", "15"))
RATE_LIMIT_TRADE_INTEREST_PER_MIN = int(
    os.environ.get("RATE_LIMIT_TRADE_INTEREST_PER_MIN", "20")
)
SMTP_HOST = os.environ.get("SMTP_HOST", "").strip()
SMTP_PORT = int(os.environ.get("SMTP_PORT", "587") or "587")
SMTP_USER = os.environ.get("SMTP_USER", "").strip()
SMTP_PASS = os.environ.get("SMTP_PASS", "")
SMTP_FROM = os.environ.get("SMTP_FROM", "").strip()
SMTP_USE_TLS = os.environ.get("SMTP_USE_TLS", "true").strip().lower() != "false"
EMAIL_CODE_TTL_SECONDS = int(os.environ.get("EMAIL_CODE_TTL_SECONDS", "900"))
EMAIL_SENDER = None
LOGIN_MAX_FAILURES = int(os.environ.get("LOGIN_MAX_FAILURES", "5"))
LOGIN_LOCKOUT_BASE_SECONDS = float(os.environ.get("LOGIN_LOCKOUT_BASE_SECONDS", "30"))
LOGIN_LOCKOUT_MAX_SECONDS = float(os.environ.get("LOGIN_LOCKOUT_MAX_SECONDS", "300"))
REQUIRE_AUTH_FOR_TOOLS = (
    os.environ.get("REQUIRE_AUTH_FOR_TOOLS", "true").lower() == "true"
)
CORS_ALLOWED_ORIGINS = [
    o.strip().rstrip("/")
    for o in os.environ.get("CORS_ALLOWED_ORIGINS", "").split(",")
    if o.strip()
]
TRUSTED_PROXY_IPS = frozenset(
    ip.strip()
    for ip in os.environ.get("TRUSTED_PROXY_IPS", "127.0.0.1,::1").split(",")
    if ip.strip()
)
_OCR_SEMAPHORE = threading.BoundedSemaphore(2)
_BACKUP_STOP_EVENT = threading.Event()


def resolve_sync_secret(db_path: str | None = None) -> str:
    """Resolve um segredo criptográfico persistente, rejeitando placeholders públicos."""
    env_secret = os.environ.get("SYNC_SECRET", "").strip()
    if env_secret and env_secret not in INSECURE_PLACEHOLDER_SECRETS:
        return env_secret
    if env_secret:
        print(
            "[SECURITY WARNING] SYNC_SECRET usa placeholder inseguro; "
            "gerando/carregando segredo persistente local.",
            file=sys.stderr,
        )
    target = db_path or DB_PATH
    if not target or target == ":memory:":
        return secrets.token_hex(32)
    db_dir = os.path.dirname(os.path.abspath(target)) or "."
    secret_path = os.path.join(db_dir, ".sync_secret")
    try:
        if os.path.isfile(secret_path):
            with open(secret_path, "r", encoding="utf-8") as f:
                stored = f.read().strip()
            if stored and stored not in INSECURE_PLACEHOLDER_SECRETS:
                return stored
    except OSError:
        pass
    generated = secrets.token_hex(32)
    try:
        os.makedirs(db_dir, exist_ok=True)
        fd = os.open(secret_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(generated)
        os.chmod(secret_path, 0o600)
    except OSError:
        pass
    return generated


SECRET = resolve_sync_secret(DB_PATH)


def resolve_archidekt_secret(db_path: str | None = None) -> str:
    """Resolve um segredo dedicado para criptografia de tokens Archidekt."""
    env_secret = os.environ.get("ARCHIDEKT_KEY_SECRET", "").strip()
    if env_secret and env_secret not in INSECURE_PLACEHOLDER_SECRETS:
        return env_secret
    if env_secret:
        print(
            "[SECURITY WARNING] ARCHIDEKT_KEY_SECRET usa placeholder inseguro; "
            "gerando/carregando segredo persistente local.",
            file=sys.stderr,
        )
    target = db_path or DB_PATH
    if not target or target == ":memory:":
        return secrets.token_hex(32)
    db_dir = os.path.dirname(os.path.abspath(target)) or "."
    secret_path = os.path.join(db_dir, ".archidekt_secret")
    try:
        if os.path.isfile(secret_path):
            with open(secret_path, "r", encoding="utf-8") as f:
                stored = f.read().strip()
            if stored and stored not in INSECURE_PLACEHOLDER_SECRETS:
                return stored
    except OSError:
        pass
    generated = secrets.token_hex(32)
    try:
        os.makedirs(db_dir, exist_ok=True)
        fd = os.open(secret_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(generated)
        os.chmod(secret_path, 0o600)
    except OSError:
        pass
    return generated


ARCHIDEKT_KEY_SECRET = resolve_archidekt_secret(DB_PATH)
ARCHIDEKT_HTTP_OPENER = None


def _archidekt_subkeys(secret: str) -> tuple[bytes, bytes]:
    raw_secret = secret.encode("utf-8")
    enc_key = hmac.new(raw_secret, b"archidekt-enc-v1", hashlib.sha256).digest()
    mac_key = hmac.new(raw_secret, b"archidekt-mac-v1", hashlib.sha256).digest()
    return enc_key, mac_key


def _archidekt_keystream(enc_key: bytes, nonce: bytes, length: int) -> bytes:
    out = bytearray()
    counter = 0
    while len(out) < length:
        block = hashlib.sha256(enc_key + nonce + counter.to_bytes(4, "big")).digest()
        out.extend(block)
        counter += 1
    return bytes(out[:length])


def encrypt_integration_token(plaintext: str, secret: str | None = None) -> str:
    """Cifra token de integração com HMAC-SHA256 + SHA-256 CTR."""
    key = secret if secret is not None else ARCHIDEKT_KEY_SECRET
    enc_key, mac_key = _archidekt_subkeys(key)
    nonce = secrets.token_bytes(16)
    plain_bytes = plaintext.encode("utf-8")
    stream = _archidekt_keystream(enc_key, nonce, len(plain_bytes))
    cipher = bytes(a ^ b for a, b in zip(plain_bytes, stream))
    mac = hmac.new(mac_key, nonce + cipher, hashlib.sha256).digest()
    return (
        "v1:"
        + base64.urlsafe_b64encode(nonce).decode("ascii")
        + ":"
        + base64.urlsafe_b64encode(cipher).decode("ascii")
        + ":"
        + base64.urlsafe_b64encode(mac).decode("ascii")
    )


def decrypt_integration_token(blob: str, secret: str | None = None) -> str | None:
    """Decifra e autentica token de integração cifrado em repouso."""
    if not isinstance(blob, str) or not blob.startswith("v1:"):
        return None
    parts = blob.split(":")
    if len(parts) != 4:
        return None
    try:
        nonce = base64.urlsafe_b64decode(parts[1].encode("ascii"))
        cipher = base64.urlsafe_b64decode(parts[2].encode("ascii"))
        mac = base64.urlsafe_b64decode(parts[3].encode("ascii"))
    except Exception:
        return None
    key = secret if secret is not None else ARCHIDEKT_KEY_SECRET
    enc_key, mac_key = _archidekt_subkeys(key)
    expected_mac = hmac.new(mac_key, nonce + cipher, hashlib.sha256).digest()
    if not hmac.compare_digest(mac, expected_mac):
        return None
    stream = _archidekt_keystream(enc_key, nonce, len(cipher))
    plain = bytes(a ^ b for a, b in zip(cipher, stream))
    try:
        return plain.decode("utf-8")
    except UnicodeDecodeError:
        return None


def _archidekt_open(req: urllib.request.Request, timeout: int = 12):
    if ARCHIDEKT_HTTP_OPENER is not None:
        return ARCHIDEKT_HTTP_OPENER(req, timeout=timeout)
    return urllib.request.urlopen(req, timeout=timeout)
ALLOW_REGISTRATION = os.environ.get("ALLOW_REGISTRATION", "false").lower() == "true"
PORT = int(os.environ.get("PORT", "8090"))
PUBLIC_WEB_APP_URL = os.environ.get(
    "PUBLIC_WEB_APP_URL",
    "https://skity-midia.tail04bcb5.ts.net:8443/vault/",
)
SSE_KEEPALIVE_SECONDS = float(os.environ.get("SSE_KEEPALIVE_SECONDS", "15.0"))
PROTOCOL_VERSION = 2
SERVER_FEATURES = [
    "sync",
    "sync_collection",
    "share_decks",
    "match_rooms",
    "room_sse",
    "room_patch",
    "deck_proxy",
    "multi_card_ocr",
    "trade_binder",
    "archidekt_sync",
]
OPENCV_PYTHON_BIN = os.environ.get("OPENCV_PYTHON_BIN", "/usr/bin/python3")
ALLOWED_DECK_PROXY_HOSTS = frozenset(
    {
        "archidekt.com",
        "api2.moxfield.com",
        "www.moxfield.com",
        "moxfield.com",
        "www.mtggoldfish.com",
        "mtggoldfish.com",
        "tappedout.net",
        "deckstats.net",
        "www.ligamagic.com.br",
        "ligamagic.com.br",
        "json.edhrec.com",
    }
)


def init_db(db_path: str | None = None) -> sqlite3.Connection:
    global SECRET, ARCHIDEKT_KEY_SECRET
    target = db_path or DB_PATH
    if target != ":memory:":
        os.makedirs(os.path.dirname(target) or ".", exist_ok=True)
    if os.environ.get("SYNC_SECRET", "").strip() in INSECURE_PLACEHOLDER_SECRETS:
        SECRET = resolve_sync_secret(target)
    if os.environ.get("ARCHIDEKT_KEY_SECRET", "").strip() in INSECURE_PLACEHOLDER_SECRETS:
        ARCHIDEKT_KEY_SECRET = resolve_archidekt_secret(target)
    conn = sqlite3.connect(target, check_same_thread=False)
    conn.execute("PRAGMA foreign_keys = ON")
    conn.execute("PRAGMA busy_timeout = 5000")
    if target != ":memory:":
        conn.execute("PRAGMA journal_mode = WAL")
        conn.execute("PRAGMA synchronous = NORMAL")
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS users (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            username TEXT NOT NULL UNIQUE COLLATE NOCASE,
            password_hash TEXT NOT NULL,
            salt TEXT NOT NULL,
            created_at INTEGER NOT NULL,
            must_change_password INTEGER NOT NULL DEFAULT 0,
            token_version INTEGER NOT NULL DEFAULT 1,
            email TEXT,
            email_verified INTEGER NOT NULL DEFAULT 0
        )
        """
    )
    user_cols = {
        row[1] for row in conn.execute("PRAGMA table_info(users)").fetchall()
    }
    if "must_change_password" not in user_cols:
        conn.execute(
            "ALTER TABLE users ADD COLUMN must_change_password INTEGER NOT NULL DEFAULT 0"
        )
    if "token_version" not in user_cols:
        conn.execute(
            "ALTER TABLE users ADD COLUMN token_version INTEGER NOT NULL DEFAULT 1"
        )
    if "email" not in user_cols:
        conn.execute("ALTER TABLE users ADD COLUMN email TEXT")
    if "email_verified" not in user_cols:
        conn.execute(
            "ALTER TABLE users ADD COLUMN email_verified INTEGER NOT NULL DEFAULT 0"
        )
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS email_codes (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
            purpose TEXT NOT NULL,
            target_email TEXT NOT NULL,
            code_hash TEXT NOT NULL,
            expires_at INTEGER NOT NULL,
            used_at INTEGER,
            created_at INTEGER NOT NULL
        )
        """
    )
    conn.execute(
        "CREATE INDEX IF NOT EXISTS idx_email_codes_user_purpose ON email_codes(user_id, purpose)"
    )
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS refresh_tokens (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            token_hash TEXT NOT NULL UNIQUE,
            user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
            username TEXT NOT NULL,
            device TEXT NOT NULL DEFAULT '',
            created_at INTEGER NOT NULL,
            expires_at INTEGER NOT NULL,
            revoked INTEGER NOT NULL DEFAULT 0
        )
        """
    )
    conn.execute(
        "CREATE INDEX IF NOT EXISTS idx_refresh_tokens_user_id ON refresh_tokens(user_id)"
    )
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS deck_snapshots (
            user_id INTEGER PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
            body TEXT NOT NULL,
            updated_at INTEGER NOT NULL
        )
        """
    )
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS history_snapshots (
            user_id INTEGER PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
            body TEXT NOT NULL,
            updated_at INTEGER NOT NULL
        )
        """
    )
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS collection_snapshots (
            user_id INTEGER PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
            body TEXT NOT NULL,
            updated_at INTEGER NOT NULL
        )
        """
    )
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS shared_decks (
            code TEXT PRIMARY KEY,
            owner_user_id INTEGER REFERENCES users(id) ON DELETE SET NULL,
            owner_username TEXT NOT NULL,
            deck_name TEXT NOT NULL,
            format TEXT NOT NULL,
            body TEXT NOT NULL,
            created_at INTEGER NOT NULL
        )
        """
    )
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS match_rooms (
            code TEXT PRIMARY KEY,
            state_json TEXT NOT NULL,
            version INTEGER NOT NULL DEFAULT 1,
            updated_by TEXT,
            updated_at INTEGER NOT NULL,
            room_token_hash TEXT
        )
        """
    )
    room_cols = {
        row[1] for row in conn.execute("PRAGMA table_info(match_rooms)").fetchall()
    }
    if "room_token_hash" not in room_cols:
        conn.execute("ALTER TABLE match_rooms ADD COLUMN room_token_hash TEXT")
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS trade_binders (
            user_id INTEGER PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
            username TEXT NOT NULL,
            share_code TEXT NOT NULL UNIQUE,
            display_name TEXT NOT NULL,
            bio TEXT NOT NULL DEFAULT '',
            have_json TEXT NOT NULL DEFAULT '[]',
            want_json TEXT NOT NULL DEFAULT '[]',
            updated_at INTEGER NOT NULL
        )
        """
    )
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS trade_interests (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            owner_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
            share_code TEXT NOT NULL,
            list_type TEXT NOT NULL,
            item_id TEXT NOT NULL,
            card_snapshot_json TEXT NOT NULL,
            quantity INTEGER NOT NULL DEFAULT 1,
            requester_name TEXT NOT NULL,
            requester_username TEXT,
            contact TEXT NOT NULL DEFAULT '',
            message TEXT NOT NULL DEFAULT '',
            status TEXT NOT NULL DEFAULT 'pending',
            created_at INTEGER NOT NULL,
            resolved_at INTEGER
        )
        """
    )
    conn.execute(
        """
        CREATE INDEX IF NOT EXISTS idx_trade_interests_owner_status
        ON trade_interests (owner_user_id, status, created_at DESC)
        """
    )
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS user_integrations (
            user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
            provider TEXT NOT NULL,
            archidekt_username TEXT,
            encrypted_token TEXT NOT NULL,
            updated_at INTEGER NOT NULL,
            PRIMARY KEY (user_id, provider)
        )
        """
    )
    conn.commit()
    return conn


def generate_short_code() -> str:
    alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
    return "".join(secrets.choice(alphabet) for _ in range(6))


def _parse_nonneg_float(raw: object) -> float | None:
    if (
        isinstance(raw, (int, float))
        and not isinstance(raw, bool)
        and math.isfinite(float(raw))
        and float(raw) >= 0
    ):
        return float(raw)
    return None


def _canonical_card_name(name: str) -> str:
    return re.sub(r"[^a-z0-9]", "", name.lower().split("//")[0].strip()) or name.strip().lower()


def _sanitize_trade_items(raw: object) -> list[dict]:
    if not isinstance(raw, list):
        return []
    cleaned: list[dict] = []
    for entry in raw:
        if not isinstance(entry, dict):
            continue
        name = str(entry.get("name", "")).strip()
        if not name:
            continue
        item_id = str(entry.get("id", "")).strip() or secrets.token_hex(8)
        qty_raw = entry.get("quantity", 1)
        qty = int(qty_raw) if isinstance(qty_raw, (int, float)) and int(qty_raw) > 0 else 1
        unit_usd = _parse_nonneg_float(entry.get("unit_price_usd"))
        baseline_usd = _parse_nonneg_float(entry.get("baseline_price_usd"))
        if baseline_usd is None and unit_usd is not None:
            baseline_usd = unit_usd
        col_id_raw = entry.get("collection_card_id")
        col_id = (
            int(col_id_raw)
            if isinstance(col_id_raw, (int, float))
            and not isinstance(col_id_raw, bool)
            and int(col_id_raw) > 0
            else None
        )
        cleaned.append(
            {
                "id": item_id,
                "collection_card_id": col_id,
                "scryfall_id": str(entry.get("scryfall_id", "")).strip().lower(),
                "name": name,
                "set_code": str(entry.get("set_code", "")).strip().lower(),
                "set_name": str(entry.get("set_name", "")).strip(),
                "collector_number": str(entry.get("collector_number", "")).strip(),
                "language": str(entry.get("language", "en")).strip().lower() or "en",
                "finish": str(entry.get("finish", "nonfoil")).strip().lower() or "nonfoil",
                "condition": str(entry.get("condition", "unspecified")).strip().lower()
                or "unspecified",
                "quantity": qty,
                "unit_price_usd": unit_usd,
                "baseline_price_usd": baseline_usd,
                "image_uri": str(entry.get("image_uri") or "").strip() or None,
                "note": str(entry.get("note", "")).strip()[:280],
            }
        )
    return cleaned


def _ensure_trade_binder_locked(user_id: int, username: str) -> tuple:
    row = DB.execute(
        """
        SELECT user_id, username, share_code, display_name, bio, have_json, want_json, updated_at
        FROM trade_binders
        WHERE user_id = ?
        """,
        (user_id,),
    ).fetchone()
    if row:
        return row
    now = int(time.time())
    for _ in range(15):
        code = generate_short_code()
        try:
            DB.execute(
                """
                INSERT INTO trade_binders (
                    user_id, username, share_code, display_name, bio, have_json, want_json, updated_at
                ) VALUES (?, ?, ?, ?, '', '[]', '[]', ?)
                """,
                (user_id, username, code, username, now),
            )
            DB.commit()
            return (user_id, username, code, username, "", "[]", "[]", now)
        except sqlite3.IntegrityError:
            continue
    raise RuntimeError("Não foi possível gerar código de troca.")


def _count_pending_interests_locked(user_id: int) -> int:
    row = DB.execute(
        "SELECT COUNT(*) FROM trade_interests WHERE owner_user_id = ? AND status = 'pending'",
        (user_id,),
    ).fetchone()
    return int(row[0]) if row else 0


def _serialize_trade_binder(row: tuple, *, pending_count: int | None = None) -> dict:
    payload = {
        "owner_username": row[1],
        "share_code": row[2],
        "display_name": row[3] or row[1],
        "bio": row[4] or "",
        "have": json.loads(row[5] or "[]"),
        "want": json.loads(row[6] or "[]"),
        "updated_at": row[7],
    }
    if pending_count is not None:
        payload["pending_count"] = pending_count
    return payload


def _serialize_trade_interest(row: tuple) -> dict:
    try:
        card = json.loads(row[5] or "{}")
    except Exception:
        card = {}
    return {
        "id": row[0],
        "share_code": row[2],
        "list_type": row[3],
        "item_id": row[4],
        "card": card,
        "quantity": row[6],
        "requester_name": row[7],
        "requester_username": row[8],
        "contact": row[9] or "",
        "message": row[10] or "",
        "status": row[11],
        "created_at": row[12],
        "resolved_at": row[13],
    }


def _is_safe_http_url(raw: object) -> bool:
    if not isinstance(raw, str):
        return False
    lowered = raw.strip().lower()
    return lowered.startswith("https://") or lowered.startswith("http://")


def _top_valued_trade_items(items: list[dict], limit: int = 4) -> list[dict]:
    return sorted(
        items,
        key=lambda it: float(it["unit_price_usd"])
        if isinstance(it.get("unit_price_usd"), (int, float))
        and not isinstance(it.get("unit_price_usd"), bool)
        else -1.0,
        reverse=True,
    )[:limit]


def _render_og_redirect_html(
    *,
    title: str,
    description: str,
    image_url: str | None,
    target_url: str,
) -> str:
    esc_title = html.escape(title, quote=True)
    esc_desc = html.escape(description, quote=True)
    esc_url = html.escape(target_url, quote=True)
    js_url = json.dumps(target_url).replace("</", "<\\/")
    image_tag = (
        f'\n  <meta property="og:image" content="{html.escape(image_url, quote=True)}">'
        if image_url
        else ""
    )
    return (
        "<!DOCTYPE html>\n"
        '<html lang="pt-BR">\n'
        "<head>\n"
        '  <meta charset="utf-8">\n'
        '  <meta name="viewport" content="width=device-width, initial-scale=1">\n'
        f"  <title>{esc_title}</title>\n"
        '  <meta property="og:site_name" content="MTG Vault">\n'
        '  <meta property="og:type" content="website">\n'
        f'  <meta property="og:title" content="{esc_title}">\n'
        f'  <meta property="og:description" content="{esc_desc}">{image_tag}\n'
        f'  <meta property="og:url" content="{esc_url}">\n'
        '  <meta name="twitter:card" content="summary_large_image">\n'
        f'  <meta name="twitter:title" content="{esc_title}">\n'
        f'  <meta name="twitter:description" content="{esc_desc}">\n'
        f'  <meta http-equiv="refresh" content="0;url={esc_url}">\n'
        "</head>\n"
        '<body style="background:#0B121B;color:#F8F3E8;font-family:system-ui,sans-serif;padding:24px;text-align:center;">\n'
        f"  <h1>{esc_title}</h1>\n"
        f"  <p>{esc_desc}</p>\n"
        f'  <p><a href="{esc_url}" style="color:#E0B45C;">Abrir no MTG Vault</a></p>\n'
        f"  <script>window.location.replace({js_url});</script>\n"
        "</body>\n"
        "</html>\n"
    )


def _render_og_not_found_html(title: str, message: str) -> str:
    esc_title = html.escape(title, quote=True)
    esc_msg = html.escape(message, quote=True)
    esc_home = html.escape(PUBLIC_WEB_APP_URL, quote=True)
    return (
        "<!DOCTYPE html>\n"
        '<html lang="pt-BR">\n'
        "<head>\n"
        '  <meta charset="utf-8">\n'
        '  <meta name="viewport" content="width=device-width, initial-scale=1">\n'
        f"  <title>{esc_title} | MTG Vault</title>\n"
        "</head>\n"
        '<body style="background:#0B121B;color:#F8F3E8;font-family:system-ui,sans-serif;padding:24px;text-align:center;">\n'
        f"  <h1>{esc_title}</h1>\n"
        f"  <p>{esc_msg}</p>\n"
        f'  <p><a href="{esc_home}" style="color:#E0B45C;">Ir para o MTG Vault</a></p>\n'
        "</body>\n"
        "</html>\n"
    )


DB: sqlite3.Connection | None = None
DB_LOCK = threading.Lock()


class _RoomChannel:
    def __init__(self) -> None:
        self.cond = threading.Condition()
        self.subscribers: dict[int, deque[tuple[int, str]]] = {}


class RoomEventHub:
    """Thread-safe pub/sub hub for live match room SSE streams."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._rooms: dict[str, _RoomChannel] = {}

    def subscribe(self, code: str, queue: deque[tuple[int, str]]) -> _RoomChannel:
        with self._lock:
            channel = self._rooms.get(code)
            if channel is None:
                channel = _RoomChannel()
                self._rooms[code] = channel
            with channel.cond:
                channel.subscribers[id(queue)] = queue
            return channel

    def unsubscribe(self, code: str, queue: deque[tuple[int, str]]) -> None:
        with self._lock:
            channel = self._rooms.get(code)
            if channel is None:
                return
            with channel.cond:
                channel.subscribers.pop(id(queue), None)
                empty = len(channel.subscribers) == 0
            if empty:
                self._rooms.pop(code, None)

    def publish(self, code: str, version: int, snapshot: dict) -> None:
        with self._lock:
            channel = self._rooms.get(code)
        if channel is None:
            return
        serialized = json.dumps(snapshot)
        with channel.cond:
            for q in channel.subscribers.values():
                q.append((version, serialized))
            channel.cond.notify_all()


ROOM_HUB = RoomEventHub()


class SlidingWindowRateLimiter:
    """Rate limiter leve em memória com janela deslizante por (bucket, client_ip)."""

    def __init__(self, window_seconds: float = 60.0) -> None:
        self._window = float(window_seconds)
        self._lock = threading.Lock()
        self._hits: dict[tuple[str, str], deque[float]] = {}

    def reset(self) -> None:
        with self._lock:
            self._hits.clear()

    def allow(self, bucket: str, key: str, limit: int) -> bool:
        if limit <= 0:
            return True
        now = time.monotonic()
        cutoff = now - self._window
        composite = (bucket, key)
        with self._lock:
            q = self._hits.get(composite)
            if q is None:
                q = deque()
                self._hits[composite] = q
            while q and q[0] <= cutoff:
                q.popleft()
            if len(q) >= limit:
                return False
            q.append(now)
            return True


RATE_LIMITER = SlidingWindowRateLimiter()


class LoginBackoffTracker:
    """Rastreia falhas consecutivas de login por usuário com backoff exponencial."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._state: dict[str, tuple[int, float]] = {}

    def reset(self) -> None:
        with self._lock:
            self._state.clear()

    def reset_user(self, username: str) -> None:
        key = username.strip().lower()
        if not key:
            return
        with self._lock:
            self._state.pop(key, None)

    def check_locked(self, username: str) -> int:
        key = username.strip().lower()
        if not key:
            return 0
        now = time.monotonic()
        with self._lock:
            entry = self._state.get(key)
            if not entry:
                return 0
            _, locked_until = entry
            if locked_until > now:
                return max(1, math.ceil(locked_until - now))
            return 0

    def record_failure(
        self,
        username: str,
        *,
        max_failures: int | None = None,
        base_seconds: float | None = None,
        max_seconds: float | None = None,
    ) -> int:
        key = username.strip().lower()
        if not key:
            return 0
        limit = LOGIN_MAX_FAILURES if max_failures is None else int(max_failures)
        base = LOGIN_LOCKOUT_BASE_SECONDS if base_seconds is None else float(base_seconds)
        cap = LOGIN_LOCKOUT_MAX_SECONDS if max_seconds is None else float(max_seconds)
        now = time.monotonic()
        with self._lock:
            failures, _ = self._state.get(key, (0, 0.0))
            failures += 1
            locked_until = 0.0
            if limit > 0 and failures >= limit:
                exponent = failures - limit
                duration = min(cap, base * (2 ** exponent))
                locked_until = now + max(0.0, duration)
            self._state[key] = (failures, locked_until)
            return failures


LOGIN_BACKOFF = LoginBackoffTracker()


def perform_db_backup(
    conn: sqlite3.Connection,
    db_path: str,
    *,
    keep: int = 7,
) -> str | None:
    """Cria backup consistente via SQLite Backup API e aplica retenção rotativa."""
    if not db_path or db_path == ":memory:":
        return None
    db_dir = os.path.dirname(os.path.abspath(db_path)) or "."
    backup_dir = os.path.join(db_dir, "backups")
    os.makedirs(backup_dir, exist_ok=True)
    stamp = datetime.now(timezone.utc).strftime("%Y%m%d")
    backup_path = os.path.join(backup_dir, f"mtg_sync_{stamp}.db")
    tmp_path = f"{backup_path}.tmp.{os.getpid()}.{threading.get_ident()}"
    dest_conn = sqlite3.connect(tmp_path)
    try:
        conn.backup(dest_conn)
    except Exception:
        dest_conn.close()
        if os.path.exists(tmp_path):
            try:
                os.remove(tmp_path)
            except OSError:
                pass
        raise
    dest_conn.close()
    os.replace(tmp_path, backup_path)

    retention = max(0, int(keep))
    candidates: list[tuple[str, float, str]] = []
    for entry in os.listdir(backup_dir):
        if entry.startswith("mtg_sync_") and entry.endswith(".db"):
            full_path = os.path.join(backup_dir, entry)
            if os.path.isfile(full_path):
                candidates.append((entry, os.path.getmtime(full_path), full_path))
    candidates.sort(key=lambda item: (item[0], item[1]), reverse=True)
    for _, _, old_path in candidates[retention:]:
        try:
            os.remove(old_path)
        except OSError:
            pass
    return backup_path


def _start_backup_scheduler(interval_seconds: int = 6 * 3600) -> threading.Thread:
    """Inicia thread daemon para backup inicial (se ausente) e rotativo periódico."""
    _BACKUP_STOP_EVENT.clear()

    def _worker() -> None:
        if DB is not None and DB_PATH and DB_PATH != ":memory:":
            try:
                db_dir = os.path.dirname(os.path.abspath(DB_PATH)) or "."
                stamp = datetime.now(timezone.utc).strftime("%Y%m%d")
                today_path = os.path.join(db_dir, "backups", f"mtg_sync_{stamp}.db")
                if not os.path.exists(today_path):
                    with DB_LOCK:
                        if DB is not None:
                            perform_db_backup(DB, DB_PATH, keep=7)
            except Exception as err:
                print(f"[BACKUP WARNING] Falha no backup inicial: {err}", file=sys.stderr)
        while not _BACKUP_STOP_EVENT.wait(interval_seconds):
            if DB is None or not DB_PATH or DB_PATH == ":memory:":
                continue
            try:
                with DB_LOCK:
                    if DB is not None:
                        perform_db_backup(DB, DB_PATH, keep=7)
            except Exception as err:
                print(f"[BACKUP WARNING] Falha no backup periódico: {err}", file=sys.stderr)

    thread = threading.Thread(target=_worker, name="mtg-sync-backup", daemon=True)
    thread.start()
    return thread


class SyncHTTPServer(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True

    def __init__(
        self,
        server_address: tuple[str, int],
        RequestHandlerClass: type[BaseHTTPRequestHandler],
        bind_and_activate: bool = True,
    ) -> None:
        self.rate_limiter = SlidingWindowRateLimiter()
        self.login_backoff = LoginBackoffTracker()
        super().__init__(
            server_address,
            RequestHandlerClass,
            bind_and_activate=bind_and_activate,
        )


class RoomConflictError(Exception):
    """Raised when a room seat claim conflicts with an already-occupied seat."""


def _coerce_ts(raw: object) -> int:
    if isinstance(raw, (int, float)) and not isinstance(raw, bool):
        return int(raw)
    if isinstance(raw, str):
        try:
            return int(raw.strip())
        except ValueError:
            return 0
    return 0


def _normalize_timestamp_map(
    raw: object,
    *,
    lowercase_keys: bool = False,
) -> dict[str, int]:
    if not isinstance(raw, dict):
        return {}
    out: dict[str, int] = {}
    for raw_key, raw_val in raw.items():
        key = str(raw_key).strip()
        if lowercase_keys:
            key = key.lower()
        if not key:
            continue
        if isinstance(raw_val, (int, float)) and not isinstance(raw_val, bool):
            ts = int(raw_val)
            if ts > 0:
                out[key] = ts
    return out


def _merge_timestamp_map(
    base: dict[str, int],
    incoming: dict[str, int],
    *,
    take_min: bool = False,
) -> dict[str, int]:
    merged = dict(base)
    for key, ts in incoming.items():
        prev = merged.get(key)
        if prev is None:
            merged[key] = ts
        elif take_min:
            if ts < prev:
                merged[key] = ts
        elif ts > prev:
            merged[key] = ts
    return merged


def _collection_card_natural_key(card: dict) -> str:
    col = (
        str(card.get("collection_name") or "Minha coleção").strip().lower()
        or "minha coleção"
    )
    sid = str(card.get("scryfall_id") or "").strip().lower()
    lang = str(card.get("language") or "en").strip().lower() or "en"
    fin = str(card.get("finish") or "nonfoil").strip().lower() or "nonfoil"
    cond = (
        str(card.get("condition") or "unspecified").strip().lower()
        or "unspecified"
    )
    return f"{col}|{sid}|{lang}|{fin}|{cond}"


def _collection_card_updated_at(card: dict) -> int:
    raw = card.get("updated_at")
    if not raw:
        raw = card.get("date_added")
    return _coerce_ts(raw)


def _card_survives_tombstones(card: dict, deleted_map: dict[str, int]) -> bool:
    tombstone = deleted_map.get(_collection_card_natural_key(card))
    if tombstone is None:
        return True
    return _collection_card_updated_at(card) > tombstone


def _merge_collections(
    existing: list,
    incoming: list,
    deleted_collections: dict[str, int] | None = None,
) -> list[dict]:
    merged: dict[str, dict] = {}
    deleted = deleted_collections or {}
    for source in (existing, incoming):
        for col in source:
            if not isinstance(col, dict):
                continue
            name = str(col.get("name", "")).strip()
            if not name:
                continue
            key = name.lower()
            tomb = deleted.get(key)
            if tomb is not None and _coerce_ts(col.get("updated_at")) <= tomb:
                continue
            prev = merged.get(key)
            if prev is None or _coerce_ts(col.get("updated_at")) >= _coerce_ts(
                prev.get("updated_at")
            ):
                merged[key] = col
    return list(merged.values())


def _merge_collection_cards_lww(
    existing_cards: list,
    incoming_cards: list,
    deleted_cards: dict[str, int],
) -> list[dict]:
    merged: dict[str, dict] = {}
    for ex in existing_cards:
        if not isinstance(ex, dict) or not _card_survives_tombstones(ex, deleted_cards):
            continue
        key = _collection_card_natural_key(ex)
        prev = merged.get(key)
        if prev is None or _collection_card_updated_at(ex) >= _collection_card_updated_at(prev):
            merged[key] = ex
    for inc in incoming_cards:
        if not isinstance(inc, dict) or not _card_survives_tombstones(inc, deleted_cards):
            continue
        key = _collection_card_natural_key(inc)
        prev = merged.get(key)
        if prev is None or _collection_card_updated_at(inc) >= _collection_card_updated_at(prev):
            merged[key] = inc
    return list(merged.values())


def _deck_key(deck: dict) -> str:
    return str(deck.get("name", "")).strip().lower()


def _deck_updated_at(deck: dict) -> int:
    return _coerce_ts(deck.get("updated_at"))


def _deck_survives_tombstones(deck: dict, deleted_decks: dict[str, int]) -> bool:
    key = _deck_key(deck)
    if not key:
        return False
    tomb = deleted_decks.get(key)
    if tomb is None:
        return True
    return _deck_updated_at(deck) > tomb


def _merge_decks_lww(
    existing_decks: list,
    incoming_decks: list,
    deleted_decks: dict[str, int],
) -> list[dict]:
    merged: dict[str, dict] = {}
    for ex in existing_decks:
        if not isinstance(ex, dict) or not _deck_survives_tombstones(ex, deleted_decks):
            continue
        key = _deck_key(ex)
        prev = merged.get(key)
        if prev is None or _deck_updated_at(ex) >= _deck_updated_at(prev):
            merged[key] = ex
    for inc in incoming_decks:
        if not isinstance(inc, dict) or not _deck_survives_tombstones(inc, deleted_decks):
            continue
        key = _deck_key(inc)
        prev = merged.get(key)
        if prev is None or _deck_updated_at(inc) >= _deck_updated_at(prev):
            merged[key] = inc
    return list(merged.values())


def _match_key(match: dict) -> str:
    played_at = match.get("played_at")
    if played_at is not None and str(played_at).strip():
        return str(played_at).strip()
    mid = match.get("id")
    return str(mid).strip() if mid is not None else ""


def _match_updated_at(match: dict) -> int:
    raw = match.get("updated_at")
    if not raw:
        raw = match.get("played_at")
    return _coerce_ts(raw)


def _match_survives_tombstones(match: dict, deleted_matches: dict[str, int]) -> bool:
    key = _match_key(match)
    if not key:
        return False
    tomb = deleted_matches.get(key)
    if tomb is None:
        return True
    return _match_updated_at(match) > tomb


def _merge_matches_lww(
    existing_matches: list,
    incoming_matches: list,
    deleted_matches: dict[str, int],
) -> list[dict]:
    merged: dict[str, dict] = {}
    for ex in existing_matches:
        if not isinstance(ex, dict) or not _match_survives_tombstones(ex, deleted_matches):
            continue
        key = _match_key(ex)
        prev = merged.get(key)
        if prev is None or _match_updated_at(ex) >= _match_updated_at(prev):
            merged[key] = ex
    for inc in incoming_matches:
        if not isinstance(inc, dict) or not _match_survives_tombstones(inc, deleted_matches):
            continue
        key = _match_key(inc)
        prev = merged.get(key)
        if prev is None or _match_updated_at(inc) >= _match_updated_at(prev):
            merged[key] = inc
    return list(merged.values())


def _revision_key(rev: dict) -> str:
    deck_name = str(rev.get("deck_name") or "").strip().lower()
    marker = str(
        rev.get("deck_hash") or rev.get("hash") or rev.get("created_at") or ""
    ).strip()
    if deck_name or marker:
        return f"{deck_name}|{marker}"
    return json.dumps(rev, sort_keys=True)


def _merge_revisions(existing_revs: list, incoming_revs: list) -> list[dict]:
    merged: dict[str, dict] = {}
    for source in (existing_revs, incoming_revs):
        for rev in source:
            if not isinstance(rev, dict):
                continue
            merged[_revision_key(rev)] = rev
    return list(merged.values())


def _deck_event_key(event: dict) -> str:
    event_id = str(event.get("event_id") or "").strip()
    if event_id:
        return event_id
    return json.dumps(event, sort_keys=True)


def _merge_deck_events(existing_events: list, incoming_events: list) -> list[dict]:
    merged: dict[str, dict] = {}
    for source in (existing_events, incoming_events):
        for event in source:
            if not isinstance(event, dict):
                continue
            key = _deck_event_key(event)
            if key not in merged:
                merged[key] = event
    events = list(merged.values())
    events.sort(
        key=lambda ev: (
            _coerce_ts(ev.get("timestamp_ms")),
            _deck_event_key(ev),
        )
    )
    return events


def _parse_snapshot_body(raw_body: str | None) -> dict:
    if not raw_body:
        return {}
    try:
        parsed = json.loads(raw_body)
        return parsed if isinstance(parsed, dict) else {}
    except Exception:
        return {}


def _is_int(value: object) -> bool:
    return isinstance(value, int) and not isinstance(value, bool)


def _apply_damage_or_pool_deltas(
    target: dict,
    field: str,
    deltas: object,
    *,
    clamp_zero: bool = True,
) -> None:
    if not isinstance(deltas, dict):
        raise ValueError(f"Campo '{field}' deve ser um objeto.")
    current = target.get(field)
    if not isinstance(current, dict):
        current = {}
        target[field] = current
    for raw_key, raw_delta in deltas.items():
        if not _is_int(raw_delta):
            raise ValueError(f"Delta inválido em '{field}.{raw_key}'.")
        key = str(raw_key)
        base = current.get(key, 0)
        base_int = base if _is_int(base) else 0
        updated = base_int + raw_delta
        current[key] = max(0, updated) if clamp_zero else updated


def _apply_damage_or_pool_map(
    target: dict,
    field: str,
    values: object,
    *,
    clamp_zero: bool = True,
) -> None:
    if not isinstance(values, dict):
        raise ValueError(f"Campo '{field}' deve ser um objeto.")
    current = target.get(field)
    if not isinstance(current, dict):
        current = {}
        target[field] = current
    for raw_key, raw_val in values.items():
        if not _is_int(raw_val):
            raise ValueError(f"Valor inválido em '{field}.{raw_key}'.")
        key = str(raw_key)
        current[key] = max(0, raw_val) if clamp_zero else raw_val


def _apply_player_patch(player: dict, p_patch: dict, starting_life: int) -> None:
    if not isinstance(p_patch, dict):
        raise ValueError("Patch do jogador deve ser um objeto.")

    if "name" in p_patch:
        name = str(p_patch["name"]).strip()
        if not name:
            raise ValueError("Nome do jogador não pode ser vazio.")
        player["name"] = name[:24]

    if "life_delta" in p_patch:
        delta = p_patch["life_delta"]
        if not _is_int(delta):
            raise ValueError("Campo 'life_delta' deve ser inteiro.")
        cur_life = player.get("life", starting_life)
        player["life"] = (cur_life if _is_int(cur_life) else starting_life) + delta
    elif "life" in p_patch:
        if not _is_int(p_patch["life"]):
            raise ValueError("Campo 'life' deve ser inteiro.")
        player["life"] = p_patch["life"]

    for field, delta_field in (
        ("poison", "poison_delta"),
        ("commander_tax", "commander_tax_delta"),
        ("energy", "energy_delta"),
    ):
        if delta_field in p_patch:
            delta = p_patch[delta_field]
            if not _is_int(delta):
                raise ValueError(f"Campo '{delta_field}' deve ser inteiro.")
            cur = player.get(field, 0)
            player[field] = max(0, (cur if _is_int(cur) else 0) + delta)
        elif field in p_patch:
            val = p_patch[field]
            if not _is_int(val):
                raise ValueError(f"Campo '{field}' deve ser inteiro.")
            player[field] = max(0, val)

    if "has_partner" in p_patch:
        if not isinstance(p_patch["has_partner"], bool):
            raise ValueError("Campo 'has_partner' deve ser booleano.")
        player["has_partner"] = p_patch["has_partner"]

    for opt_str_field in (
        "commander_name",
        "commander_image_uri",
        "commander_art_uri",
        "deck_name",
        "claimed_by",
    ):
        if opt_str_field in p_patch:
            raw_val = p_patch[opt_str_field]
            if raw_val is None or str(raw_val).strip() == "":
                player.pop(opt_str_field, None)
            else:
                val_str = str(raw_val).strip()
                if opt_str_field == "deck_name":
                    val_str = val_str[:80]
                player[opt_str_field] = val_str

    if "commander_damage" in p_patch:
        _apply_damage_or_pool_map(player, "commander_damage", p_patch["commander_damage"])
    if "commander_damage_delta" in p_patch:
        _apply_damage_or_pool_deltas(
            player, "commander_damage", p_patch["commander_damage_delta"]
        )

    if "partner_damage" in p_patch:
        _apply_damage_or_pool_map(player, "partner_damage", p_patch["partner_damage"])
    if "partner_damage_delta" in p_patch:
        _apply_damage_or_pool_deltas(
            player, "partner_damage", p_patch["partner_damage_delta"]
        )

    if "mana_pool" in p_patch:
        _apply_damage_or_pool_map(player, "mana_pool", p_patch["mana_pool"])
    if "mana_pool_delta" in p_patch:
        _apply_damage_or_pool_deltas(player, "mana_pool", p_patch["mana_pool_delta"])


def _apply_claim_seat(players: list, claim: object) -> None:
    if not isinstance(claim, dict):
        raise ValueError("Campo 'claim_seat' deve ser um objeto.")

    client_id = str(claim.get("client_id", "")).strip()
    if not client_id:
        raise ValueError("Campo 'claim_seat.client_id' obrigatório.")
    client_id = client_id[:64]

    raw_name = claim.get("name")
    display_name = (
        str(raw_name).strip()[:24] if raw_name is not None else ""
    )

    has_pref = (
        "preferred_index" in claim and claim["preferred_index"] is not None
    )
    pref: int | None = None
    if has_pref:
        raw_pref = claim["preferred_index"]
        if not _is_int(raw_pref) or raw_pref < 0 or raw_pref >= len(players):
            raise ValueError("Campo 'claim_seat.preferred_index' inválido.")
        pref = int(raw_pref)

    existing_idx: int | None = None
    for i, seat in enumerate(players):
        if (
            isinstance(seat, dict)
            and str(seat.get("claimed_by") or "").strip() == client_id
        ):
            existing_idx = i
            break

    target_idx: int | None = None
    if existing_idx is not None and (pref is None or pref == existing_idx):
        target_idx = existing_idx
    elif pref is not None:
        seat = players[pref]
        owner = (
            str(seat.get("claimed_by") or "").strip()
            if isinstance(seat, dict)
            else ""
        )
        if owner and owner != client_id:
            raise RoomConflictError("Esta vaga já está ocupada por outro jogador.")
        target_idx = pref
    else:
        for i, seat in enumerate(players):
            owner = (
                str(seat.get("claimed_by") or "").strip()
                if isinstance(seat, dict)
                else ""
            )
            if not owner:
                target_idx = i
                break
        if target_idx is None:
            raise RoomConflictError("Todas as vagas da sala já estão ocupadas.")

    for i, seat in enumerate(players):
        if (
            i != target_idx
            and isinstance(seat, dict)
            and str(seat.get("claimed_by") or "").strip() == client_id
        ):
            seat.pop("claimed_by", None)
            seat["name"] = f"Jogador {i + 1}"

    if not isinstance(players[target_idx], dict):
        players[target_idx] = {}
    target = players[target_idx]
    target["claimed_by"] = client_id
    if display_name:
        target["name"] = display_name
    elif not str(target.get("name") or "").strip():
        target["name"] = f"Jogador {target_idx + 1}"


def apply_room_patch(state: dict, patch: dict) -> dict:
    if not isinstance(state, dict):
        raise ValueError("Estado atual da sala inválido.")
    if not isinstance(patch, dict):
        raise ValueError("Payload de patch inválido.")

    next_state = copy.deepcopy(state)
    players = next_state.get("players")
    if not isinstance(players, list):
        raise ValueError("Lista de jogadores da sala inválida.")
    raw_start = next_state.get("starting_life", 40)
    starting_life = raw_start if _is_int(raw_start) else 40

    applied = False

    if "claim_seat" in patch:
        _apply_claim_seat(players, patch["claim_seat"])
        applied = True

    if "monarch_index" in patch:
        monarch = patch["monarch_index"]
        if monarch is not None:
            if not _is_int(monarch) or monarch < 0 or monarch >= len(players):
                raise ValueError("Campo 'monarch_index' fora do intervalo.")
        next_state["monarch_index"] = monarch
        applied = True

    if "starting_player" in patch:
        starting = patch["starting_player"]
        if starting is not None:
            if not _is_int(starting) or starting < 0 or starting >= len(players):
                raise ValueError("Campo 'starting_player' fora do intervalo.")
        next_state["starting_player"] = starting
        applied = True

    if "table_event" in patch:
        raw_event = patch["table_event"]
        if raw_event is None:
            next_state.pop("table_event", None)
        else:
            if not isinstance(raw_event, dict):
                raise ValueError("Campo 'table_event' deve ser um objeto.")
            seq = raw_event.get("seq")
            kind = str(raw_event.get("kind") or "").strip()
            label = str(raw_event.get("label") or "").strip()
            by = str(raw_event.get("by") or "").strip()
            if not _is_int(seq) or seq < 0 or not kind or not label:
                raise ValueError("Campo 'table_event' inválido.")
            event_obj: dict[str, object] = {
                "seq": seq,
                "kind": kind,
                "label": label[:120],
            }
            if by:
                event_obj["by"] = by[:24]
            next_state["table_event"] = event_obj
        applied = True

    if "sound_event" in patch:
        raw_event = patch["sound_event"]
        if raw_event is None:
            next_state.pop("sound_event", None)
        else:
            if not isinstance(raw_event, dict):
                raise ValueError("Campo 'sound_event' deve ser um objeto.")
            event_id = str(raw_event.get("id", "")).strip()
            seq = raw_event.get("seq")
            by = str(raw_event.get("by", "")).strip()
            if not event_id or not _is_int(seq) or seq < 0:
                raise ValueError("Campo 'sound_event' inválido.")
            event_obj: dict[str, object] = {"id": event_id, "seq": seq}
            if by:
                event_obj["by"] = by[:24]
            next_state["sound_event"] = event_obj
        applied = True

    if "reported_match" in patch:
        raw_match = patch["reported_match"]
        if raw_match is None:
            next_state.pop("reported_match", None)
        else:
            if not isinstance(raw_match, dict):
                raise ValueError("Campo 'reported_match' deve ser um objeto.")
            played_at = raw_match.get("played_at")
            if not _is_int(played_at) or played_at <= 0:
                raise ValueError("Campo 'reported_match.played_at' inválido.")
            next_state["reported_match"] = copy.deepcopy(raw_match)
        applied = True

    if "player_index" in patch or "player_patch" in patch:
        idx = patch.get("player_index")
        p_patch = patch.get("player_patch")
        if not _is_int(idx) or idx < 0 or idx >= len(players):
            raise ValueError("Campo 'player_index' inválido.")
        if not isinstance(p_patch, dict):
            raise ValueError("Campo 'player_patch' inválido.")
        if not isinstance(players[idx], dict):
            players[idx] = {}
        _apply_player_patch(players[idx], p_patch, starting_life)
        applied = True

    if "players" in patch:
        players_patch = patch["players"]
        if not isinstance(players_patch, dict):
            raise ValueError("Campo 'players' em PATCH deve mapear índice para patch.")
        for raw_idx, p_patch in players_patch.items():
            try:
                idx = int(raw_idx)
            except (TypeError, ValueError) as err:
                raise ValueError(f"Índice de jogador inválido: '{raw_idx}'.") from err
            if idx < 0 or idx >= len(players):
                raise ValueError(f"Índice de jogador fora do intervalo: {idx}.")
            if not isinstance(players[idx], dict):
                players[idx] = {}
            _apply_player_patch(players[idx], p_patch, starting_life)
            applied = True

    if not applied:
        raise ValueError("Nenhuma alteração parcial válida informada no PATCH.")

    return next_state


def validate_password_strength(password: str) -> str | None:
    if len(password) < MIN_PASSWORD_LENGTH:
        return f"A senha deve ter pelo menos {MIN_PASSWORD_LENGTH} caracteres."
    return None


_EMAIL_RE = re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s]+$")


class SmtpNotConfiguredError(RuntimeError):
    """Erro levantado quando o servidor SMTP não está configurado."""


def _normalize_email(raw: str) -> str:
    return raw.strip().lower()


def _is_valid_email(email: str) -> bool:
    return bool(email and len(email) <= 254 and _EMAIL_RE.match(email))


def _generate_email_code() -> str:
    return f"{secrets.randbelow(1_000_000):06d}"


def _hash_email_code(code: str) -> str:
    return hashlib.sha256(code.strip().encode("utf-8")).hexdigest()


def _smtp_config() -> dict:
    host = SMTP_HOST or os.environ.get("SMTP_HOST", "").strip()
    port_raw = os.environ.get("SMTP_PORT", "").strip()
    port = int(port_raw) if port_raw else SMTP_PORT
    user = SMTP_USER or os.environ.get("SMTP_USER", "").strip()
    password = SMTP_PASS or os.environ.get("SMTP_PASS", "")
    sender = (
        SMTP_FROM
        or os.environ.get("SMTP_FROM", "").strip()
        or user
        or "noreply@mtgvault.local"
    )
    tls_raw = os.environ.get("SMTP_USE_TLS", "").strip().lower()
    use_tls = SMTP_USE_TLS if not tls_raw else tls_raw != "false"
    return {
        "host": host,
        "port": port,
        "user": user,
        "password": password,
        "from": sender,
        "use_tls": use_tls,
    }


def _ensure_email_delivery_configured() -> None:
    if EMAIL_SENDER is not None:
        return
    if not _smtp_config()["host"]:
        raise SmtpNotConfiguredError(
            "Serviço de e-mail (SMTP) não configurado no servidor."
        )


def send_email(to_email: str, subject: str, body_text: str) -> None:
    """Envia um e-mail via hook de teste (EMAIL_SENDER) ou servidor SMTP configurado."""
    if EMAIL_SENDER is not None:
        EMAIL_SENDER(to_email, subject, body_text)
        return
    cfg = _smtp_config()
    if not cfg["host"]:
        raise SmtpNotConfiguredError(
            "Serviço de e-mail (SMTP) não configurado no servidor."
        )
    msg = EmailMessage()
    msg["Subject"] = subject
    msg["From"] = cfg["from"]
    msg["To"] = to_email
    msg.set_content(body_text)
    if cfg["port"] == 465 and cfg["use_tls"]:
        with smtplib.SMTP_SSL(cfg["host"], cfg["port"], timeout=15) as smtp:
            if cfg["user"] and cfg["password"]:
                smtp.login(cfg["user"], cfg["password"])
            smtp.send_message(msg)
    else:
        with smtplib.SMTP(cfg["host"], cfg["port"], timeout=15) as smtp:
            if cfg["use_tls"]:
                smtp.starttls()
            if cfg["user"] and cfg["password"]:
                smtp.login(cfg["user"], cfg["password"])
            smtp.send_message(msg)


def _hash_refresh_token(raw_token: str) -> str:
    return hashlib.sha256(raw_token.encode("utf-8")).hexdigest()


def _issue_refresh_token(
    db: sqlite3.Connection,
    user_id: int,
    username: str,
    *,
    device: str = "",
    ttl_seconds: int | None = None,
) -> str:
    """Gera e persiste (como hash SHA-256) um refresh token. Deve ser chamado sob DB_LOCK."""
    raw = secrets.token_urlsafe(32)
    token_hash = _hash_refresh_token(raw)
    now = int(time.time())
    ttl = REFRESH_TOKEN_TTL_SECONDS if ttl_seconds is None else int(ttl_seconds)
    db.execute(
        """
        INSERT INTO refresh_tokens (token_hash, user_id, username, device, created_at, expires_at, revoked)
        VALUES (?, ?, ?, ?, ?, ?, 0)
        """,
        (token_hash, user_id, username, device[:120], now, now + ttl),
    )
    return raw


def create_user(
    db: sqlite3.Connection,
    username: str,
    password: str,
    must_change_password: bool | None = None,
) -> int:
    clean = username.strip()
    if not clean or not password:
        raise ValueError("Usuário e senha obrigatórios.")
    pw_err = validate_password_strength(password)
    if pw_err:
        raise ValueError(pw_err)
    force_change = (
        (password == clean)
        if must_change_password is None
        else bool(must_change_password)
    )
    with DB_LOCK:
        exists = db.execute(
            "SELECT 1 FROM users WHERE username = ?",
            (clean,),
        ).fetchone()
        if exists:
            raise ValueError(f"Usuário '{clean}' já existe.")
        salt = secrets.token_hex(16)
        pw_hash = hash_password(password, salt)
        cur = db.execute(
            """
            INSERT INTO users (username, password_hash, salt, created_at, must_change_password)
            VALUES (?, ?, ?, ?, ?)
            """,
            (clean, pw_hash, salt, int(time.time()), 1 if force_change else 0),
        )
        db.commit()
        return int(cur.lastrowid)


def set_user_email(
    db: sqlite3.Connection,
    username: str,
    email: str,
    *,
    verified: bool = True,
) -> tuple[str, str]:
    clean_user = username.strip()
    clean_email = email.strip().lower()
    if not clean_user or not clean_email:
        raise ValueError("Usuário e e-mail obrigatórios.")
    if "@" not in clean_email or "." not in clean_email.split("@", 1)[-1]:
        raise ValueError("E-mail inválido.")
    with DB_LOCK:
        row = db.execute(
            "SELECT id, username FROM users WHERE username = ?",
            (clean_user,),
        ).fetchone()
        if not row:
            raise LookupError(f"Usuário '{clean_user}' não encontrado.")
        conflict = db.execute(
            "SELECT id FROM users WHERE LOWER(email) = ? AND COALESCE(email_verified, 0) = 1 AND id != ?",
            (clean_email, row[0]),
        ).fetchone()
        if conflict:
            raise ValueError("E-mail já está em uso por outra conta.")
        db.execute(
            "UPDATE users SET email = ?, email_verified = ? WHERE id = ?",
            (clean_email, 1 if verified else 0, row[0]),
        )
        db.commit()
    return str(row[1]), clean_email


def reset_password(
    db: sqlite3.Connection,
    username: str,
    password: str,
    must_change_password: bool = False,
) -> str:
    clean = username.strip()
    if not clean or not password:
        raise ValueError("Usuário e senha obrigatórios.")
    pw_err = validate_password_strength(password)
    if pw_err:
        raise ValueError(pw_err)
    with DB_LOCK:
        row = db.execute(
            "SELECT id, username FROM users WHERE username = ?",
            (clean,),
        ).fetchone()
        if not row:
            raise LookupError(f"Usuário '{clean}' não encontrado.")
        salt = secrets.token_hex(16)
        pw_hash = hash_password(password, salt)
        db.execute(
            """
            UPDATE users
            SET password_hash = ?,
                salt = ?,
                must_change_password = ?,
                token_version = COALESCE(token_version, 1) + 1
            WHERE id = ?
            """,
            (pw_hash, salt, 1 if must_change_password else 0, row[0]),
        )
        db.execute(
            "UPDATE refresh_tokens SET revoked = 1 WHERE user_id = ?",
            (row[0],),
        )
        db.commit()
        return str(row[1])


def list_users(db: sqlite3.Connection) -> list[tuple[int, str, int]]:
    with DB_LOCK:
        rows = db.execute(
            "SELECT id, username, created_at FROM users ORDER BY id ASC"
        ).fetchall()
    return [(int(r[0]), str(r[1]), int(r[2])) for r in rows]


def ensure_initial_user() -> None:
    if DB is None:
        return
    username = os.environ.get("INIT_USERNAME", "").strip()
    password = os.environ.get("INIT_PASSWORD", "")
    if not username or not password:
        return
    try:
        create_user(DB, username, password)
    except ValueError:
        pass


def hash_password(password: str, salt: str) -> str:
    return hashlib.pbkdf2_hmac(
        "sha256", password.encode("utf-8"), salt.encode("utf-8"), 120_000
    ).hex()


def make_token(
    user_id: int,
    username: str,
    *,
    token_version: int = 1,
    ttl_seconds: int | None = None,
) -> str:
    now = int(time.time())
    ttl = TOKEN_TTL_SECONDS if ttl_seconds is None else int(ttl_seconds)
    claims = {
        "uid": user_id,
        "sub": username,
        "iat": now,
        "exp": now + ttl,
        "tv": int(token_version),
    }
    payload = base64.urlsafe_b64encode(json.dumps(claims).encode()).decode()
    sig = hmac.new(
        SECRET.encode("utf-8"), payload.encode("utf-8"), hashlib.sha256
    ).hexdigest()
    return f"{payload}.{sig}"


def verify_token(token: str, db: sqlite3.Connection | None = None) -> dict | None:
    try:
        payload, sig = token.split(".", 1)
        expected = hmac.new(
            SECRET.encode("utf-8"), payload.encode("utf-8"), hashlib.sha256
        ).hexdigest()
        if not hmac.compare_digest(sig, expected):
            return None
        claims = json.loads(base64.urlsafe_b64decode(payload.encode()).decode())
        if not isinstance(claims, dict) or "uid" not in claims:
            return None
        if "exp" in claims and int(claims["exp"]) < int(time.time()):
            return None
        if db is not None:
            row = db.execute(
                "SELECT COALESCE(token_version, 1) FROM users WHERE id = ?",
                (claims["uid"],),
            ).fetchone()
            if not row:
                return None
            if int(claims.get("tv", 1)) != int(row[0]):
                return None
        return claims
    except Exception:
        return None


_OCR_LANG_CODES = frozenset(
    {"EN", "PT", "ES", "FR", "DE", "IT", "JA", "JP", "KO", "RU", "ZHS", "ZHT"}
)
_FOOTER_STOPWORDS = _OCR_LANG_CODES | frozenset(
    {"TM", "LLC", "INC", "USA", "WIZ", "NOT", "FOR", "SALE", "MTG", "THE", "AND"}
)


def _box_intersection_area(a: list[int], b: list[int]) -> float:
    ax, ay, aw, ah = a
    bx, by, bw, bh = b
    x1 = max(ax, bx)
    y1 = max(ay, by)
    x2 = min(ax + aw, bx + bw)
    y2 = min(ay + ah, by + bh)
    if x2 <= x1 or y2 <= y1:
        return 0.0
    return float((x2 - x1) * (y2 - y1))


def _box_iou(a: list[int], b: list[int]) -> float:
    inter = _box_intersection_area(a, b)
    if inter <= 0.0:
        return 0.0
    area_a = float(a[2] * a[3])
    area_b = float(b[2] * b[3])
    union = area_a + area_b - inter
    return inter / union if union > 0.0 else 0.0


def _deduplicate_card_candidates(candidates: list[dict]) -> list[dict]:
    if not candidates:
        return []
    ordered = sorted(candidates, key=lambda c: c["area"], reverse=True)
    # Remove near-identical contour duplicates (e.g. RETR_EXTERNAL + RETR_TREE overlap).
    unique: list[dict] = []
    for cand in ordered:
        box = cand["box"]
        cx = box[0] + box[2] * 0.5
        cy = box[1] + box[3] * 0.5
        duplicate = False
        for kept in unique:
            kbox = kept["box"]
            if _box_iou(box, kbox) >= 0.45:
                duplicate = True
                break
            kcx = kbox[0] + kbox[2] * 0.5
            kcy = kbox[1] + kbox[3] * 0.5
            dist = ((cx - kcx) ** 2 + (cy - kcy) ** 2) ** 0.5
            min_dim = min(max(box[2], box[3]), max(kbox[2], kbox[3]))
            area_ratio = min(cand["area"], kept["area"]) / max(cand["area"], kept["area"])
            if min_dim > 0 and dist < 0.25 * min_dim and area_ratio >= 0.60:
                duplicate = True
                break
        if not duplicate:
            unique.append(cand)

    # Drop multi-card outer clusters that enclose 2+ distinct smaller cards,
    # while keeping outer card frames that enclose only 1 inner art/text box.
    drop_indices: set[int] = set()
    for i, outer in enumerate(unique):
        obox = outer["box"]
        o_area = float(obox[2] * obox[3])
        contained: list[int] = []
        for j, inner in enumerate(unique):
            if i == j or j in drop_indices:
                continue
            ibox = inner["box"]
            i_area = float(ibox[2] * ibox[3])
            if i_area >= o_area * 0.85:
                continue
            inter = _box_intersection_area(obox, ibox)
            if i_area > 0 and (inter / i_area) >= 0.70:
                contained.append(j)
        if len(contained) >= 2:
            drop_indices.add(i)
        elif len(contained) == 1:
            drop_indices.add(contained[0])

    return [c for idx, c in enumerate(unique) if idx not in drop_indices]


def _sort_card_candidates_reading_order(candidates: list[dict]) -> list[dict]:
    if len(candidates) <= 1:
        return list(candidates)
    heights = sorted(c["box"][3] for c in candidates)
    med_h = float(heights[len(heights) // 2])
    band_tol = max(20.0, 0.45 * med_h)

    by_y = sorted(
        candidates,
        key=lambda c: (c["box"][1] + c["box"][3] * 0.5, c["box"][0]),
    )
    rows: list[list[dict]] = []
    row_anchors: list[float] = []
    for cand in by_y:
        cy = cand["box"][1] + cand["box"][3] * 0.5
        if not rows or abs(cy - row_anchors[-1]) > band_tol:
            rows.append([cand])
            row_anchors.append(cy)
        else:
            rows[-1].append(cand)
            row_anchors[-1] = sum(
                item["box"][1] + item["box"][3] * 0.5 for item in rows[-1]
            ) / len(rows[-1])

    sorted_cards: list[dict] = []
    for row in rows:
        row.sort(key=lambda c: c["box"][0] + c["box"][2] * 0.5)
        sorted_cards.extend(row)
    return sorted_cards


def _extract_card_crops_opencv_impl(
    img_path: str,
    work_dir: str,
    max_cards: int = 25,
) -> list[dict]:
    import cv2  # type: ignore
    import numpy as np  # type: ignore

    image = cv2.imread(img_path)
    if image is None or image.size == 0:
        return []

    orig_h, orig_w = image.shape[:2]
    max_dim = max(orig_h, orig_w)
    scale = 1.0
    if max_dim > 2200:
        scale = 2200.0 / float(max_dim)
        proc = cv2.resize(
            image,
            (max(1, int(round(orig_w * scale))), max(1, int(round(orig_h * scale)))),
            interpolation=cv2.INTER_AREA,
        )
    else:
        proc = image

    proc_h, proc_w = proc.shape[:2]
    img_area = float(proc_h * proc_w)
    if img_area <= 0:
        return []

    gray = cv2.cvtColor(proc, cv2.COLOR_BGR2GRAY)
    blur = cv2.GaussianBlur(gray, (5, 5), 0)
    canny = cv2.Canny(blur, 40, 140)
    adaptive = cv2.adaptiveThreshold(
        blur,
        255,
        cv2.ADAPTIVE_THRESH_GAUSSIAN_C,
        cv2.THRESH_BINARY_INV,
        15,
        4,
    )
    adaptive_edges = cv2.morphologyEx(
        adaptive,
        cv2.MORPH_GRADIENT,
        cv2.getStructuringElement(cv2.MORPH_RECT, (3, 3)),
    )
    combined = cv2.bitwise_or(canny, adaptive_edges)
    close_kernel = cv2.getStructuringElement(cv2.MORPH_RECT, (5, 5))
    closed = cv2.morphologyEx(combined, cv2.MORPH_CLOSE, close_kernel, iterations=2)
    dilated = cv2.dilate(
        closed,
        cv2.getStructuringElement(cv2.MORPH_RECT, (3, 3)),
        iterations=1,
    )

    contours_ext, _ = cv2.findContours(
        dilated, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE
    )
    contours_tree, _ = cv2.findContours(
        dilated, cv2.RETR_TREE, cv2.CHAIN_APPROX_SIMPLE
    )

    candidates: list[dict] = []
    for cnt in list(contours_ext) + list(contours_tree):
        area = float(cv2.contourArea(cnt))
        if area < 0.008 * img_area or area > 0.65 * img_area:
            continue
        rect = cv2.minAreaRect(cnt)
        (_, _), (rw, rh), _ = rect
        if rw <= 1.0 or rh <= 1.0 or min(rw, rh) < 36.0:
            continue
        solidity = area / float(rw * rh)
        if solidity < 0.60:
            continue
        aspect = min(rw, rh) / max(rw, rh)
        if aspect < 0.52 or aspect > 0.90:
            continue
        x, y, bw, bh = cv2.boundingRect(cnt)
        if bw <= 0 or bh <= 0:
            continue
        candidates.append(
            {
                "area": area,
                "box": [int(x), int(y), int(bw), int(bh)],
                "pts": cv2.boxPoints(rect),
            }
        )

    deduped = _deduplicate_card_candidates(candidates)
    ordered = _sort_card_candidates_reading_order(deduped)[:max_cards]
    if not ordered:
        return []

    os.makedirs(work_dir, exist_ok=True)
    clahe = cv2.createCLAHE(clipLimit=2.5, tileGridSize=(8, 8))
    inv_scale = 1.0 / scale
    results: list[dict] = []

    for idx, item in enumerate(ordered):
        pts = np.asarray(item["pts"], dtype="float32")
        s = pts.sum(axis=1)
        diff = np.diff(pts, axis=1).reshape(-1)
        tl = pts[int(np.argmin(s))]
        br = pts[int(np.argmax(s))]
        tr = pts[int(np.argmin(diff))]
        bl = pts[int(np.argmax(diff))]
        ordered_pts = np.array([tl, tr, br, bl], dtype="float32")

        w_est = 0.5 * (
            float(np.linalg.norm(tr - tl)) + float(np.linalg.norm(br - bl))
        )
        h_est = 0.5 * (
            float(np.linalg.norm(bl - tl)) + float(np.linalg.norm(br - tr))
        )
        if w_est < 5.0 or h_est < 5.0:
            continue

        if w_est > h_est:
            dst_pts = np.array(
                [[0, 0], [699, 0], [699, 499], [0, 499]], dtype="float32"
            )
            matrix = cv2.getPerspectiveTransform(ordered_pts, dst_pts)
            warped_raw = cv2.warpPerspective(proc, matrix, (700, 500))
            warped = cv2.rotate(warped_raw, cv2.ROTATE_90_CLOCKWISE)
        else:
            dst_pts = np.array(
                [[0, 0], [499, 0], [499, 699], [0, 699]], dtype="float32"
            )
            matrix = cv2.getPerspectiveTransform(ordered_pts, dst_pts)
            warped = cv2.warpPerspective(proc, matrix, (500, 700))

        # Top title banner crop: y: 3%..17%, x: 5%..86%, 2x upscale + CLAHE
        ty1, ty2 = int(700 * 0.03), int(700 * 0.17)
        tx1, tx2 = int(500 * 0.05), int(500 * 0.86)
        title_crop = warped[ty1:ty2, tx1:tx2]
        title_gray = cv2.cvtColor(title_crop, cv2.COLOR_BGR2GRAY)
        title_up = cv2.resize(
            title_gray, None, fx=2.0, fy=2.0, interpolation=cv2.INTER_CUBIC
        )
        title_norm = clahe.apply(title_up)
        title_path = os.path.join(work_dir, f"card_{idx}_title.png")
        cv2.imwrite(title_path, title_norm)

        # Bottom-left collector footer crop: y: 88%..98%, x: 4%..62%, 2x upscale
        fy1, fy2 = int(700 * 0.88), int(700 * 0.98)
        fx1, fx2 = int(500 * 0.04), int(500 * 0.62)
        footer_crop = warped[fy1:fy2, fx1:fx2]
        footer_gray = cv2.cvtColor(footer_crop, cv2.COLOR_BGR2GRAY)
        footer_up = cv2.resize(
            footer_gray, None, fx=2.0, fy=2.0, interpolation=cv2.INTER_CUBIC
        )
        if float(np.mean(footer_up)) < 110.0:
            footer_up = cv2.bitwise_not(footer_up)
        footer_norm = clahe.apply(footer_up)
        footer_path = os.path.join(work_dir, f"card_{idx}_footer.png")
        cv2.imwrite(footer_path, footer_norm)

        bx, by, bw, bh = item["box"]
        orig_box = [
            int(round(bx * inv_scale)),
            int(round(by * inv_scale)),
            max(1, int(round(bw * inv_scale))),
            max(1, int(round(bh * inv_scale))),
        ]
        results.append(
            {
                "title_path": title_path,
                "footer_path": footer_path,
                "box": orig_box,
            }
        )

    return results


def _detect_card_crops_with_opencv(
    img_path: str,
    work_dir: str,
    max_cards: int = 25,
) -> list[dict] | None:
    """Detecta e recorta títulos/rodapés de cartas usando cv2 local ou /usr/bin/python3."""
    try:
        import cv2  # noqa: F401
        import numpy  # noqa: F401

        return _extract_card_crops_opencv_impl(
            img_path, work_dir, max_cards=max_cards
        )
    except ImportError:
        pass

    candidate = shutil.which(OPENCV_PYTHON_BIN) or (
        OPENCV_PYTHON_BIN if os.path.exists(OPENCV_PYTHON_BIN) else None
    )
    if not candidate:
        return None
    if os.path.realpath(candidate) == os.path.realpath(sys.executable):
        return None

    try:
        proc = subprocess.run(
            [
                candidate,
                os.path.abspath(__file__),
                "--opencv-crop",
                img_path,
                work_dir,
                str(max_cards),
            ],
            capture_output=True,
            text=True,
            timeout=25,
        )
    except (OSError, subprocess.TimeoutExpired):
        return None

    if proc.returncode != 0:
        return None
    try:
        parsed = json.loads((proc.stdout or "").strip() or "[]")
        return parsed if isinstance(parsed, list) else None
    except Exception:
        return None


def _run_tesseract_ocr(
    image_path: str,
    *,
    psm: int = 6,
    timeout: int = 10,
) -> tuple[int, str, str]:
    proc = subprocess.run(
        ["tesseract", image_path, "stdout", "-l", "eng", "--psm", str(psm)],
        capture_output=True,
        text=True,
        timeout=timeout,
    )
    return proc.returncode, (proc.stdout or "").strip(), (proc.stderr or "").strip()


def _has_valid_card_letters(text: str) -> bool:
    return len(re.findall(r"[A-Za-zÀ-ÿ]", text)) >= 2


def _clean_card_title_ocr(raw_text: str) -> str:
    if not raw_text:
        return ""
    lines = [ln.strip() for ln in raw_text.splitlines() if ln.strip()]
    if not lines:
        return ""
    chosen = next((ln for ln in lines if _has_valid_card_letters(ln)), lines[0])
    cleaned = re.sub(r"\{[^}]*\}", "", chosen)
    cleaned = re.sub(r"\s+", " ", cleaned).strip()
    cleaned = cleaned.strip("|¦~•·©®™°[]<>\\/'\"‘’“”-_")
    while cleaned:
        updated = re.sub(
            r"\s+(?:\d{1,2}[WUBRGCX]{0,3}|[0-9]*[WUBRGC]{2,4}|[WUBRGC]|[@©®™*|+•·]+)$",
            "",
            cleaned,
        ).strip()
        if updated == cleaned:
            break
        cleaned = updated
    return cleaned.strip(" \t\r\n|¦~•·©®™°[]<>\\/'\"‘’“”-_")


def _parse_footer_ocr(raw_footer: str) -> tuple[str | None, str | None]:
    if not raw_footer:
        return None, None
    upper = raw_footer.upper()
    set_code: str | None = None
    collector_number: str | None = None

    m_pair = re.search(
        r"\b([A-Z0-9]{3,5})\s*[•·|—\- ]+(EN|PT|ES|FR|DE|IT|JA|JP|KO|RU|ZHS|ZHT)\b",
        upper,
    )
    if m_pair and not m_pair.group(1).isdigit() and m_pair.group(1) not in _FOOTER_STOPWORDS:
        set_code = m_pair.group(1)

    m_rarity = re.search(r"\b[CURML]\s+0*([1-9][0-9]{0,3})(?:\b|[A-Z])", upper)
    if m_rarity:
        collector_number = str(int(m_rarity.group(1)))
    else:
        m_frac = re.search(r"\b0*([1-9][0-9]{0,3})\s*/\s*[0-9]{1,4}\b", upper)
        if m_frac:
            collector_number = str(int(m_frac.group(1)))

    if set_code is None:
        m_after_num = re.search(
            r"\b(?:[CURML]\s+)?0*[1-9][0-9]{0,3}\s+([A-Z0-9]{3,5})\b", upper
        )
        if (
            m_after_num
            and not m_after_num.group(1).isdigit()
            and m_after_num.group(1) not in _FOOTER_STOPWORDS
        ):
            set_code = m_after_num.group(1)

    if set_code is None:
        for tok in re.findall(r"\b([A-Z0-9]{3,5})\b", upper):
            if tok.isdigit() or tok in _FOOTER_STOPWORDS:
                continue
            if not re.search(r"[A-Z]", tok):
                continue
            if re.search(r"[0-9]", tok) or len(tok) == 3:
                set_code = tok
                break

    if collector_number is None:
        for raw_num in re.findall(r"\b([0-9]{1,4})\b", upper):
            val = int(raw_num)
            if val < 1 or val > 9999:
                continue
            if not raw_num.startswith("0") and 1993 <= val <= 2039:
                continue
            collector_number = str(val)
            break

    return set_code, collector_number


def _parse_fallback_ocr_lines(raw_text: str) -> list[dict]:
    cards: list[dict] = []
    ignored_headers = {
        "commander",
        "comandante",
        "sideboard",
        "maybeboard",
        "mainboard",
        "deck",
    }
    for raw_line in raw_text.splitlines():
        line = raw_line.strip()
        if len(line) < 2 or line.startswith("//") or line.startswith("#"):
            continue
        if line.lower().rstrip(":") in ignored_headers:
            continue
        qty = 1
        rest = line
        m_qty = re.match(r"^(\d+)\s*[xX]?\s+(.+)$", line)
        if m_qty:
            qty = max(1, int(m_qty.group(1)))
            rest = m_qty.group(2).strip()
        set_code: str | None = None
        collector_number: str | None = None
        m_set = re.search(
            r"\s*\(([A-Za-z0-9]{2,8})\)(?:\s+([A-Za-z0-9-]+))?$", rest
        )
        if m_set:
            set_code = m_set.group(1).upper()
            collector_number = m_set.group(2)
            rest = rest[: m_set.start()].strip()
        name = _clean_card_title_ocr(rest)
        if not _has_valid_card_letters(name):
            continue
        cards.append(
            {
                "name": name,
                "raw_text": line,
                "set_code": set_code,
                "collector_number": collector_number,
                "quantity": qty,
                "confidence": 0.55,
                "box": None,
            }
        )
    return cards


def _decode_base64_image(data: dict) -> tuple[bytes | None, str | None]:
    raw_b64 = str(data.get("image_base64", "")).strip()
    if not raw_b64:
        return None, "Informe image_base64."
    if "," in raw_b64 and raw_b64.startswith("data:"):
        raw_b64 = raw_b64.split(",", 1)[1]
    try:
        img_bytes = base64.b64decode(raw_b64, validate=True)
    except Exception:
        return None, "Base64 inválido."
    if not img_bytes:
        return None, "Imagem vazia."
    return img_bytes, None


def _hash_room_token(token: str) -> str:
    return hashlib.sha256(token.encode("utf-8")).hexdigest()


class _SafeDeckProxyRedirectHandler(urllib.request.HTTPRedirectHandler):
    """Bloqueia redirecionamentos HTTP para fora da allowlist de proxy (anti-SSRF)."""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        parsed = urllib.parse.urlparse(newurl)
        scheme = (parsed.scheme or "").lower()
        hostname = (parsed.hostname or "").lower()
        if scheme not in ("http", "https") or hostname not in ALLOWED_DECK_PROXY_HOSTS:
            raise PermissionError("Redirecionamento para host não permitido.")
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def _get_cached_deck_proxy_response(url: str) -> tuple[int, bytes, str] | None:
    if DECK_PROXY_CACHE_TTL_SECONDS <= 0:
        return None
    now = time.monotonic()
    with _DECK_PROXY_CACHE_LOCK:
        entry = _DECK_PROXY_CACHE.get(url)
        if entry is None:
            return None
        expires_at, status, body_bytes, content_type = entry
        if now >= expires_at:
            _DECK_PROXY_CACHE.pop(url, None)
            return None
        _DECK_PROXY_CACHE.move_to_end(url)
        return status, body_bytes, content_type


def _set_cached_deck_proxy_response(
    url: str, status: int, body_bytes: bytes, content_type: str
) -> None:
    if (
        status != 200
        or DECK_PROXY_CACHE_TTL_SECONDS <= 0
        or DECK_PROXY_CACHE_MAX_ENTRIES <= 0
    ):
        return
    expires_at = time.monotonic() + DECK_PROXY_CACHE_TTL_SECONDS
    with _DECK_PROXY_CACHE_LOCK:
        _DECK_PROXY_CACHE[url] = (expires_at, status, body_bytes, content_type)
        _DECK_PROXY_CACHE.move_to_end(url)
        while len(_DECK_PROXY_CACHE) > DECK_PROXY_CACHE_MAX_ENTRIES:
            _DECK_PROXY_CACHE.popitem(last=False)


class SyncHandler(BaseHTTPRequestHandler):
    @staticmethod
    def _trusted_proxies() -> set[str]:
        raw = TRUSTED_PROXY_IPS
        if isinstance(raw, str):
            return {ip.strip() for ip in raw.split(",") if ip.strip()}
        return {str(ip).strip() for ip in raw if str(ip).strip()}

    def _client_ip(self) -> str:
        peer_ip = (
            str(self.client_address[0])
            if (self.client_address and len(self.client_address) > 0)
            else "unknown"
        )
        trusted = self._trusted_proxies()
        if peer_ip in trusted:
            xff = self.headers.get("X-Forwarded-For", "").strip()
            if xff:
                parts = [p.strip() for p in xff.split(",") if p.strip()]
                for candidate in reversed(parts):
                    if candidate not in trusted:
                        return candidate
                if parts:
                    return parts[0]
            x_real = self.headers.get("X-Real-IP", "").strip()
            if x_real:
                return x_real
        return peer_ip

    def _check_rate_limit(self, bucket: str, limit: int) -> bool:
        limiter = getattr(self.server, "rate_limiter", None) or RATE_LIMITER
        return limiter.allow(bucket, self._client_ip(), limit)

    def _login_backoff(self) -> LoginBackoffTracker:
        return getattr(self.server, "login_backoff", None) or LOGIN_BACKOFF

    def _extract_room_token(self) -> str:
        header_tok = self.headers.get("X-Room-Token", "").strip()
        if header_tok:
            return header_tok
        parsed_req = urllib.parse.urlparse(self.path)
        params = urllib.parse.parse_qs(parsed_req.query)
        return (params.get("token") or [""])[0].strip()

    def _verify_room_token(self, expected_hash: str | None) -> bool:
        if not expected_hash:
            return True
        provided = self._extract_room_token()
        if not provided:
            return False
        return hmac.compare_digest(_hash_room_token(provided), expected_hash)

    def _allowed_cors_origin(self) -> str | None:
        raw_cfg = CORS_ALLOWED_ORIGINS
        if isinstance(raw_cfg, str):
            allowlist = [o.strip().rstrip("/") for o in raw_cfg.split(",") if o.strip()]
        else:
            allowlist = [str(o).strip().rstrip("/") for o in raw_cfg if str(o).strip()]

        if "*" in allowlist:
            return "*"

        origin = (self.headers.get("Origin") or "").strip().rstrip("/")
        if not origin:
            return None

        if allowlist:
            lowered = {o.lower() for o in allowlist}
            return origin if origin.lower() in lowered else None

        parsed = urllib.parse.urlparse(origin)
        scheme = (parsed.scheme or "").lower()
        hostname = (parsed.hostname or "").lower()
        if scheme not in ("http", "https") or not hostname:
            return None
        if hostname in ("localhost", "127.0.0.1", "::1"):
            return origin
        host_header = (self.headers.get("Host") or "").strip().lower()
        if host_header:
            if parsed.netloc.lower() == host_header:
                return origin
            host_only = host_header.split(":", 1)[0].strip("[]")
            if hostname == host_only:
                return origin
        return None

    def _send_cors_headers(self) -> None:
        allowed_origin = self._allowed_cors_origin()
        if allowed_origin is not None:
            self.send_header("Access-Control-Allow-Origin", allowed_origin)
        self.send_header("Vary", "Origin")
        self.send_header(
            "Access-Control-Allow-Headers",
            "Authorization, Content-Type, X-Room-Token",
        )
        self.send_header(
            "Access-Control-Allow-Methods",
            "GET, POST, PUT, PATCH, DELETE, OPTIONS",
        )

    def _send_raw(
        self,
        code: int,
        raw: bytes,
        content_type: str,
        extra_headers: dict[str, str] | None = None,
    ) -> None:
        self.send_response(code)
        self.send_header("Content-Type", content_type)
        self._send_cors_headers()
        if extra_headers:
            for key, value in extra_headers.items():
                self.send_header(key, value)
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        if raw:
            self.wfile.write(raw)

    def _send(self, code: int, body: dict) -> None:
        self._send_raw(
            code,
            json.dumps(body).encode("utf-8"),
            "application/json; charset=utf-8",
        )

    def _handle_deck_proxy(self) -> None:
        if REQUIRE_AUTH_FOR_TOOLS and not self._auth_user():
            self._send(401, {"error": "Não autorizado."})
            return
        parsed_req = urllib.parse.urlparse(self.path)
        params = urllib.parse.parse_qs(parsed_req.query)
        raw_url = (params.get("url") or [""])[0].strip()
        if not raw_url:
            self._send(400, {"error": "Parâmetro 'url' obrigatório."})
            return

        target = urllib.parse.urlparse(raw_url)
        scheme = (target.scheme or "").lower()
        hostname = (target.hostname or "").lower()
        if scheme not in ("http", "https") or hostname not in ALLOWED_DECK_PROXY_HOSTS:
            self._send(403, {"error": "Host ou esquema não permitido pelo proxy."})
            return

        cached = _get_cached_deck_proxy_response(raw_url)
        if cached is not None:
            status, body_bytes, content_type = cached
            self._send_raw(
                status,
                body_bytes,
                content_type,
                extra_headers={"X-Proxy-Cache": "HIT"},
            )
            return

        try:
            req = urllib.request.Request(
                raw_url,
                headers={
                    "User-Agent": "Mozilla/5.0",
                    "Accept": "application/json, text/html",
                },
            )
            use_safe_opener = (
                getattr(urllib.request.urlopen, "__module__", "") == "urllib.request"
            )
            if use_safe_opener:
                opener = urllib.request.build_opener(_SafeDeckProxyRedirectHandler())
                resp_cm = opener.open(req, timeout=12)
            else:
                resp_cm = urllib.request.urlopen(req, timeout=12)

            with resp_cm as resp:
                final_url = (
                    resp.geturl() if hasattr(resp, "geturl") else ""
                )
                if isinstance(final_url, str) and final_url:
                    final_parsed = urllib.parse.urlparse(final_url)
                    final_scheme = (final_parsed.scheme or "").lower()
                    final_host = (final_parsed.hostname or "").lower()
                    if (
                        final_scheme not in ("http", "https")
                        or final_host not in ALLOWED_DECK_PROXY_HOSTS
                    ):
                        self._send(
                            403, {"error": "Redirecionamento para host não permitido."}
                        )
                        return
                status = getattr(resp, "status", 200)
                content_type = (
                    resp.headers.get("Content-Type") if resp.headers else None
                ) or "text/plain; charset=utf-8"
                body_bytes = resp.read(MAX_PROXY_RESPONSE_BYTES + 1)
                if len(body_bytes) > MAX_PROXY_RESPONSE_BYTES:
                    self._send(
                        413, {"error": "Resposta externa excede o limite de 4 MB."}
                    )
                    return
            if status == 200:
                _set_cached_deck_proxy_response(
                    raw_url, status, body_bytes, content_type
                )
            self._send_raw(
                status,
                body_bytes,
                content_type,
                extra_headers={"X-Proxy-Cache": "MISS"},
            )
        except PermissionError as err:
            self._send(403, {"error": str(err)})
        except urllib.error.HTTPError as err:
            try:
                err_body = err.read(MAX_PROXY_RESPONSE_BYTES + 1)
                if len(err_body) > MAX_PROXY_RESPONSE_BYTES:
                    err_body = err_body[:MAX_PROXY_RESPONSE_BYTES]
            except Exception:
                err_body = b""
            content_type = (
                err.headers.get("Content-Type") if err.headers else None
            ) or "text/plain; charset=utf-8"
            self._send_raw(err.code, err_body, content_type)
        except (
            urllib.error.URLError,
            http.client.HTTPException,
            TimeoutError,
            OSError,
            ValueError,
        ) as err:
            self._send(502, {"error": f"Falha ao consultar URL: {err}"})

    def _handle_ocr_multi_cards(self, data: dict) -> None:
        if REQUIRE_AUTH_FOR_TOOLS and not self._auth_user():
            self._send(401, {"error": "Não autorizado."})
            return
        if not self._check_rate_limit("ocr", RATE_LIMIT_OCR_PER_MIN):
            self._send(
                429,
                {"error": "Limite de requisições OCR atingido. Aguarde um minuto."},
            )
            return
        if not _OCR_SEMAPHORE.acquire(timeout=2):
            self._send(
                429,
                {"error": "Servidor OCR ocupado. Tente novamente em instantes."},
            )
            return
        try:
            self._handle_ocr_multi_cards_inner(data)
        finally:
            _OCR_SEMAPHORE.release()

    def _handle_ocr_multi_cards_inner(self, data: dict) -> None:
        img_bytes, err_msg = _decode_base64_image(data)
        if err_msg or img_bytes is None:
            self._send(400, {"error": err_msg or "Informe image_base64."})
            return

        raw_max = data.get("max_cards", 25)
        try:
            max_cards = max(1, min(40, int(raw_max)))
        except (TypeError, ValueError):
            self._send(400, {"error": "Campo 'max_cards' inválido."})
            return

        suffix = ".png" if img_bytes.startswith(b"\x89PNG") else ".jpg"
        try:
            with tempfile.TemporaryDirectory(prefix="mtg_multi_ocr_") as work_dir:
                full_img_path = os.path.join(work_dir, f"full{suffix}")
                with open(full_img_path, "wb") as fh:
                    fh.write(img_bytes)

                crops = _detect_card_crops_with_opencv(
                    full_img_path, work_dir, max_cards=max_cards
                )
                detected_regions = len(crops) if crops else 0
                cards: list[dict] = []

                if crops:
                    for crop in crops[:max_cards]:
                        title_path = crop.get("title_path")
                        if not title_path or not os.path.exists(title_path):
                            continue
                        rc, title_out, _ = _run_tesseract_ocr(
                            title_path, psm=7, timeout=10
                        )
                        used_psm6 = False
                        raw_title = title_out if rc == 0 else ""
                        cleaned = _clean_card_title_ocr(raw_title)
                        if not _has_valid_card_letters(cleaned):
                            rc6, title_out6, _ = _run_tesseract_ocr(
                                title_path, psm=6, timeout=10
                            )
                            if rc6 == 0 and title_out6:
                                used_psm6 = True
                                raw_title = title_out6
                                cleaned = _clean_card_title_ocr(title_out6)
                        if not _has_valid_card_letters(cleaned):
                            continue

                        set_code: str | None = None
                        collector_number: str | None = None
                        footer_path = crop.get("footer_path")
                        if footer_path and os.path.exists(footer_path):
                            try:
                                frc, footer_out, _ = _run_tesseract_ocr(
                                    footer_path, psm=6, timeout=8
                                )
                                if frc == 0 and footer_out:
                                    set_code, collector_number = _parse_footer_ocr(
                                        footer_out
                                    )
                            except (OSError, subprocess.TimeoutExpired):
                                pass

                        if not used_psm6 and (set_code or collector_number):
                            confidence = 0.9
                        elif not used_psm6:
                            confidence = 0.85
                        else:
                            confidence = 0.72

                        cards.append(
                            {
                                "name": cleaned,
                                "raw_text": raw_title,
                                "set_code": set_code,
                                "collector_number": collector_number,
                                "quantity": 1,
                                "confidence": confidence,
                                "box": crop.get("box"),
                            }
                        )

                if cards:
                    raw_text = "\n".join(c["name"] for c in cards)
                    self._send(
                        200,
                        {
                            "ok": True,
                            "engine": "opencv+tesseract",
                            "detected_regions": detected_regions,
                            "cards": cards,
                            "raw_text": raw_text,
                        },
                    )
                    return

                rc, full_text, stderr = _run_tesseract_ocr(
                    full_img_path, psm=6, timeout=15
                )
                if rc != 0:
                    self._send(500, {"error": stderr or "Falha no OCR."})
                    return
                fallback_cards = _parse_fallback_ocr_lines(full_text)[:max_cards]
                self._send(
                    200,
                    {
                        "ok": True,
                        "engine": "tesseract_fallback",
                        "detected_regions": detected_regions,
                        "cards": fallback_cards,
                        "raw_text": full_text,
                    },
                )
        except FileNotFoundError:
            self._send(500, {"error": "tesseract não instalado no servidor."})
        except subprocess.TimeoutExpired:
            self._send(504, {"error": "Tempo esgotado no OCR."})

    def _read_json(self) -> dict | None:
        try:
            length = int(self.headers.get("Content-Length", "0"))
        except (TypeError, ValueError):
            return None
        if length <= 0 or length > 16 * 1024 * 1024:
            return None
        try:
            parsed = json.loads(self.rfile.read(length).decode("utf-8"))
            return parsed if isinstance(parsed, dict) else None
        except Exception:
            return None

    def _auth_user(self) -> dict | None:
        header = self.headers.get("Authorization", "")
        if not header.startswith("Bearer "):
            return None
        token = header[7:].strip()
        if DB is None:
            return verify_token(token)
        with DB_LOCK:
            return verify_token(token, db=DB)

    def _route(self) -> str:
        raw = self.path.split("?", 1)[0].strip()
        if raw != "/":
            raw = raw.rstrip("/")
        return raw

    def do_OPTIONS(self) -> None:
        self._send(200, {"ok": True})

    def do_GET(self) -> None:
        route = self._route()
        if route == "/health":
            self._send(
                200,
                {
                    "ok": True,
                    "protocol_version": PROTOCOL_VERSION,
                    "features": SERVER_FEATURES,
                },
            )
            return
        if route == "/sync/decks":
            claims = self._auth_user()
            if not claims:
                self._send(401, {"error": "Não autorizado."})
                return
            with DB_LOCK:
                row = DB.execute(
                    "SELECT body FROM deck_snapshots WHERE user_id = ?",
                    (claims["uid"],),
                ).fetchone()
            if not row:
                self._send(200, {"version": 1, "decks": [], "deleted_decks": {}})
                return
            self._send(200, json.loads(row[0]))
            return
        if route == "/sync/history":
            claims = self._auth_user()
            if not claims:
                self._send(401, {"error": "Não autorizado."})
                return
            with DB_LOCK:
                row = DB.execute(
                    "SELECT body FROM history_snapshots WHERE user_id = ?",
                    (claims["uid"],),
                ).fetchone()
            if not row:
                self._send(
                    200,
                    {
                        "version": 1,
                        "revisions": [],
                        "deck_events": [],
                        "matches": [],
                        "deleted_matches": {},
                        "achievements": {},
                    },
                )
                return
            body = json.loads(row[0])
            if isinstance(body, dict) and "deck_events" not in body:
                body["deck_events"] = []
            self._send(200, body)
            return
        if route == "/sync/collection":
            claims = self._auth_user()
            if not claims:
                self._send(401, {"error": "Não autorizado."})
                return
            with DB_LOCK:
                row = DB.execute(
                    "SELECT body FROM collection_snapshots WHERE user_id = ?",
                    (claims["uid"],),
                ).fetchone()
            if not row:
                self._send(
                    200,
                    {
                        "version": 1,
                        "collections": [],
                        "cards": [],
                        "deleted_cards": {},
                    },
                )
                return
            self._send(200, json.loads(row[0]))
            return
        if route == "/share/decks":
            with DB_LOCK:
                rows = DB.execute(
                    """
                    SELECT code, owner_username, deck_name, format, body, created_at
                    FROM shared_decks
                    ORDER BY created_at DESC
                    LIMIT 50
                    """
                ).fetchall()
            items = []
            for r in rows:
                deck_body = json.loads(r[4])
                items.append(
                    {
                        "code": r[0],
                        "owner_username": r[1],
                        "deck_name": r[2],
                        "format": r[3],
                        "card_count": len(deck_body.get("cards", [])),
                        "created_at": r[5],
                    }
                )
            self._send(200, {"decks": items})
            return
        if route.startswith("/share/decks/"):
            code = route.split("/share/decks/", 1)[1].strip().upper()
            with DB_LOCK:
                row = DB.execute(
                    "SELECT code, owner_username, deck_name, format, body, created_at FROM shared_decks WHERE code = ?",
                    (code,),
                ).fetchone()
            if not row:
                self._send(404, {"error": "Lista compartilhada não encontrada."})
                return
            self._send(
                200,
                {
                    "code": row[0],
                    "owner_username": row[1],
                    "deck_name": row[2],
                    "format": row[3],
                    "deck": json.loads(row[4]),
                    "created_at": row[5],
                },
            )
            return
        if route.startswith("/rooms/"):
            rest = route.split("/rooms/", 1)[1].strip("/")
            if not rest:
                self._send(404, {"error": "Rota não encontrada."})
                return
            if "/" in rest:
                code_part, sub = rest.split("/", 1)
                if sub == "events":
                    self._handle_room_events(code_part.strip().upper())
                    return
                self._send(404, {"error": "Rota não encontrada."})
                return
            code = rest.strip().upper()
            with DB_LOCK:
                row = DB.execute(
                    "SELECT code, state_json, version, updated_by, updated_at, room_token_hash FROM match_rooms WHERE code = ?",
                    (code,),
                ).fetchone()
            if not row:
                self._send(404, {"error": "Sala de partida não encontrada."})
                return
            if not self._verify_room_token(row[5]):
                self._send(403, {"error": "Token da sala inválido ou ausente."})
                return
            self._send(
                200,
                {
                    "code": row[0],
                    "state": json.loads(row[1]),
                    "version": row[2],
                    "updated_by": row[3],
                    "updated_at": row[4],
                },
            )
            return
        if route == "/proxy/deck":
            self._handle_deck_proxy()
            return
        if route == "/trades/me":
            claims = self._auth_user()
            if not claims:
                self._send(401, {"error": "Não autorizado."})
                return
            with DB_LOCK:
                row = _ensure_trade_binder_locked(claims["uid"], claims["sub"])
                pending = _count_pending_interests_locked(claims["uid"])
            self._send(200, _serialize_trade_binder(row, pending_count=pending))
            return
        if route == "/trades/inbox":
            claims = self._auth_user()
            if not claims:
                self._send(401, {"error": "Não autorizado."})
                return
            with DB_LOCK:
                rows = DB.execute(
                    """
                    SELECT id, owner_user_id, share_code, list_type, item_id,
                           card_snapshot_json, quantity, requester_name, requester_username,
                           contact, message, status, created_at, resolved_at
                    FROM trade_interests
                    WHERE owner_user_id = ?
                    ORDER BY CASE status WHEN 'pending' THEN 0 ELSE 1 END, created_at DESC, id DESC
                    LIMIT 200
                    """,
                    (claims["uid"],),
                ).fetchall()
                pending = _count_pending_interests_locked(claims["uid"])
            self._send(
                200,
                {
                    "interests": [_serialize_trade_interest(r) for r in rows],
                    "pending_count": pending,
                },
            )
            return
        if route == "/trades/matches":
            claims = self._auth_user()
            if not claims:
                self._send(401, {"error": "Não autorizado."})
                return
            with DB_LOCK:
                my_row = _ensure_trade_binder_locked(claims["uid"], claims["sub"])
                other_rows = DB.execute(
                    """
                    SELECT user_id, username, share_code, display_name, bio, have_json, want_json, updated_at
                    FROM trade_binders
                    WHERE user_id != ?
                    """,
                    (claims["uid"],),
                ).fetchall()
            my_have = json.loads(my_row[5] or "[]")
            my_want = json.loads(my_row[6] or "[]")
            my_want_names = {
                _canonical_card_name(str(item.get("name", "")))
                for item in my_want
                if str(item.get("name", "")).strip()
            }
            matches = []
            for row in other_rows:
                other_have = json.loads(row[5] or "[]")
                other_want = json.loads(row[6] or "[]")
                other_want_names = {
                    _canonical_card_name(str(item.get("name", "")))
                    for item in other_want
                    if str(item.get("name", "")).strip()
                }
                they_have_for_you = [
                    item
                    for item in other_have
                    if str(item.get("name", "")).strip()
                    and _canonical_card_name(str(item.get("name", ""))) in my_want_names
                ]
                you_have_for_them = [
                    item
                    for item in my_have
                    if str(item.get("name", "")).strip()
                    and _canonical_card_name(str(item.get("name", ""))) in other_want_names
                ]
                if they_have_for_you or you_have_for_them:
                    matches.append(
                        {
                            "partner_username": row[1],
                            "partner_display_name": row[3] or row[1],
                            "share_code": row[2],
                            "they_have_for_you": they_have_for_you,
                            "you_have_for_them": you_have_for_them,
                            "total_matches": len(they_have_for_you) + len(you_have_for_them),
                        }
                    )
            matches.sort(
                key=lambda m: (
                    bool(m["they_have_for_you"] and m["you_have_for_them"]),
                    m["total_matches"],
                ),
                reverse=True,
            )
            self._send(200, {"matches": matches})
            return
        if route.startswith("/s/trade/"):
            rest = route.split("/s/trade/", 1)[1].strip("/")
            if not rest or "/" in rest:
                body_html = _render_og_not_found_html(
                    "Vitrine não encontrada",
                    "Código de troca inválido.",
                )
                self._send_raw(404, body_html.encode("utf-8"), "text/html; charset=utf-8")
                return
            code = rest.strip().upper()
            with DB_LOCK:
                row = DB.execute(
                    """
                    SELECT user_id, username, share_code, display_name, bio, have_json, want_json, updated_at
                    FROM trade_binders
                    WHERE share_code = ?
                    """,
                    (code,),
                ).fetchone()
            if not row:
                body_html = _render_og_not_found_html(
                    "Vitrine não encontrada",
                    f"Nenhuma vitrine encontrada para o código {code}.",
                )
                self._send_raw(404, body_html.encode("utf-8"), "text/html; charset=utf-8")
                return
            display_name = row[3] or row[1]
            have = json.loads(row[5] or "[]")
            want = json.loads(row[6] or "[]")
            have_ranked = _top_valued_trade_items(have, len(have))
            want_ranked = _top_valued_trade_items(want, len(want))
            og_image = None
            for item in have_ranked + want_ranked:
                if _is_safe_http_url(item.get("image_uri")):
                    og_image = str(item.get("image_uri")).strip()
                    break
            if have_ranked:
                names = [
                    str(it.get("name", "")).strip()
                    for it in have_ranked[:4]
                    if str(it.get("name", "")).strip()
                ]
                description = (
                    f"Disponíveis: {', '.join(names)}. "
                    "Clique para ver valores e montar proposta sem precisar de conta."
                )
            elif want_ranked:
                names = [
                    str(it.get("name", "")).strip()
                    for it in want_ranked[:4]
                    if str(it.get("name", "")).strip()
                ]
                description = (
                    f"Procurando: {', '.join(names)}. "
                    "Clique para ver valores e montar proposta sem precisar de conta."
                )
            else:
                description = (
                    "Vitrine de trocas no MTG Vault. "
                    "Clique para ver valores e montar proposta sem precisar de conta."
                )
            parsed_req = urllib.parse.urlparse(self.path)
            params = urllib.parse.parse_qs(parsed_req.query)
            qs_pairs = [("trade", code)]
            server_param = (params.get("server") or [""])[0].strip()
            if server_param:
                qs_pairs.append(("server", server_param))
            target_url = (
                f"{PUBLIC_WEB_APP_URL.rstrip('/')}/?{urllib.parse.urlencode(qs_pairs)}"
            )
            title = f"Trocas de {display_name} — {len(have)} Have · {len(want)} Want | MTG Vault"
            body_html = _render_og_redirect_html(
                title=title,
                description=description,
                image_url=og_image,
                target_url=target_url,
            )
            self._send_raw(200, body_html.encode("utf-8"), "text/html; charset=utf-8")
            return
        if route.startswith("/s/room/"):
            rest = route.split("/s/room/", 1)[1].strip("/")
            if not rest or "/" in rest:
                body_html = _render_og_not_found_html(
                    "Mesa não encontrada",
                    "Código de sala inválido.",
                )
                self._send_raw(404, body_html.encode("utf-8"), "text/html; charset=utf-8")
                return
            code = rest.strip().upper()
            with DB_LOCK:
                row = DB.execute(
                    "SELECT code, state_json, version, updated_by, updated_at FROM match_rooms WHERE code = ?",
                    (code,),
                ).fetchone()
            if not row:
                body_html = _render_og_not_found_html(
                    "Mesa não encontrada",
                    f"A mesa ao vivo {code} não foi encontrada ou expirou.",
                )
                self._send_raw(404, body_html.encode("utf-8"), "text/html; charset=utf-8")
                return
            try:
                state = json.loads(row[1] or "{}")
            except Exception:
                state = {}
            players = state.get("players") if isinstance(state.get("players"), list) else []
            labels: list[str] = []
            og_image: str | None = None
            for player in players:
                if not isinstance(player, dict):
                    continue
                pname = str(player.get("name") or "").strip()
                cname = str(player.get("commander_name") or "").strip()
                if pname and cname:
                    labels.append(f"{pname} ({cname})")
                elif pname:
                    labels.append(pname)
                elif cname:
                    labels.append(cname)
                if og_image is None and _is_safe_http_url(
                    player.get("commander_image_uri")
                ):
                    og_image = str(player.get("commander_image_uri")).strip()
            description = (
                f"Jogadores: {', '.join(labels[:4])}. Acompanhe vida, dano de comandante e turnos em tempo real."
                if labels
                else "Mesa ao vivo no MTG Vault. Acompanhe vida, dano de comandante e turnos em tempo real."
            )
            parsed_req = urllib.parse.urlparse(self.path)
            params = urllib.parse.parse_qs(parsed_req.query)
            qs_pairs = [("room", code)]
            token_param = (params.get("token") or [""])[0].strip()
            if token_param:
                qs_pairs.append(("token", token_param))
            server_param = (params.get("server") or [""])[0].strip()
            if server_param:
                qs_pairs.append(("server", server_param))
            target_url = (
                f"{PUBLIC_WEB_APP_URL.rstrip('/')}/?{urllib.parse.urlencode(qs_pairs)}"
            )
            title = f"Mesa Ao Vivo {code} — {len(players)} jogadores | MTG Vault"
            body_html = _render_og_redirect_html(
                title=title,
                description=description,
                image_url=og_image,
                target_url=target_url,
            )
            self._send_raw(200, body_html.encode("utf-8"), "text/html; charset=utf-8")
            return
        if route.startswith("/trades/public/"):
            rest = route.split("/trades/public/", 1)[1].strip("/")
            if not rest or "/" in rest:
                self._send(404, {"error": "Rota não encontrada."})
                return
            code = rest.strip().upper()
            with DB_LOCK:
                row = DB.execute(
                    """
                    SELECT user_id, username, share_code, display_name, bio, have_json, want_json, updated_at
                    FROM trade_binders
                    WHERE share_code = ?
                    """,
                    (code,),
                ).fetchone()
            if not row:
                self._send(404, {"error": "Lista de troca não encontrada."})
                return
            self._send(200, _serialize_trade_binder(row))
            return
        if route == "/integrations/archidekt/status":
            claims = self._auth_user()
            if not claims:
                self._send(401, {"error": "Não autorizado."})
                return
            with DB_LOCK:
                row = DB.execute(
                    """
                    SELECT archidekt_username, encrypted_token
                    FROM user_integrations
                    WHERE user_id = ? AND provider = 'archidekt'
                    """,
                    (claims["uid"],),
                ).fetchone()
            connected = bool(row and row[1])
            archidekt_username = row[0] if connected else None
            self._send(
                200,
                {
                    "connected": connected,
                    "archidekt_username": archidekt_username,
                },
            )
            return
        self._send(404, {"error": "Rota não encontrada."})

    def do_POST(self) -> None:
        route = self._route()
        data = self._read_json()
        if not data:
            self._send(400, {"error": "JSON inválido."})
            return
        if route == "/integrations/archidekt/connect":
            claims = self._auth_user()
            if not claims:
                self._send(401, {"error": "Não autorizado."})
                return
            token = str(data.get("token") or data.get("access_key") or "").strip()
            raw_username = (
                data.get("archidekt_username")
                if "archidekt_username" in data
                else (data.get("email") or data.get("username"))
            )
            archidekt_username = (
                str(raw_username).strip()
                if raw_username is not None and str(raw_username).strip()
                else None
            )
            password = str(data.get("password") or "")
            if not token and password:
                if not archidekt_username:
                    self._send(
                        400,
                        {"error": "Informe o e-mail ou usuário do Archidekt."},
                    )
                    return
                login_payload = (
                    {"email": archidekt_username, "password": password}
                    if "@" in archidekt_username
                    else {"username": archidekt_username, "password": password}
                )
                login_req = urllib.request.Request(
                    f"{ARCHIDEKT_BASE_URL}/api/rest-auth/login/",
                    data=json.dumps(login_payload).encode("utf-8"),
                    headers={
                        "Content-Type": "application/json",
                        "Accept": "application/json",
                        "User-Agent": "MTGVaultSync/1.0",
                    },
                    method="POST",
                )
                try:
                    with _archidekt_open(login_req, timeout=15) as resp:
                        login_body = json.loads(resp.read().decode("utf-8"))
                except urllib.error.HTTPError as err:
                    if err.code in (400, 401, 403):
                        self._send(
                            401,
                            {
                                "error": "Usuário/e-mail ou senha do Archidekt inválidos."
                            },
                        )
                        return
                    self._send(
                        502,
                        {"error": f"Falha ao autenticar no Archidekt ({err.code})."},
                    )
                    return
                except Exception:
                    self._send(
                        502,
                        {"error": "Não foi possível conectar ao Archidekt agora."},
                    )
                    return
                token = str(
                    login_body.get("token")
                    or login_body.get("access_token")
                    or login_body.get("key")
                    or ""
                ).strip()
                user_obj = login_body.get("user")
                if isinstance(user_obj, dict) and str(
                    user_obj.get("username") or ""
                ).strip():
                    archidekt_username = str(user_obj["username"]).strip()
            if not token:
                self._send(
                    400,
                    {
                        "error": "Informe usuário/e-mail e senha do Archidekt."
                    },
                )
                return
            encrypted = encrypt_integration_token(token)
            now = int(time.time())
            with DB_LOCK:
                DB.execute(
                    """
                    INSERT INTO user_integrations (
                        user_id, provider, archidekt_username, encrypted_token, updated_at
                    ) VALUES (?, 'archidekt', ?, ?, ?)
                    ON CONFLICT(user_id, provider) DO UPDATE SET
                        archidekt_username = excluded.archidekt_username,
                        encrypted_token = excluded.encrypted_token,
                        updated_at = excluded.updated_at
                    """,
                    (claims["uid"], archidekt_username, encrypted, now),
                )
                DB.commit()
            self._send(
                200,
                {
                    "ok": True,
                    "connected": True,
                    "archidekt_username": archidekt_username,
                },
            )
            return
        archidekt_push_match = re.fullmatch(
            r"/integrations/archidekt/decks/([^/]+)/push", route
        )
        if archidekt_push_match:
            claims = self._auth_user()
            if not claims:
                self._send(401, {"error": "Não autorizado."})
                return
            deck_id = archidekt_push_match.group(1).strip()
            if not re.fullmatch(r"\d+", deck_id):
                self._send(400, {"error": "ID de deck Archidekt inválido."})
                return
            with DB_LOCK:
                row = DB.execute(
                    """
                    SELECT encrypted_token, archidekt_username
                    FROM user_integrations
                    WHERE user_id = ? AND provider = 'archidekt'
                    """,
                    (claims["uid"],),
                ).fetchone()
            if not row or not row[0]:
                self._send(400, {"error": "Conta Archidekt não conectada."})
                return
            token = decrypt_integration_token(row[0])
            if not token:
                self._send(500, {"error": "Falha ao decifrar token do Archidekt."})
                return
            archidekt_username = row[1]
            auth_header = (
                token
                if token.startswith(("JWT ", "Bearer "))
                else f"JWT {token}"
            )
            upstream_url = f"https://archidekt.com/api/decks/{deck_id}/"
            req = urllib.request.Request(
                upstream_url,
                data=json.dumps(data).encode("utf-8"),
                method="PATCH",
                headers={
                    "Authorization": auth_header,
                    "Content-Type": "application/json",
                    "Accept": "application/json",
                    "User-Agent": "MTGVault/1.0",
                },
            )
            try:
                with _archidekt_open(req, timeout=12) as resp:
                    raw = resp.read(MAX_PROXY_RESPONSE_BYTES + 1)
                    if len(raw) > MAX_PROXY_RESPONSE_BYTES:
                        self._send(502, {"error": "Resposta do Archidekt excedeu o limite."})
                        return
                    upstream_status = getattr(resp, "status", 200)
                    text = raw.decode("utf-8", errors="replace").strip()
                    remote_payload: object = None
                    if text:
                        try:
                            remote_payload = json.loads(text)
                        except ValueError:
                            remote_payload = {"raw": text}
            except urllib.error.HTTPError as err:
                self._send(
                    502,
                    {
                        "error": f"Falha ao enviar deck para o Archidekt (HTTP {err.code}).",
                        "upstream_status": err.code,
                    },
                )
                return
            except Exception:
                self._send(502, {"error": "Falha ao conectar ao Archidekt."})
                return
            self._send(
                200,
                {
                    "ok": True,
                    "deck_id": deck_id,
                    "upstream_status": upstream_status,
                    "archidekt_username": archidekt_username,
                    "remote": remote_payload,
                },
            )
            return
        if route == "/share/decks":
            claims = self._auth_user()
            if not claims:
                self._send(401, {"error": "Faça login para compartilhar uma lista."})
                return
            deck = data.get("deck")
            if not isinstance(deck, dict) or not deck.get("name"):
                self._send(400, {"error": "Dados do deck inválidos."})
                return
            code = generate_short_code()
            now = int(time.time())
            with DB_LOCK:
                DB.execute(
                    """
                    INSERT INTO shared_decks (code, owner_user_id, owner_username, deck_name, format, body, created_at)
                    VALUES (?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        code,
                        claims["uid"],
                        claims["sub"],
                        str(deck.get("name", "Deck")),
                        str(deck.get("format", "Commander")),
                        json.dumps(deck),
                        now,
                    ),
                )
                DB.commit()
            self._send(
                201,
                {
                    "code": code,
                    "owner_username": claims["sub"],
                    "deck_name": deck.get("name"),
                },
            )
            return
        if route == "/rooms":
            state = data.get("state")
            if not isinstance(state, dict):
                self._send(400, {"error": "Estado da sala inválido."})
                return
            raw_room_token = data.get("room_token")
            generate_room_token = bool(data.get("generate_token", False))
            room_token: str | None = None
            if isinstance(raw_room_token, str) and raw_room_token.strip():
                room_token = raw_room_token.strip()
            elif generate_room_token:
                room_token = secrets.token_urlsafe(18)
            room_token_hash = _hash_room_token(room_token) if room_token else None
            claims = self._auth_user()
            updated_by = claims["sub"] if claims else str(data.get("username", "Host"))
            now = int(time.time())
            state_json = json.dumps(state)
            code = ""
            with DB_LOCK:
                DB.execute(
                    "DELETE FROM match_rooms WHERE updated_at < ?",
                    (now - 86400,),
                )
                for _ in range(10):
                    candidate = generate_short_code()
                    try:
                        DB.execute(
                            """
                            INSERT INTO match_rooms (
                                code, state_json, version, updated_by, updated_at, room_token_hash
                            ) VALUES (?, ?, 1, ?, ?, ?)
                            """,
                            (candidate, state_json, updated_by, now, room_token_hash),
                        )
                        DB.commit()
                        code = candidate
                        break
                    except sqlite3.IntegrityError:
                        continue
            if not code:
                self._send(500, {"error": "Não foi possível gerar código da sala."})
                return
            resp_body: dict[str, object] = {"code": code, "state": state, "version": 1}
            if generate_room_token and room_token:
                resp_body["token"] = room_token
            self._send(201, resp_body)
            return
        if route == "/ocr/scan":
            if REQUIRE_AUTH_FOR_TOOLS and not self._auth_user():
                self._send(401, {"error": "Não autorizado."})
                return
            if not self._check_rate_limit("ocr", RATE_LIMIT_OCR_PER_MIN):
                self._send(
                    429,
                    {"error": "Limite de requisições OCR atingido. Aguarde um minuto."},
                )
                return
            img_bytes, err_msg = _decode_base64_image(data)
            if err_msg or img_bytes is None:
                self._send(400, {"error": err_msg or "Informe image_base64."})
                return
            if not _OCR_SEMAPHORE.acquire(timeout=2):
                self._send(
                    429,
                    {"error": "Servidor OCR ocupado. Tente novamente em instantes."},
                )
                return
            tmp_path = None
            try:
                suffix = ".png" if img_bytes.startswith(b"\x89PNG") else ".jpg"
                with tempfile.NamedTemporaryFile(suffix=suffix, delete=False) as tf:
                    tf.write(img_bytes)
                    tmp_path = tf.name
                rc, text, stderr = _run_tesseract_ocr(tmp_path, psm=6, timeout=10)
                if rc != 0:
                    self._send(500, {"error": stderr or "Falha no OCR."})
                    return
                lines = [ln.strip() for ln in text.splitlines() if ln.strip()]
                self._send(200, {"ok": True, "text": text, "lines": lines})
            except FileNotFoundError:
                self._send(500, {"error": "tesseract não instalado no servidor."})
            except subprocess.TimeoutExpired:
                self._send(504, {"error": "Tempo esgotado no OCR."})
            finally:
                _OCR_SEMAPHORE.release()
                if tmp_path and os.path.exists(tmp_path):
                    try:
                        os.remove(tmp_path)
                    except OSError:
                        pass
            return
        if route == "/ocr/multi-cards":
            self._handle_ocr_multi_cards(data)
            return
        if route.startswith("/trades/public/") and route.endswith("/interest"):
            middle = route[len("/trades/public/") : -len("/interest")].strip("/")
            if not middle or "/" in middle:
                self._send(404, {"error": "Rota não encontrada."})
                return
            if not self._check_rate_limit(
                "trade_interest", RATE_LIMIT_TRADE_INTEREST_PER_MIN
            ):
                self._send(
                    429,
                    {"error": "Muitas solicitações enviadas. Aguarde um minuto."},
                )
                return
            code = middle.strip().upper()
            claims = self._auth_user()
            requester_username = claims["sub"] if claims else None
            requester_name = str(
                data.get("requester_name") or requester_username or ""
            ).strip()[:80]
            if not requester_name:
                self._send(
                    400,
                    {"error": "Informe seu nome para declarar interesse."},
                )
                return
            list_type = str(data.get("list_type", "")).strip().lower()
            if list_type not in ("have", "want"):
                self._send(400, {"error": "Tipo de lista inválido (use have ou want)."})
                return
            item_id = str(data.get("item_id", "")).strip()
            if not item_id:
                self._send(400, {"error": "Informe o item desejado."})
                return
            qty_raw = data.get("quantity", 1)
            if isinstance(qty_raw, (int, float)) and not isinstance(qty_raw, bool):
                qty_int = int(qty_raw)
                if qty_int > 99:
                    self._send(400, {"error": "Quantidade máxima permitida é 99."})
                    return
                quantity = max(1, qty_int)
            else:
                quantity = 1
            contact = str(data.get("contact", "")).strip()[:120]
            message = str(data.get("message", "")).strip()[:400]
            now = int(time.time())
            err_resp: tuple[int, dict] | None = None
            created_row = None
            with DB_LOCK:
                binder = DB.execute(
                    """
                    SELECT user_id, share_code, have_json, want_json
                    FROM trade_binders
                    WHERE share_code = ?
                    """,
                    (code,),
                ).fetchone()
                if not binder:
                    err_resp = (404, {"error": "Lista de troca não encontrada."})
                else:
                    items = json.loads(
                        binder[2] if list_type == "have" else binder[3] or "[]"
                    )
                    matched = next(
                        (it for it in items if str(it.get("id", "")) == item_id),
                        None,
                    )
                    if matched is None:
                        err_resp = (
                            404,
                            {"error": "Carta não encontrada nesta lista de troca."},
                        )
                    elif (
                        _count_pending_interests_locked(binder[0])
                        >= MAX_PENDING_TRADE_INTERESTS
                    ):
                        err_resp = (
                            429,
                            {"error": "Caixa de solicitações do dono está cheia no momento."},
                        )
                    else:
                        if list_type == "have":
                            max_allowed_qty = max(
                                1, min(99, int(matched.get("quantity", 1) or 1))
                            )
                            quantity = min(quantity, max_allowed_qty)
                        else:
                            quantity = min(99, quantity)
                        cur = DB.execute(
                            """
                            INSERT INTO trade_interests (
                                owner_user_id, share_code, list_type, item_id,
                                card_snapshot_json, quantity, requester_name, requester_username,
                                contact, message, status, created_at, resolved_at
                            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'pending', ?, NULL)
                            """,
                            (
                                binder[0],
                                binder[1],
                                list_type,
                                item_id,
                                json.dumps(matched),
                                quantity,
                                requester_name,
                                requester_username,
                                contact,
                                message,
                                now,
                            ),
                        )
                        DB.commit()
                        created_row = DB.execute(
                            """
                            SELECT id, owner_user_id, share_code, list_type, item_id,
                                   card_snapshot_json, quantity, requester_name, requester_username,
                                   contact, message, status, created_at, resolved_at
                            FROM trade_interests
                            WHERE id = ?
                            """,
                            (cur.lastrowid,),
                        ).fetchone()
            if err_resp is not None:
                self._send(err_resp[0], err_resp[1])
                return
            self._send(201, {"ok": True, "interest": _serialize_trade_interest(created_row)})
            return
        if route == "/auth/password":
            if not self._check_rate_limit("password", RATE_LIMIT_PASSWORD_PER_MIN):
                self._send(
                    429,
                    {"error": "Muitas tentativas de alteração de senha. Aguarde um minuto."},
                )
                return
            claims = self._auth_user()
            if not claims:
                self._send(401, {"error": "Não autorizado."})
                return
            current_pw = str(data.get("current_password", ""))
            new_pw = str(data.get("new_password", ""))
            if not current_pw or not new_pw:
                self._send(400, {"error": "Informe senha atual e nova senha."})
                return
            pw_strength_err = validate_password_strength(new_pw)
            if pw_strength_err:
                self._send(400, {"error": pw_strength_err})
                return
            device = str(data.get("device") or self.headers.get("User-Agent", ""))
            pw_err: tuple[int, dict] | None = None
            new_tv = 1
            new_refresh = ""
            with DB_LOCK:
                row = DB.execute(
                    "SELECT password_hash, salt, COALESCE(token_version, 1) FROM users WHERE id = ?",
                    (claims["uid"],),
                ).fetchone()
                if not row or not hmac.compare_digest(
                    hash_password(current_pw, row[1]), row[0]
                ):
                    pw_err = (401, {"error": "Senha atual incorreta."})
                else:
                    new_salt = secrets.token_hex(16)
                    new_hash = hash_password(new_pw, new_salt)
                    new_tv = int(row[2]) + 1
                    DB.execute(
                        """
                        UPDATE users
                        SET password_hash = ?, salt = ?, must_change_password = 0, token_version = ?
                        WHERE id = ?
                        """,
                        (new_hash, new_salt, new_tv, claims["uid"]),
                    )
                    DB.execute(
                        "UPDATE refresh_tokens SET revoked = 1 WHERE user_id = ?",
                        (claims["uid"],),
                    )
                    new_refresh = _issue_refresh_token(
                        DB, claims["uid"], claims["sub"], device=device
                    )
                    DB.commit()
            if pw_err is not None:
                self._send(pw_err[0], pw_err[1])
                return
            new_token = make_token(claims["uid"], claims["sub"], token_version=new_tv)
            self._send(
                200,
                {
                    "ok": True,
                    "token": new_token,
                    "refresh_token": new_refresh,
                },
            )
            return

        if route == "/auth/refresh":
            if not self._check_rate_limit("login", RATE_LIMIT_LOGIN_PER_MIN):
                self._send(
                    429,
                    {"error": "Muitas tentativas de renovação. Aguarde um minuto."},
                )
                return
            raw_refresh = str(data.get("refresh_token", "")).strip()
            if not raw_refresh:
                self._send(400, {"error": "refresh_token obrigatório."})
                return
            token_hash = _hash_refresh_token(raw_refresh)
            now = int(time.time())
            refresh_err: tuple[int, dict] | None = None
            new_access = ""
            new_refresh = ""
            uname = ""
            must_change = False
            user_email = None
            email_verified = False
            with DB_LOCK:
                row = DB.execute(
                    """
                    SELECT rt.id, rt.user_id, rt.username, rt.expires_at, rt.revoked, rt.device,
                           u.must_change_password, COALESCE(u.token_version, 1),
                           u.email, COALESCE(u.email_verified, 0)
                    FROM refresh_tokens rt
                    JOIN users u ON u.id = rt.user_id
                    WHERE rt.token_hash = ?
                    """,
                    (token_hash,),
                ).fetchone()
                if not row or int(row[4]) != 0 or int(row[3]) < now:
                    refresh_err = (401, {"error": "Refresh token inválido ou expirado."})
                else:
                    rt_id = int(row[0])
                    uid = int(row[1])
                    uname = str(row[2])
                    device = str(data.get("device") or row[5] or "")
                    must_change = bool(row[6])
                    tv = int(row[7])
                    user_email = row[8]
                    email_verified = bool(row[9])
                    DB.execute(
                        "UPDATE refresh_tokens SET revoked = 1 WHERE id = ?",
                        (rt_id,),
                    )
                    new_refresh = _issue_refresh_token(
                        DB, uid, uname, device=device
                    )
                    DB.commit()
                    new_access = make_token(uid, uname, token_version=tv)
            if refresh_err is not None:
                self._send(refresh_err[0], refresh_err[1])
                return
            self._send(
                200,
                {
                    "username": uname,
                    "token": new_access,
                    "refresh_token": new_refresh,
                    "must_change_password": must_change,
                    "email": user_email,
                    "email_verified": email_verified,
                },
            )
            return

        if route == "/auth/logout":
            claims = self._auth_user()
            raw_refresh = str(data.get("refresh_token", "")).strip()
            all_devices = bool(data.get("all_devices", False))
            if not claims and not raw_refresh:
                self._send(401, {"error": "Não autorizado."})
                return
            revoked_any = False
            with DB_LOCK:
                if raw_refresh:
                    rhash = _hash_refresh_token(raw_refresh)
                    if claims:
                        cur = DB.execute(
                            "UPDATE refresh_tokens SET revoked = 1 WHERE token_hash = ? AND user_id = ?",
                            (rhash, claims["uid"]),
                        )
                    else:
                        cur = DB.execute(
                            "UPDATE refresh_tokens SET revoked = 1 WHERE token_hash = ? AND revoked = 0",
                            (rhash,),
                        )
                    revoked_any = cur.rowcount > 0
                if claims:
                    DB.execute(
                        "UPDATE users SET token_version = COALESCE(token_version, 1) + 1 WHERE id = ?",
                        (claims["uid"],),
                    )
                    if all_devices or not raw_refresh:
                        DB.execute(
                            "UPDATE refresh_tokens SET revoked = 1 WHERE user_id = ?",
                            (claims["uid"],),
                        )
                DB.commit()
            if not claims and not revoked_any:
                self._send(401, {"error": "Refresh token inválido."})
                return
            self._send(200, {"ok": True})
            return

        if route == "/auth/email/request-verification":
            if not self._check_rate_limit("email_verify", RATE_LIMIT_EMAIL_PER_MIN):
                self._send(
                    429,
                    {"error": "Muitas tentativas de verificação de e-mail. Aguarde um minuto."},
                )
                return
            claims = self._auth_user()
            if not claims:
                self._send(401, {"error": "Não autorizado."})
                return
            email = _normalize_email(str(data.get("email", "")))
            if not _is_valid_email(email):
                self._send(400, {"error": "Informe um e-mail válido."})
                return
            try:
                _ensure_email_delivery_configured()
            except SmtpNotConfiguredError as exc:
                self._send(503, {"error": str(exc)})
                return
            now = int(time.time())
            code = _generate_email_code()
            code_hash = _hash_email_code(code)
            conflict_err: tuple[int, dict] | None = None
            with DB_LOCK:
                existing = DB.execute(
                    "SELECT id FROM users WHERE LOWER(email) = ? AND COALESCE(email_verified, 0) = 1 AND id != ?",
                    (email, claims["uid"]),
                ).fetchone()
                if existing:
                    conflict_err = (
                        409,
                        {"error": "Este e-mail já está vinculado a outra conta."},
                    )
                else:
                    DB.execute(
                        """
                        UPDATE email_codes
                        SET used_at = ?
                        WHERE user_id = ? AND purpose = 'verify_email' AND used_at IS NULL
                        """,
                        (now, claims["uid"]),
                    )
                    DB.execute(
                        """
                        INSERT INTO email_codes (user_id, purpose, target_email, code_hash, expires_at, created_at)
                        VALUES (?, 'verify_email', ?, ?, ?, ?)
                        """,
                        (claims["uid"], email, code_hash, now + EMAIL_CODE_TTL_SECONDS, now),
                    )
                    DB.commit()
            if conflict_err is not None:
                self._send(conflict_err[0], conflict_err[1])
                return
            try:
                send_email(
                    email,
                    "MTG Vault — Código de verificação de e-mail",
                    (
                        f"Olá, {claims['sub']}!\n\n"
                        f"Seu código de verificação de e-mail no MTG Vault é: {code}\n\n"
                        "Este código expira em 15 minutos. "
                        "Se você não solicitou esta verificação, ignore esta mensagem."
                    ),
                )
            except SmtpNotConfiguredError as exc:
                self._send(503, {"error": str(exc)})
                return
            except Exception:
                self._send(502, {"error": "Falha ao enviar e-mail de verificação."})
                return
            self._send(200, {"ok": True, "email": email})
            return

        if route == "/auth/email/confirm":
            if not self._check_rate_limit("email_verify", RATE_LIMIT_EMAIL_PER_MIN):
                self._send(
                    429,
                    {"error": "Muitas tentativas de verificação de e-mail. Aguarde um minuto."},
                )
                return
            claims = self._auth_user()
            if not claims:
                self._send(401, {"error": "Não autorizado."})
                return
            email = _normalize_email(str(data.get("email", "")))
            code = str(data.get("code", "")).strip()
            if not _is_valid_email(email) or not code:
                self._send(400, {"error": "Informe e-mail e código de verificação."})
                return
            now = int(time.time())
            provided_hash = _hash_email_code(code)
            confirm_err: tuple[int, dict] | None = None
            with DB_LOCK:
                existing = DB.execute(
                    "SELECT id FROM users WHERE LOWER(email) = ? AND COALESCE(email_verified, 0) = 1 AND id != ?",
                    (email, claims["uid"]),
                ).fetchone()
                if existing:
                    confirm_err = (
                        409,
                        {"error": "Este e-mail já está vinculado a outra conta."},
                    )
                else:
                    code_row = DB.execute(
                        """
                        SELECT id, code_hash
                        FROM email_codes
                        WHERE user_id = ?
                          AND purpose = 'verify_email'
                          AND target_email = ?
                          AND used_at IS NULL
                          AND expires_at >= ?
                        ORDER BY id DESC
                        LIMIT 1
                        """,
                        (claims["uid"], email, now),
                    ).fetchone()
                    if not code_row or not hmac.compare_digest(
                        provided_hash, str(code_row[1])
                    ):
                        confirm_err = (400, {"error": "Código inválido ou expirado."})
                    else:
                        DB.execute(
                            "UPDATE email_codes SET used_at = ? WHERE id = ?",
                            (now, int(code_row[0])),
                        )
                        DB.execute(
                            "UPDATE users SET email = ?, email_verified = 1 WHERE id = ?",
                            (email, claims["uid"]),
                        )
                        DB.commit()
            if confirm_err is not None:
                self._send(confirm_err[0], confirm_err[1])
                return
            self._send(200, {"ok": True, "email": email, "email_verified": True})
            return

        if route == "/auth/password/forgot":
            if not self._check_rate_limit("password_forgot", RATE_LIMIT_EMAIL_PER_MIN):
                self._send(
                    429,
                    {"error": "Muitas solicitações de recuperação. Aguarde um minuto."},
                )
                return
            identifier = str(data.get("identifier", "")).strip()
            if not identifier:
                self._send(400, {"error": "Informe usuário ou e-mail."})
                return
            try:
                _ensure_email_delivery_configured()
            except SmtpNotConfiguredError as exc:
                self._send(503, {"error": str(exc)})
                return
            norm_email = _normalize_email(identifier)
            now = int(time.time())
            target_to_send: tuple[str, str, str] | None = None
            with DB_LOCK:
                user_row = DB.execute(
                    """
                    SELECT id, username, email, COALESCE(email_verified, 0)
                    FROM users
                    WHERE username = ? OR (LOWER(email) = ? AND COALESCE(email_verified, 0) = 1)
                    LIMIT 1
                    """,
                    (identifier, norm_email),
                ).fetchone()
                if user_row and int(user_row[3]) == 1 and user_row[2]:
                    uid = int(user_row[0])
                    uname = str(user_row[1])
                    uemail = str(user_row[2])
                    code = _generate_email_code()
                    code_hash = _hash_email_code(code)
                    DB.execute(
                        """
                        UPDATE email_codes
                        SET used_at = ?
                        WHERE user_id = ? AND purpose = 'reset_password' AND used_at IS NULL
                        """,
                        (now, uid),
                    )
                    DB.execute(
                        """
                        INSERT INTO email_codes (user_id, purpose, target_email, code_hash, expires_at, created_at)
                        VALUES (?, 'reset_password', ?, ?, ?, ?)
                        """,
                        (uid, uemail, code_hash, now + EMAIL_CODE_TTL_SECONDS, now),
                    )
                    DB.commit()
                    target_to_send = (uemail, uname, code)
            if target_to_send is not None:
                uemail, uname, code = target_to_send
                try:
                    send_email(
                        uemail,
                        "MTG Vault — Recuperação de senha",
                        (
                            f"Olá, {uname}!\n\n"
                            f"Seu código para redefinir a senha no MTG Vault é: {code}\n\n"
                            "Este código expira em 15 minutos. "
                            "Se você não solicitou a recuperação de senha, ignore esta mensagem."
                        ),
                    )
                except SmtpNotConfiguredError as exc:
                    self._send(503, {"error": str(exc)})
                    return
                except Exception:
                    self._send(502, {"error": "Falha ao enviar e-mail de recuperação."})
                    return
            self._send(
                200,
                {
                    "ok": True,
                    "message": "Se a conta existir e tiver um e-mail verificado, enviaremos um código de recuperação.",
                },
            )
            return

        if route == "/auth/password/reset":
            if not self._check_rate_limit("password_reset", RATE_LIMIT_PASSWORD_PER_MIN):
                self._send(
                    429,
                    {"error": "Muitas tentativas de redefinição de senha. Aguarde um minuto."},
                )
                return
            identifier = str(data.get("identifier", "")).strip()
            code = str(data.get("code", "")).strip()
            new_pw = str(data.get("new_password", ""))
            if not identifier or not code or not new_pw:
                self._send(
                    400,
                    {"error": "Informe usuário/e-mail, código e nova senha."},
                )
                return
            pw_strength_err = validate_password_strength(new_pw)
            if pw_strength_err:
                self._send(400, {"error": pw_strength_err})
                return
            norm_email = _normalize_email(identifier)
            now = int(time.time())
            provided_hash = _hash_email_code(code)
            reset_err: tuple[int, dict] | None = None
            with DB_LOCK:
                user_row = DB.execute(
                    """
                    SELECT id, COALESCE(token_version, 1), COALESCE(email_verified, 0)
                    FROM users
                    WHERE username = ? OR (LOWER(email) = ? AND COALESCE(email_verified, 0) = 1)
                    LIMIT 1
                    """,
                    (identifier, norm_email),
                ).fetchone()
                if not user_row or int(user_row[2]) != 1:
                    reset_err = (400, {"error": "Código inválido ou expirado."})
                else:
                    uid = int(user_row[0])
                    new_tv = int(user_row[1]) + 1
                    code_row = DB.execute(
                        """
                        SELECT id, code_hash
                        FROM email_codes
                        WHERE user_id = ?
                          AND purpose = 'reset_password'
                          AND used_at IS NULL
                          AND expires_at >= ?
                        ORDER BY id DESC
                        LIMIT 1
                        """,
                        (uid, now),
                    ).fetchone()
                    if not code_row or not hmac.compare_digest(
                        provided_hash, str(code_row[1])
                    ):
                        reset_err = (400, {"error": "Código inválido ou expirado."})
                    else:
                        new_salt = secrets.token_hex(16)
                        new_hash = hash_password(new_pw, new_salt)
                        DB.execute(
                            "UPDATE email_codes SET used_at = ? WHERE id = ?",
                            (now, int(code_row[0])),
                        )
                        DB.execute(
                            """
                            UPDATE users
                            SET password_hash = ?, salt = ?, must_change_password = 0, token_version = ?
                            WHERE id = ?
                            """,
                            (new_hash, new_salt, new_tv, uid),
                        )
                        DB.execute(
                            "UPDATE refresh_tokens SET revoked = 1 WHERE user_id = ?",
                            (uid,),
                        )
                        DB.commit()
            if reset_err is not None:
                self._send(reset_err[0], reset_err[1])
                return
            self._send(200, {"ok": True})
            return

        username = str(data.get("username", "")).strip()
        password = str(data.get("password", ""))
        if not username or not password:
            self._send(400, {"error": "Usuário e senha obrigatórios."})
            return

        if route == "/auth/register":
            if not self._check_rate_limit("register", RATE_LIMIT_REGISTER_PER_MIN):
                self._send(
                    429,
                    {"error": "Muitas tentativas de cadastro. Aguarde um minuto."},
                )
                return
            if not ALLOW_REGISTRATION:
                self._send(403, {"error": "Cadastro desabilitado pelo administrador."})
                return
            pw_strength_err = validate_password_strength(password)
            if pw_strength_err:
                self._send(400, {"error": pw_strength_err})
                return
            salt = secrets.token_hex(16)
            pw_hash = hash_password(password, salt)
            device = str(data.get("device") or self.headers.get("User-Agent", ""))
            try:
                with DB_LOCK:
                    cur = DB.execute(
                        "INSERT INTO users (username, password_hash, salt, created_at) VALUES (?, ?, ?, ?)",
                        (username, pw_hash, salt, int(time.time())),
                    )
                    user_id = int(cur.lastrowid)
                    refresh_tok = _issue_refresh_token(
                        DB, user_id, username, device=device
                    )
                    DB.commit()
            except sqlite3.IntegrityError:
                self._send(409, {"error": "Usuário já existe."})
                return
            token = make_token(user_id, username, token_version=1)
            self._send(
                201,
                {
                    "username": username,
                    "token": token,
                    "refresh_token": refresh_tok,
                    "must_change_password": False,
                    "email": None,
                    "email_verified": False,
                },
            )
            return

        if route == "/auth/login":
            if not self._check_rate_limit("login", RATE_LIMIT_LOGIN_PER_MIN):
                self._send(
                    429,
                    {"error": "Muitas tentativas de login. Aguarde um minuto."},
                )
                return
            backoff = self._login_backoff()
            retry_after = backoff.check_locked(username)
            if retry_after > 0:
                self._send(
                    429,
                    {
                        "error": "Muitas falhas de login para este usuário. Tente novamente mais tarde.",
                        "retry_after": retry_after,
                    },
                )
                return
            device = str(data.get("device") or self.headers.get("User-Agent", ""))
            row = None
            refresh_tok = ""
            with DB_LOCK:
                row = DB.execute(
                    """
                    SELECT id, username, password_hash, salt, must_change_password,
                           COALESCE(token_version, 1), email, COALESCE(email_verified, 0)
                    FROM users
                    WHERE username = ?
                    """,
                    (username,),
                ).fetchone()
                if row and hmac.compare_digest(
                    hash_password(password, row[3]), row[2]
                ):
                    refresh_tok = _issue_refresh_token(
                        DB, int(row[0]), str(row[1]), device=device
                    )
                    DB.commit()
            if not row or not refresh_tok:
                backoff.record_failure(username)
                self._send(401, {"error": "Usuário ou senha inválidos."})
                return
            backoff.reset_user(username)
            self._send(
                200,
                {
                    "username": row[1],
                    "token": make_token(row[0], row[1], token_version=int(row[5])),
                    "refresh_token": refresh_tok,
                    "must_change_password": bool(row[4]),
                    "email": row[6],
                    "email_verified": bool(row[7]),
                },
            )
            return

        self._send(404, {"error": "Rota não encontrada."})

    def _is_client_disconnected(self) -> bool:
        try:
            sock = self.connection
            if sock is None:
                return True
            readable, _, exceptional = select.select([sock], [], [sock], 0)
            if exceptional:
                return True
            if readable:
                peek = sock.recv(1, socket.MSG_PEEK)
                if peek == b"":
                    return True
        except (OSError, ValueError):
            return True
        return False

    def _handle_room_events(self, code: str) -> None:
        q: deque[tuple[int, str]] = deque(maxlen=128)
        channel = ROOM_HUB.subscribe(code, q)
        try:
            with DB_LOCK:
                row = DB.execute(
                    """
                    SELECT code, state_json, version, updated_by, updated_at, room_token_hash
                    FROM match_rooms
                    WHERE code = ?
                    """,
                    (code,),
                ).fetchone()
            if not row:
                self._send(404, {"error": "Sala de partida não encontrada."})
                return
            if not self._verify_room_token(row[5]):
                self._send(403, {"error": "Token da sala inválido ou ausente."})
                return

            initial_snapshot = {
                "code": row[0],
                "state": json.loads(row[1]),
                "version": int(row[2]),
                "updated_by": row[3],
                "updated_at": row[4],
            }
            last_sent_version = int(row[2])

            self.close_connection = True
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream; charset=utf-8")
            self.send_header("Cache-Control", "no-cache")
            self.send_header("Connection", "keep-alive")
            self.send_header("X-Accel-Buffering", "no")
            self._send_cors_headers()
            self.end_headers()

            initial_bytes = (
                f"event: state\ndata: {json.dumps(initial_snapshot)}\n\n"
            ).encode("utf-8")
            self.wfile.write(initial_bytes)
            self.wfile.flush()

            while not getattr(self.server, "_BaseServer__shutdown_request", False):
                with channel.cond:
                    if not q:
                        channel.cond.wait(timeout=SSE_KEEPALIVE_SECONDS)
                    pending = list(q)
                    q.clear()
                if self._is_client_disconnected():
                    break
                if pending:
                    wrote = False
                    for ver, serialized in pending:
                        if ver <= last_sent_version:
                            continue
                        last_sent_version = ver
                        self.wfile.write(
                            f"event: state\ndata: {serialized}\n\n".encode("utf-8")
                        )
                        wrote = True
                    if wrote:
                        self.wfile.flush()
                else:
                    self.wfile.write(b": keep-alive\n\n")
                    self.wfile.flush()
        except (
            BrokenPipeError,
            ConnectionResetError,
            ConnectionAbortedError,
            OSError,
            ValueError,
        ):
            pass
        finally:
            ROOM_HUB.unsubscribe(code, q)

    def do_PATCH(self) -> None:
        route = self._route()
        if route.startswith("/trades/inbox/"):
            claims = self._auth_user()
            if not claims:
                self._send(401, {"error": "Não autorizado."})
                return
            rest = route.split("/trades/inbox/", 1)[1].strip("/")
            if not rest.isdigit():
                self._send(404, {"error": "Solicitação não encontrada."})
                return
            interest_id = int(rest)
            data = self._read_json()
            if not isinstance(data, dict):
                self._send(400, {"error": "JSON inválido."})
                return
            status = str(data.get("status", "")).strip().lower()
            if status not in ("accepted", "declined", "pending"):
                self._send(400, {"error": "Status inválido (use accepted, declined ou pending)."})
                return
            update_binder = bool(data.get("update_binder", False))
            now = int(time.time())
            resolved_at = now if status != "pending" else None
            with DB_LOCK:
                row = DB.execute(
                    """
                    SELECT id, owner_user_id, share_code, list_type, item_id,
                           card_snapshot_json, quantity, requester_name, requester_username,
                           contact, message, status, created_at, resolved_at
                    FROM trade_interests
                    WHERE id = ? AND owner_user_id = ?
                    """,
                    (interest_id, claims["uid"]),
                ).fetchone()
                if not row:
                    self._send(404, {"error": "Solicitação não encontrada."})
                    return
                DB.execute(
                    "UPDATE trade_interests SET status = ?, resolved_at = ? WHERE id = ?",
                    (status, resolved_at, interest_id),
                )
                if status == "accepted" and update_binder:
                    binder_row = DB.execute(
                        "SELECT have_json, want_json FROM trade_binders WHERE user_id = ?",
                        (claims["uid"],),
                    ).fetchone()
                    if binder_row:
                        list_type = row[3]
                        item_id = row[4]
                        req_qty = max(1, int(row[6]))
                        col_idx = 0 if list_type == "have" else 1
                        items = json.loads(binder_row[col_idx] or "[]")
                        updated_items = []
                        for it in items:
                            if str(it.get("id", "")) == item_id:
                                rem = int(it.get("quantity", 1)) - req_qty
                                if rem > 0:
                                    it = dict(it)
                                    it["quantity"] = rem
                                    updated_items.append(it)
                            else:
                                updated_items.append(it)
                        col_name = "have_json" if list_type == "have" else "want_json"
                        DB.execute(
                            f"UPDATE trade_binders SET {col_name} = ?, updated_at = ? WHERE user_id = ?",
                            (json.dumps(updated_items), now, claims["uid"]),
                        )
                DB.commit()
                fresh = DB.execute(
                    """
                    SELECT id, owner_user_id, share_code, list_type, item_id,
                           card_snapshot_json, quantity, requester_name, requester_username,
                           contact, message, status, created_at, resolved_at
                    FROM trade_interests
                    WHERE id = ?
                    """,
                    (interest_id,),
                ).fetchone()
                pending = _count_pending_interests_locked(claims["uid"])
            self._send(
                200,
                {
                    "ok": True,
                    "interest": _serialize_trade_interest(fresh),
                    "pending_count": pending,
                },
            )
            return
        if not route.startswith("/rooms/"):
            self._send(404, {"error": "Rota não encontrada."})
            return
        rest = route.split("/rooms/", 1)[1].strip("/")
        if not rest or "/" in rest:
            self._send(404, {"error": "Rota não encontrada."})
            return
        code = rest.strip().upper()
        data = self._read_json()
        if not isinstance(data, dict):
            self._send(400, {"error": "JSON inválido."})
            return
        claims = self._auth_user()
        updated_by = claims["sub"] if claims else str(data.get("username", "Jogador"))
        now = int(time.time())
        err_resp: tuple[int, dict] | None = None
        snapshot: dict | None = None
        next_version = 0
        with DB_LOCK:
            row = DB.execute(
                "SELECT state_json, version, room_token_hash FROM match_rooms WHERE code = ?",
                (code,),
            ).fetchone()
            if not row:
                err_resp = (404, {"error": "Sala de partida não encontrada."})
            elif not self._verify_room_token(row[2]):
                err_resp = (403, {"error": "Token da sala inválido ou ausente."})
            else:
                try:
                    current_state = json.loads(row[0])
                    next_state = apply_room_patch(current_state, data)
                except RoomConflictError as err:
                    err_resp = (409, {"error": str(err)})
                except ValueError as err:
                    err_resp = (400, {"error": str(err)})
                else:
                    next_version = int(row[1]) + 1
                    DB.execute(
                        """
                        UPDATE match_rooms
                        SET state_json = ?, version = ?, updated_by = ?, updated_at = ?
                        WHERE code = ?
                        """,
                        (json.dumps(next_state), next_version, updated_by, now, code),
                    )
                    DB.commit()
                    snapshot = {
                        "code": code,
                        "state": next_state,
                        "version": next_version,
                        "updated_by": updated_by,
                        "updated_at": now,
                    }
        if err_resp is not None:
            self._send(err_resp[0], err_resp[1])
            return
        ROOM_HUB.publish(code, next_version, snapshot)
        self._send(200, snapshot)

    def do_DELETE(self) -> None:
        route = self._route()
        if route == "/integrations/archidekt/connect":
            claims = self._auth_user()
            if not claims:
                self._send(401, {"error": "Não autorizado."})
                return
            with DB_LOCK:
                DB.execute(
                    """
                    DELETE FROM user_integrations
                    WHERE user_id = ? AND provider = 'archidekt'
                    """,
                    (claims["uid"],),
                )
                DB.commit()
            self._send(
                200,
                {
                    "ok": True,
                    "connected": False,
                    "archidekt_username": None,
                },
            )
            return
        self._send(404, {"error": "Rota não encontrada."})

    def do_PUT(self) -> None:
        route = self._route()
        if route.startswith("/rooms/"):
            rest = route.split("/rooms/", 1)[1].strip("/")
            if not rest or "/" in rest:
                self._send(404, {"error": "Rota não encontrada."})
                return
            code = rest.strip().upper()
            data = self._read_json()
            if not data or not isinstance(data.get("state"), dict):
                self._send(400, {"error": "Estado da sala inválido."})
                return
            claims = self._auth_user()
            updated_by = claims["sub"] if claims else str(data.get("username", "Jogador"))
            now = int(time.time())
            state_json = json.dumps(data["state"])
            err_resp: tuple[int, dict] | None = None
            snapshot: dict | None = None
            next_version = 0
            with DB_LOCK:
                row = DB.execute(
                    "SELECT version, room_token_hash FROM match_rooms WHERE code = ?",
                    (code,),
                ).fetchone()
                if not row:
                    err_resp = (404, {"error": "Sala de partida não encontrada."})
                elif not self._verify_room_token(row[1]):
                    err_resp = (403, {"error": "Token da sala inválido ou ausente."})
                else:
                    next_version = int(row[0]) + 1
                    DB.execute(
                        """
                        UPDATE match_rooms
                        SET state_json = ?, version = ?, updated_by = ?, updated_at = ?
                        WHERE code = ?
                        """,
                        (state_json, next_version, updated_by, now, code),
                    )
                    DB.commit()
                    snapshot = {
                        "code": code,
                        "state": data["state"],
                        "version": next_version,
                        "updated_by": updated_by,
                        "updated_at": now,
                    }
            if err_resp is not None:
                self._send(err_resp[0], err_resp[1])
                return
            ROOM_HUB.publish(code, next_version, snapshot)
            self._send(200, snapshot)
            return
        if route == "/trades/me":
            claims = self._auth_user()
            if not claims:
                self._send(401, {"error": "Não autorizado."})
                return
            data = self._read_json()
            if not isinstance(data, dict):
                self._send(400, {"error": "JSON inválido."})
                return
            now = int(time.time())
            with DB_LOCK:
                existing = _ensure_trade_binder_locked(claims["uid"], claims["sub"])
                share_code = existing[2]
                if data.get("regenerate_code") is True:
                    for _ in range(15):
                        candidate = generate_short_code()
                        clash = DB.execute(
                            "SELECT 1 FROM trade_binders WHERE share_code = ?",
                            (candidate,),
                        ).fetchone()
                        if not clash:
                            share_code = candidate
                            break
                display_name = (
                    str(data.get("display_name", existing[3] or claims["sub"])).strip()[:80]
                    or claims["sub"]
                )
                bio = str(data.get("bio", existing[4] or "")).strip()[:280]
                have_items = (
                    _sanitize_trade_items(data.get("have"))
                    if "have" in data
                    else json.loads(existing[5] or "[]")
                )
                want_items = (
                    _sanitize_trade_items(data.get("want"))
                    if "want" in data
                    else json.loads(existing[6] or "[]")
                )
                DB.execute(
                    """
                    UPDATE trade_binders
                    SET share_code = ?, display_name = ?, bio = ?,
                        have_json = ?, want_json = ?, updated_at = ?
                    WHERE user_id = ?
                    """,
                    (
                        share_code,
                        display_name,
                        bio,
                        json.dumps(have_items),
                        json.dumps(want_items),
                        now,
                        claims["uid"],
                    ),
                )
                DB.commit()
                updated = DB.execute(
                    """
                    SELECT user_id, username, share_code, display_name, bio, have_json, want_json, updated_at
                    FROM trade_binders
                    WHERE user_id = ?
                    """,
                    (claims["uid"],),
                ).fetchone()
                pending = _count_pending_interests_locked(claims["uid"])
            self._send(200, _serialize_trade_binder(updated, pending_count=pending))
            return
        if route not in ("/sync/decks", "/sync/history", "/sync/collection"):
            self._send(404, {"error": "Rota não encontrada."})
            return
        claims = self._auth_user()
        if not claims:
            self._send(401, {"error": "Não autorizado."})
            return
        data = self._read_json()
        if route == "/sync/collection":
            if not data or "cards" not in data or "collections" not in data:
                self._send(400, {"error": "Snapshot de coleção inválido."})
                return
            raw_cards = data.get("cards")
            if raw_cards is None:
                incoming_cards = []
            elif isinstance(raw_cards, list):
                incoming_cards = raw_cards
            else:
                self._send(400, {"error": "Snapshot de coleção inválido."})
                return
            raw_collections = data.get("collections")
            if raw_collections is None:
                incoming_collections = []
            elif isinstance(raw_collections, list):
                incoming_collections = raw_collections
            else:
                self._send(400, {"error": "Snapshot de coleção inválido."})
                return
            incoming_deleted = _normalize_timestamp_map(
                data.get("deleted_cards"),
                lowercase_keys=True,
            )
            incoming_deleted_cols = _normalize_timestamp_map(
                data.get("deleted_collections"),
                lowercase_keys=True,
            )
            col_resp: dict[str, object] | None = None
            with DB_LOCK:
                existing_row = DB.execute(
                    "SELECT body FROM collection_snapshots WHERE user_id = ?",
                    (claims["uid"],),
                ).fetchone()
                existing_body = (
                    _parse_snapshot_body(existing_row[0]) if existing_row else {}
                )
                existing_cards = existing_body.get("cards")
                if not isinstance(existing_cards, list):
                    existing_cards = []
                existing_collections = existing_body.get("collections")
                if not isinstance(existing_collections, list):
                    existing_collections = []
                existing_deleted = _normalize_timestamp_map(
                    existing_body.get("deleted_cards"),
                    lowercase_keys=True,
                )
                existing_deleted_cols = _normalize_timestamp_map(
                    existing_body.get("deleted_collections"),
                    lowercase_keys=True,
                )
                merged_deleted = _merge_timestamp_map(
                    existing_deleted,
                    incoming_deleted,
                )
                merged_deleted_cols = _merge_timestamp_map(
                    existing_deleted_cols,
                    incoming_deleted_cols,
                )

                if len(incoming_cards) == 0 and len(existing_cards) > 0:
                    surviving = [
                        c
                        for c in existing_cards
                        if isinstance(c, dict)
                        and _card_survives_tombstones(c, merged_deleted)
                    ]
                    if len(surviving) > 0:
                        if (
                            surviving != existing_cards
                            or merged_deleted != existing_deleted
                        ):
                            existing_body["cards"] = surviving
                            existing_body["deleted_cards"] = merged_deleted
                            DB.execute(
                                """
                                INSERT INTO collection_snapshots (user_id, body, updated_at)
                                VALUES (?, ?, ?)
                                ON CONFLICT(user_id) DO UPDATE SET body = excluded.body, updated_at = excluded.updated_at
                                """,
                                (
                                    claims["uid"],
                                    json.dumps(existing_body),
                                    int(time.time()),
                                ),
                            )
                            DB.commit()
                        col_resp = {
                            "ok": True,
                            "collections": len(existing_collections),
                            "cards": len(surviving),
                            "preserved": True,
                        }
                    else:
                        merged_collections = _merge_collections(
                            existing_collections,
                            incoming_collections,
                            merged_deleted_cols,
                        )
                        payload = dict(data)
                        payload["collections"] = merged_collections
                        payload["cards"] = []
                        payload["deleted_cards"] = merged_deleted
                        if merged_deleted_cols or "deleted_collections" in payload:
                            payload["deleted_collections"] = merged_deleted_cols
                        DB.execute(
                            """
                            INSERT INTO collection_snapshots (user_id, body, updated_at)
                            VALUES (?, ?, ?)
                            ON CONFLICT(user_id) DO UPDATE SET body = excluded.body, updated_at = excluded.updated_at
                            """,
                            (claims["uid"], json.dumps(payload), int(time.time())),
                        )
                        DB.commit()
                        col_resp = {
                            "ok": True,
                            "collections": len(merged_collections),
                            "cards": 0,
                        }
                else:
                    for item in incoming_cards:
                        if not isinstance(item, dict):
                            continue
                        ts = _collection_card_updated_at(item)
                        key = _collection_card_natural_key(item)
                        if key in merged_deleted and ts > merged_deleted[key]:
                            del merged_deleted[key]

                    merged_cards = _merge_collection_cards_lww(
                        existing_cards,
                        incoming_cards,
                        merged_deleted,
                    )
                    merged_collections = _merge_collections(
                        existing_collections,
                        incoming_collections,
                        merged_deleted_cols,
                    )
                    payload = dict(data)
                    payload["collections"] = merged_collections
                    payload["cards"] = merged_cards
                    payload["deleted_cards"] = merged_deleted
                    if merged_deleted_cols or "deleted_collections" in payload:
                        payload["deleted_collections"] = merged_deleted_cols
                    DB.execute(
                        """
                        INSERT INTO collection_snapshots (user_id, body, updated_at)
                        VALUES (?, ?, ?)
                        ON CONFLICT(user_id) DO UPDATE SET body = excluded.body, updated_at = excluded.updated_at
                        """,
                        (claims["uid"], json.dumps(payload), int(time.time())),
                    )
                    DB.commit()
                    col_resp = {
                        "ok": True,
                        "collections": len(merged_collections),
                        "cards": len(merged_cards),
                    }
            self._send(200, col_resp)
            return
        if route == "/sync/history":
            if not data or "matches" not in data:
                self._send(400, {"error": "Snapshot de histórico inválido."})
                return
            raw_matches = data.get("matches")
            if raw_matches is None:
                incoming_matches = []
            elif isinstance(raw_matches, list):
                incoming_matches = raw_matches
            else:
                self._send(400, {"error": "Snapshot de histórico inválido."})
                return
            raw_revisions = data.get("revisions")
            incoming_revisions = (
                raw_revisions if isinstance(raw_revisions, list) else []
            )
            raw_deck_events = data.get("deck_events")
            incoming_deck_events = (
                raw_deck_events if isinstance(raw_deck_events, list) else []
            )
            incoming_achievements = _normalize_timestamp_map(data.get("achievements"))
            incoming_deleted = _normalize_timestamp_map(data.get("deleted_matches"))
            hist_resp: dict[str, object] | None = None
            with DB_LOCK:
                existing_row = DB.execute(
                    "SELECT body FROM history_snapshots WHERE user_id = ?",
                    (claims["uid"],),
                ).fetchone()
                existing_body = (
                    _parse_snapshot_body(existing_row[0]) if existing_row else {}
                )
                existing_matches = existing_body.get("matches")
                if not isinstance(existing_matches, list):
                    existing_matches = []
                existing_revisions = existing_body.get("revisions")
                if not isinstance(existing_revisions, list):
                    existing_revisions = []
                existing_deck_events = existing_body.get("deck_events")
                if not isinstance(existing_deck_events, list):
                    existing_deck_events = []
                existing_achievements = _normalize_timestamp_map(
                    existing_body.get("achievements")
                )
                existing_deleted = _normalize_timestamp_map(
                    existing_body.get("deleted_matches")
                )
                merged_achievements = _merge_timestamp_map(
                    existing_achievements,
                    incoming_achievements,
                    take_min=True,
                )
                merged_deleted = _merge_timestamp_map(
                    existing_deleted,
                    incoming_deleted,
                )
                merged_deck_events = _merge_deck_events(
                    existing_deck_events,
                    incoming_deck_events,
                )

                if len(incoming_matches) == 0 and len(existing_matches) > 0:
                    changed = False
                    if merged_achievements != existing_achievements:
                        existing_body["achievements"] = merged_achievements
                        changed = True
                    if merged_deleted != existing_deleted:
                        existing_body["deleted_matches"] = merged_deleted
                        changed = True
                    if merged_deck_events != existing_deck_events:
                        existing_body["deck_events"] = merged_deck_events
                        changed = True
                    if changed:
                        DB.execute(
                            """
                            INSERT INTO history_snapshots (user_id, body, updated_at)
                            VALUES (?, ?, ?)
                            ON CONFLICT(user_id) DO UPDATE SET body = excluded.body, updated_at = excluded.updated_at
                            """,
                            (
                                claims["uid"],
                                json.dumps(existing_body),
                                int(time.time()),
                            ),
                        )
                        DB.commit()
                    hist_resp = {
                        "ok": True,
                        "matches": len(existing_matches),
                        "preserved": True,
                    }
                else:
                    for item in incoming_matches:
                        if not isinstance(item, dict):
                            continue
                        key = _match_key(item)
                        updated_at = _match_updated_at(item)
                        if key and updated_at > 0:
                            if key in merged_deleted and updated_at > merged_deleted[key]:
                                del merged_deleted[key]

                    merged_matches = _merge_matches_lww(
                        existing_matches,
                        incoming_matches,
                        merged_deleted,
                    )
                    merged_revisions = _merge_revisions(
                        existing_revisions,
                        incoming_revisions,
                    )
                    payload = dict(data)
                    payload["matches"] = merged_matches
                    if merged_revisions or "revisions" in payload:
                        payload["revisions"] = merged_revisions
                    if merged_deck_events or "deck_events" in payload:
                        payload["deck_events"] = merged_deck_events
                    if merged_achievements or "achievements" in payload:
                        payload["achievements"] = merged_achievements
                    if merged_deleted or "deleted_matches" in payload:
                        payload["deleted_matches"] = merged_deleted

                    DB.execute(
                        """
                        INSERT INTO history_snapshots (user_id, body, updated_at)
                        VALUES (?, ?, ?)
                        ON CONFLICT(user_id) DO UPDATE SET body = excluded.body, updated_at = excluded.updated_at
                        """,
                        (claims["uid"], json.dumps(payload), int(time.time())),
                    )
                    DB.commit()
                    hist_resp = {"ok": True, "matches": len(merged_matches)}
            self._send(200, hist_resp)
            return
        if not data or "decks" not in data:
            self._send(400, {"error": "Snapshot inválido."})
            return
        raw_decks = data.get("decks")
        if raw_decks is None:
            incoming_decks = []
        elif isinstance(raw_decks, list):
            incoming_decks = raw_decks
        else:
            self._send(400, {"error": "Snapshot inválido."})
            return
        incoming_deleted_decks = _normalize_timestamp_map(
            data.get("deleted_decks"),
            lowercase_keys=True,
        )
        decks_resp: dict[str, object] | None = None
        with DB_LOCK:
            existing_row = DB.execute(
                "SELECT body FROM deck_snapshots WHERE user_id = ?",
                (claims["uid"],),
            ).fetchone()
            existing_body = (
                _parse_snapshot_body(existing_row[0]) if existing_row else {}
            )
            existing_decks = existing_body.get("decks")
            if not isinstance(existing_decks, list):
                existing_decks = []
            existing_deleted_decks = _normalize_timestamp_map(
                existing_body.get("deleted_decks"),
                lowercase_keys=True,
            )
            merged_deleted_decks = _merge_timestamp_map(
                existing_deleted_decks,
                incoming_deleted_decks,
            )

            if len(incoming_decks) == 0 and len(existing_decks) > 0:
                if merged_deleted_decks != existing_deleted_decks:
                    existing_body["deleted_decks"] = merged_deleted_decks
                    DB.execute(
                        """
                        INSERT INTO deck_snapshots (user_id, body, updated_at)
                        VALUES (?, ?, ?)
                        ON CONFLICT(user_id) DO UPDATE SET body = excluded.body, updated_at = excluded.updated_at
                        """,
                        (
                            claims["uid"],
                            json.dumps(existing_body),
                            int(time.time()),
                        ),
                    )
                    DB.commit()
                decks_resp = {
                    "ok": True,
                    "decks": len(existing_decks),
                    "preserved": True,
                }
            else:
                for item in incoming_decks:
                    if not isinstance(item, dict):
                        continue
                    deck_name = _deck_key(item)
                    updated_at = _deck_updated_at(item)
                    if deck_name and updated_at > 0:
                        if (
                            deck_name in merged_deleted_decks
                            and updated_at > merged_deleted_decks[deck_name]
                        ):
                            del merged_deleted_decks[deck_name]

                merged_decks = _merge_decks_lww(
                    existing_decks,
                    incoming_decks,
                    merged_deleted_decks,
                )
                payload = dict(data)
                payload["decks"] = merged_decks
                if merged_deleted_decks or "deleted_decks" in payload:
                    payload["deleted_decks"] = merged_deleted_decks

                DB.execute(
                    """
                    INSERT INTO deck_snapshots (user_id, body, updated_at)
                    VALUES (?, ?, ?)
                    ON CONFLICT(user_id) DO UPDATE SET body = excluded.body, updated_at = excluded.updated_at
                    """,
                    (claims["uid"], json.dumps(payload), int(time.time())),
                )
                DB.commit()
                decks_resp = {"ok": True, "decks": len(merged_decks)}
        self._send(200, decks_resp)


def main(argv: list[str] | None = None) -> int:
    global DB, DB_PATH
    parser = argparse.ArgumentParser(
        description="Servidor de sincronização e administração de contas do MTG Vault."
    )
    parser.add_argument(
        "--db",
        default=None,
        help="Caminho do banco SQLite (padrão: env SYNC_DB_PATH ou /data/mtg_sync.db)",
    )
    parser.add_argument(
        "--force-password-change",
        action="store_true",
        help="Exige que o usuário defina uma nova senha no próximo login (com --create-user ou --reset-password).",
    )
    parser.add_argument(
        "--verified",
        action="store_true",
        help="Marca o e-mail como verificado (com --set-email).",
    )
    group = parser.add_mutually_exclusive_group()
    group.add_argument(
        "--create-user",
        nargs=2,
        metavar=("USERNAME", "PASSWORD"),
        help="Cria uma conta de usuário e encerra.",
    )
    group.add_argument(
        "--reset-password",
        nargs=2,
        metavar=("USERNAME", "PASSWORD"),
        help="Redefine a senha de um usuário existente e encerra.",
    )
    group.add_argument(
        "--set-email",
        nargs=2,
        metavar=("USERNAME", "EMAIL"),
        help="Define o e-mail de um usuário existente e encerra.",
    )
    group.add_argument(
        "--list-users",
        action="store_true",
        help="Lista os usuários cadastrados e encerra.",
    )
    group.add_argument(
        "--opencv-crop",
        nargs=3,
        metavar=("IMG_PATH", "WORK_DIR", "MAX_CARDS"),
        help=argparse.SUPPRESS,
    )
    args = parser.parse_args(argv)
    if args.opencv_crop:
        img_path, work_dir, raw_max = args.opencv_crop
        crops = _extract_card_crops_opencv_impl(
            img_path, work_dir, max_cards=max(1, min(40, int(raw_max)))
        )
        print(json.dumps(crops))
        return 0

    if args.db:
        DB_PATH = args.db

    DB = init_db(DB_PATH)
    try:
        if args.create_user:
            username, password = args.create_user
            force_change = bool(
                args.force_password_change or password == username.strip()
            )
            try:
                user_id = create_user(
                    DB,
                    username,
                    password,
                    must_change_password=force_change,
                )
            except ValueError as err:
                print(f"Erro: {err}", file=sys.stderr)
                return 1
            suffix = (
                " (troca de senha obrigatória no próximo login)"
                if force_change
                else ""
            )
            print(
                f"Usuário '{username.strip()}' criado com sucesso (id={user_id}){suffix}."
            )
            return 0

        if args.reset_password:
            username, password = args.reset_password
            force_change = bool(args.force_password_change)
            try:
                updated_user = reset_password(
                    DB,
                    username,
                    password,
                    must_change_password=force_change,
                )
            except (ValueError, LookupError) as err:
                print(f"Erro: {err}", file=sys.stderr)
                return 1
            suffix = (
                " (troca de senha obrigatória no próximo login)"
                if force_change
                else ""
            )
            print(f"Senha do usuário '{updated_user}' redefinida com sucesso{suffix}.")
            return 0

        if args.set_email:
            username, email = args.set_email
            try:
                updated_user, updated_email = set_user_email(
                    DB,
                    username,
                    email,
                    verified=bool(args.verified),
                )
            except (ValueError, LookupError) as err:
                print(f"Erro: {err}", file=sys.stderr)
                return 1
            status_label = "verificado" if args.verified else "pendente de verificação"
            print(
                f"E-mail do usuário '{updated_user}' definido para {updated_email} ({status_label})."
            )
            return 0

        if args.list_users:
            users = list_users(DB)
            if not users:
                print("Nenhum usuário cadastrado.")
            else:
                for uid, uname, created_at in users:
                    ts = datetime.fromtimestamp(created_at, tz=timezone.utc).strftime(
                        "%Y-%m-%d %H:%M:%S UTC"
                    )
                    print(f"{uid}\t{uname}\t{ts}")
            return 0

        ensure_initial_user()
        _start_backup_scheduler()
        print(f"MTG Vault Sync ouvindo em 0.0.0.0:{PORT}")
        SyncHTTPServer(("0.0.0.0", PORT), SyncHandler).serve_forever()
        return 0
    finally:
        _BACKUP_STOP_EVENT.set()
        if DB is not None and (
            args.create_user
            or args.reset_password
            or args.set_email
            or args.list_users
        ):
            DB.close()


if __name__ == "__main__":
    raise SystemExit(main())
