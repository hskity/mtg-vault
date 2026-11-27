#!/usr/bin/env python3
"""Servidor leve de autenticação e sincronização de decks para o MTG Vault (CasaOS)."""

import base64
import hashlib
import hmac
import json
import os
import secrets
import sqlite3
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

DB_PATH = os.environ.get("SYNC_DB_PATH", "/data/mtg_sync.db")
SECRET = os.environ.get("SYNC_SECRET") or secrets.token_hex(32)
ALLOW_REGISTRATION = os.environ.get("ALLOW_REGISTRATION", "true").lower() == "true"
PORT = int(os.environ.get("PORT", "8090"))


def init_db() -> sqlite3.Connection:
    os.makedirs(os.path.dirname(DB_PATH) or ".", exist_ok=True)
    conn = sqlite3.connect(DB_PATH, check_same_thread=False)
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS users (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            username TEXT NOT NULL UNIQUE COLLATE NOCASE,
            password_hash TEXT NOT NULL,
            salt TEXT NOT NULL,
            created_at INTEGER NOT NULL
        )
        """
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
    conn.commit()
    return conn


DB = init_db()


def ensure_initial_user() -> None:
    username = os.environ.get("INIT_USERNAME", "").strip()
    password = os.environ.get("INIT_PASSWORD", "")
    if not username or not password:
        return
    exists = DB.execute(
        "SELECT 1 FROM users WHERE username = ?",
        (username,),
    ).fetchone()
    if exists:
        return
    salt = secrets.token_hex(16)
    pw_hash = hash_password(password, salt)
    DB.execute(
        "INSERT INTO users (username, password_hash, salt, created_at) VALUES (?, ?, ?, ?)",
        (username, pw_hash, salt, int(time.time())),
    )
    DB.commit()


def hash_password(password: str, salt: str) -> str:
    return hashlib.pbkdf2_hmac(
        "sha256", password.encode("utf-8"), salt.encode("utf-8"), 120_000
    ).hex()


def make_token(user_id: int, username: str) -> str:
    payload = base64.urlsafe_b64encode(
        json.dumps({"uid": user_id, "sub": username, "iat": int(time.time())}).encode()
    ).decode()
    sig = hmac.new(SECRET.encode("utf-8"), payload.encode("utf-8"), hashlib.sha256).hexdigest()
    return f"{payload}.{sig}"


def verify_token(token: str) -> dict | None:
    try:
        payload, sig = token.split(".", 1)
        expected = hmac.new(
            SECRET.encode("utf-8"), payload.encode("utf-8"), hashlib.sha256
        ).hexdigest()
        if not hmac.compare_digest(sig, expected):
            return None
        return json.loads(base64.urlsafe_b64decode(payload.encode()).decode())
    except Exception:
        return None


class SyncHandler(BaseHTTPRequestHandler):
    def _send(self, code: int, body: dict) -> None:
        raw = json.dumps(body).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Headers", "Authorization, Content-Type")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, PUT, OPTIONS")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def _read_json(self) -> dict | None:
        length = int(self.headers.get("Content-Length", "0"))
        if length <= 0 or length > 16 * 1024 * 1024:
            return None
        try:
            return json.loads(self.rfile.read(length).decode("utf-8"))
        except Exception:
            return None

    def _auth_user(self) -> dict | None:
        header = self.headers.get("Authorization", "")
        if not header.startswith("Bearer "):
            return None
        return verify_token(header[7:].strip())

    def do_OPTIONS(self) -> None:
        self._send(200, {"ok": True})

    def do_GET(self) -> None:
        if self.path == "/health":
            self._send(200, {"ok": True})
            return
        if self.path == "/sync/decks":
            claims = self._auth_user()
            if not claims:
                self._send(401, {"error": "Não autorizado."})
                return
            row = DB.execute(
                "SELECT body FROM deck_snapshots WHERE user_id = ?",
                (claims["uid"],),
            ).fetchone()
            if not row:
                self._send(200, {"version": 1, "decks": []})
                return
            self._send(200, json.loads(row[0]))
            return
        if self.path == "/sync/history":
            claims = self._auth_user()
            if not claims:
                self._send(401, {"error": "Não autorizado."})
                return
            row = DB.execute(
                "SELECT body FROM history_snapshots WHERE user_id = ?",
                (claims["uid"],),
            ).fetchone()
            if not row:
                self._send(200, {"version": 1, "revisions": [], "matches": []})
                return
            self._send(200, json.loads(row[0]))
            return
        self._send(404, {"error": "Rota não encontrada."})

    def do_POST(self) -> None:
        data = self._read_json()
        if not data:
            self._send(400, {"error": "JSON inválido."})
            return
        if self.path == "/auth/password":
            claims = self._auth_user()
            if not claims:
                self._send(401, {"error": "Não autorizado."})
                return
            current_pw = str(data.get("current_password", ""))
            new_pw = str(data.get("new_password", ""))
            if not current_pw or not new_pw:
                self._send(400, {"error": "Informe senha atual e nova senha."})
                return
            row = DB.execute(
                "SELECT password_hash, salt FROM users WHERE id = ?",
                (claims["uid"],),
            ).fetchone()
            if not row or not hmac.compare_digest(
                hash_password(current_pw, row[1]), row[0]
            ):
                self._send(401, {"error": "Senha atual incorreta."})
                return
            new_salt = secrets.token_hex(16)
            new_hash = hash_password(new_pw, new_salt)
            DB.execute(
                "UPDATE users SET password_hash = ?, salt = ? WHERE id = ?",
                (new_hash, new_salt, claims["uid"]),
            )
            DB.commit()
            self._send(200, {"ok": True})
            return

        username = str(data.get("username", "")).strip()
        password = str(data.get("password", ""))
        if not username or not password:
            self._send(400, {"error": "Usuário e senha obrigatórios."})
            return

        if self.path == "/auth/register":
            if not ALLOW_REGISTRATION:
                self._send(403, {"error": "Cadastro desabilitado pelo administrador."})
                return
            salt = secrets.token_hex(16)
            pw_hash = hash_password(password, salt)
            try:
                cur = DB.execute(
                    "INSERT INTO users (username, password_hash, salt, created_at) VALUES (?, ?, ?, ?)",
                    (username, pw_hash, salt, int(time.time())),
                )
                DB.commit()
            except sqlite3.IntegrityError:
                self._send(409, {"error": "Usuário já existe."})
                return
            token = make_token(cur.lastrowid, username)
            self._send(201, {"username": username, "token": token})
            return

        if self.path == "/auth/login":
            row = DB.execute(
                "SELECT id, username, password_hash, salt FROM users WHERE username = ?",
                (username,),
            ).fetchone()
            if not row or not hmac.compare_digest(
                hash_password(password, row[3]), row[2]
            ):
                self._send(401, {"error": "Usuário ou senha inválidos."})
                return
            self._send(200, {"username": row[1], "token": make_token(row[0], row[1])})
            return

        self._send(404, {"error": "Rota não encontrada."})

    def do_PUT(self) -> None:
        if self.path not in ("/sync/decks", "/sync/history"):
            self._send(404, {"error": "Rota não encontrada."})
            return
        claims = self._auth_user()
        if not claims:
            self._send(401, {"error": "Não autorizado."})
            return
        data = self._read_json()
        if self.path == "/sync/history":
            if not data or "matches" not in data:
                self._send(400, {"error": "Snapshot de histórico inválido."})
                return
            DB.execute(
                """
                INSERT INTO history_snapshots (user_id, body, updated_at)
                VALUES (?, ?, ?)
                ON CONFLICT(user_id) DO UPDATE SET body = excluded.body, updated_at = excluded.updated_at
                """,
                (claims["uid"], json.dumps(data), int(time.time())),
            )
            DB.commit()
            self._send(200, {"ok": True, "matches": len(data.get("matches", []))})
            return
        if not data or "decks" not in data:
            self._send(400, {"error": "Snapshot inválido."})
            return
        DB.execute(
            """
            INSERT INTO deck_snapshots (user_id, body, updated_at)
            VALUES (?, ?, ?)
            ON CONFLICT(user_id) DO UPDATE SET body = excluded.body, updated_at = excluded.updated_at
            """,
            (claims["uid"], json.dumps(data), int(time.time())),
        )
        DB.commit()
        self._send(200, {"ok": True, "decks": len(data.get("decks", []))})


if __name__ == "__main__":
    ensure_initial_user()
    print(f"MTG Vault Sync ouvindo em 0.0.0.0:{PORT}")
    ThreadingHTTPServer(("0.0.0.0", PORT), SyncHandler).serve_forever()
