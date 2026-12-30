import base64
import concurrent.futures
import contextlib
import http.client
import io
import json
import os
import sqlite3
import subprocess
import tempfile
import threading
import time
import unittest
from unittest import mock

import server


class SyncServerRoomTests(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self._db_path = os.path.join(self._tmp.name, "test.db")
        self._prev_db = server.DB
        self._prev_keepalive = server.SSE_KEEPALIVE_SECONDS
        server.DB = server.init_db(self._db_path)
        server.SSE_KEEPALIVE_SECONDS = 0.25
        self._httpd = server.SyncHTTPServer(("127.0.0.1", 0), server.SyncHandler)
        self._port = self._httpd.server_address[1]
        self._thread = threading.Thread(
            target=self._httpd.serve_forever, daemon=True
        )
        self._thread.start()

    def tearDown(self) -> None:
        self._httpd.shutdown()
        self._httpd.server_close()
        self._thread.join(timeout=2)
        if server.DB is not None:
            server.DB.close()
        server.DB = self._prev_db
        server.SSE_KEEPALIVE_SECONDS = self._prev_keepalive
        self._tmp.cleanup()

    def _request(
        self, method: str, path: str, body: dict | None = None
    ) -> tuple[int, dict, dict[str, str]]:
        conn = http.client.HTTPConnection("127.0.0.1", self._port, timeout=5)
        try:
            headers = {"Content-Type": "application/json"}
            raw = json.dumps(body).encode("utf-8") if body is not None else None
            conn.request(method, path, body=raw, headers=headers)
            resp = conn.getresponse()
            resp_headers = {k.lower(): v for k, v in resp.getheaders()}
            text = resp.read().decode("utf-8")
            parsed = json.loads(text) if text else {}
            return resp.status, parsed, resp_headers
        finally:
            conn.close()

    def test_health_features_and_cors(self) -> None:
        status, body, _ = self._request("GET", "/health")
        self.assertEqual(status, 200)
        self.assertTrue(body["ok"])
        self.assertEqual(body["protocol_version"], 2)
        self.assertIn("room_sse", body["features"])
        self.assertIn("room_patch", body["features"])

        status, _, headers = self._request("OPTIONS", "/rooms/ABC123")
        self.assertEqual(status, 200)
        self.assertIn("PATCH", headers.get("access-control-allow-methods", ""))
        self.assertIn("X-Room-Token", headers.get("access-control-allow-headers", ""))

    def test_concurrent_patch_updates_do_not_overwrite_each_other(self) -> None:
        initial_state = {
            "player_count": 4,
            "starting_life": 40,
            "monarch_index": None,
            "players": [
                {"name": "P1", "life": 40, "poison": 0},
                {"name": "P2", "life": 40, "poison": 0},
                {"name": "P3", "life": 40, "poison": 0},
                {"name": "P4", "life": 40, "poison": 0},
            ],
        }
        status, created, _ = self._request("POST", "/rooms", {"state": initial_state})
        self.assertEqual(status, 201)
        code = created["code"]

        # 8 concurrent PATCH requests across different players + same player
        patches = [
            {"player_index": 0, "player_patch": {"life_delta": -1}},
            {"player_index": 1, "player_patch": {"life_delta": -2}},
            {"player_index": 0, "player_patch": {"life_delta": -3}},
            {"player_index": 2, "player_patch": {"life_delta": 5}},
            {"player_index": 1, "player_patch": {"poison_delta": 2}},
            {"monarch_index": 2},
            {"players": {"3": {"life_delta": -4, "commander_name": "Atraxa"}}},
            {
                "player_index": 0,
                "player_patch": {"commander_damage_delta": {"1": 3}, "life_delta": -3},
            },
        ]
        with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
            futures = [
                pool.submit(self._request, "PATCH", f"/rooms/{code}", p)
                for p in patches
            ]
            results = [f.result() for f in futures]

        for st, _, _ in results:
            self.assertEqual(st, 200)

        status, final, _ = self._request("GET", f"/rooms/{code}")
        self.assertEqual(status, 200)
        self.assertEqual(final["version"], 1 + len(patches))
        state = final["state"]
        self.assertEqual(state["monarch_index"], 2)
        self.assertEqual(state["players"][0]["life"], 40 - 1 - 3 - 3)
        self.assertEqual(state["players"][0]["commander_damage"]["1"], 3)
        self.assertEqual(state["players"][1]["life"], 38)
        self.assertEqual(state["players"][1]["poison"], 2)
        self.assertEqual(state["players"][2]["life"], 45)
        self.assertEqual(state["players"][3]["life"], 36)
        self.assertEqual(state["players"][3]["commander_name"], "Atraxa")

        # Invalid patch returns 400
        status, _, _ = self._request(
            "PATCH", f"/rooms/{code}", {"player_index": 9, "player_patch": {"life_delta": -1}}
        )
        self.assertEqual(status, 400)

        # sound_event patch updates room state and rejects invalid payloads
        status, sound_snap, _ = self._request(
            "PATCH",
            f"/rooms/{code}",
            {"sound_event": {"id": "pakal", "seq": 1733105111000, "by": "P1"}},
        )
        self.assertEqual(status, 200)
        self.assertEqual(
            sound_snap["state"]["sound_event"],
            {"id": "pakal", "seq": 1733105111000, "by": "P1"},
        )
        status, _, _ = self._request(
            "PATCH",
            f"/rooms/{code}",
            {"sound_event": {"id": "", "seq": -1}},
        )
        self.assertEqual(status, 400)

        # reported_match patch updates room state and rejects invalid payloads
        reported_payload = {
            "played_at": 1733105222000,
            "duration_seconds": 1800,
            "winner_name": "P1",
            "win_type": "combat",
            "player_count": 4,
            "participants": [{"name": "P1", "is_winner": True, "is_self": True}],
            "notes": "Partida finalizada",
            "updated_at": 1733105222000,
        }
        status, reported_snap, _ = self._request(
            "PATCH",
            f"/rooms/{code}",
            {"reported_match": reported_payload},
        )
        self.assertEqual(status, 200)
        self.assertEqual(reported_snap["state"]["reported_match"], reported_payload)

        status, _, _ = self._request(
            "PATCH",
            f"/rooms/{code}",
            {"reported_match": {"played_at": -5}},
        )
        self.assertEqual(status, 400)

        status, cleared_snap, _ = self._request(
            "PATCH",
            f"/rooms/{code}",
            {"reported_match": None},
        )
        self.assertEqual(status, 200)
        self.assertNotIn("reported_match", cleared_snap["state"])

    def test_patch_starting_player_table_event_and_deck_name(self) -> None:
        initial_state = {
            "player_count": 4,
            "starting_life": 40,
            "monarch_index": None,
            "players": [
                {"name": "P1", "life": 40},
                {"name": "P2", "life": 40},
                {"name": "P3", "life": 40},
                {"name": "P4", "life": 40},
            ],
        }
        status, created, _ = self._request("POST", "/rooms", {"state": initial_state})
        self.assertEqual(status, 201)
        code = created["code"]

        long_deck = "D" * 100
        long_label = "L" * 150
        long_by = "LucasNomeMuitoCompridoParaTruncar"
        status, patched, _ = self._request(
            "PATCH",
            f"/rooms/{code}",
            {
                "starting_player": 2,
                "table_event": {
                    "seq": 1733105999000,
                    "kind": "d20",
                    "label": long_label,
                    "by": long_by,
                },
                "player_index": 0,
                "player_patch": {"deck_name": long_deck},
            },
        )
        self.assertEqual(status, 200)
        state = patched["state"]
        self.assertEqual(state["starting_player"], 2)
        self.assertEqual(
            state["table_event"],
            {
                "seq": 1733105999000,
                "kind": "d20",
                "label": long_label[:120],
                "by": long_by[:24],
            },
        )
        self.assertEqual(state["players"][0]["deck_name"], long_deck[:80])

        # Clearing starting_player, table_event, and deck_name
        status, cleared, _ = self._request(
            "PATCH",
            f"/rooms/{code}",
            {
                "starting_player": None,
                "table_event": None,
                "player_index": 0,
                "player_patch": {"deck_name": "   "},
            },
        )
        self.assertEqual(status, 200)
        self.assertIsNone(cleared["state"]["starting_player"])
        self.assertNotIn("table_event", cleared["state"])
        self.assertNotIn("deck_name", cleared["state"]["players"][0])

        # Invalid payloads return 400
        for bad_patch in (
            {"starting_player": -1},
            {"starting_player": 4},
            {"starting_player": True},
            {"table_event": {"seq": -1, "kind": "d20", "label": "D20: 5"}},
            {"table_event": {"seq": 1, "kind": "", "label": "D20: 5"}},
            {"table_event": {"seq": 1, "kind": "d20", "label": "   "}},
        ):
            st, _, _ = self._request("PATCH", f"/rooms/{code}", bad_patch)
            self.assertEqual(st, 400, f"Expected 400 for {bad_patch}")

    def test_claim_seat_assigns_distinct_seats_and_rejects_conflicts_409(self) -> None:
        initial_state = {
            "player_count": 4,
            "starting_life": 40,
            "monarch_index": None,
            "players": [
                {"name": "Host", "claimed_by": "host-1", "life": 40},
                {"name": "Jogador 2", "life": 40},
                {"name": "Jogador 3", "life": 40},
                {"name": "Jogador 4", "life": 40},
            ],
        }
        status, created, _ = self._request("POST", "/rooms", {"state": initial_state})
        self.assertEqual(status, 201)
        code = created["code"]

        # 3 concurrent guests claim seats automatically -> must get 1, 2, 3 without collisions
        with concurrent.futures.ThreadPoolExecutor(max_workers=3) as pool:
            futures = [
                pool.submit(
                    self._request,
                    "PATCH",
                    f"/rooms/{code}",
                    {"claim_seat": {"client_id": cid, "name": cname}},
                )
                for cid, cname in (
                    ("guest-a", "Alice"),
                    ("guest-b", "Bob"),
                    ("guest-c", "Carol"),
                )
            ]
            results = [f.result() for f in futures]

        for st, _, _ in results:
            self.assertEqual(st, 200)

        status, snap, _ = self._request("GET", f"/rooms/{code}")
        self.assertEqual(status, 200)
        players = snap["state"]["players"]
        self.assertEqual(players[0]["claimed_by"], "host-1")
        claimed_map = {p["claimed_by"]: (i, p["name"]) for i, p in enumerate(players)}
        self.assertEqual(set(claimed_map.keys()), {"host-1", "guest-a", "guest-b", "guest-c"})
        self.assertEqual(
            {claimed_map[k][0] for k in ("guest-a", "guest-b", "guest-c")},
            {1, 2, 3},
        )
        self.assertEqual(claimed_map["guest-a"][1], "Alice")
        self.assertEqual(claimed_map["guest-b"][1], "Bob")
        self.assertEqual(claimed_map["guest-c"][1], "Carol")

        # 5th player fails with 409 because all seats are occupied
        status, err_full, _ = self._request(
            "PATCH",
            f"/rooms/{code}",
            {"claim_seat": {"client_id": "guest-d", "name": "Dave"}},
        )
        self.assertEqual(status, 409)
        self.assertEqual(err_full["error"], "Todas as vagas da sala já estão ocupadas.")

        # Requesting an already occupied preferred_index fails with 409
        status, err_taken, _ = self._request(
            "PATCH",
            f"/rooms/{code}",
            {
                "claim_seat": {
                    "client_id": "guest-d",
                    "name": "Dave",
                    "preferred_index": 0,
                }
            },
        )
        self.assertEqual(status, 409)
        self.assertEqual(err_taken["error"], "Esta vaga já está ocupada por outro jogador.")

        # Idempotent re-claim by existing client updates name on same seat
        alice_seat = claimed_map["guest-a"][0]
        status, updated, _ = self._request(
            "PATCH",
            f"/rooms/{code}",
            {"claim_seat": {"client_id": "guest-a", "name": "Alice V."}},
        )
        self.assertEqual(status, 200)
        self.assertEqual(updated["state"]["players"][alice_seat]["claimed_by"], "guest-a")
        self.assertEqual(updated["state"]["players"][alice_seat]["name"], "Alice V.")

        # commander_art_uri syncs via player_patch
        status, art_snap, _ = self._request(
            "PATCH",
            f"/rooms/{code}",
            {
                "player_index": 0,
                "player_patch": {
                    "commander_name": "Atraxa",
                    "commander_image_uri": "https://cards.scryfall.io/normal/front/1/1/11111111-1111-1111-1111-111111111111.jpg",
                    "commander_art_uri": "https://cards.scryfall.io/art_crop/front/1/1/11111111-1111-1111-1111-111111111111.jpg",
                },
            },
        )
        self.assertEqual(status, 200)
        self.assertEqual(
            art_snap["state"]["players"][0]["commander_art_uri"],
            "https://cards.scryfall.io/art_crop/front/1/1/11111111-1111-1111-1111-111111111111.jpg",
        )

        # Invalid claim_seat payload returns 400
        status, _, _ = self._request(
            "PATCH",
            f"/rooms/{code}",
            {"claim_seat": {"client_id": ""}},
        )
        self.assertEqual(status, 400)

    def test_sse_events_push_patch_put_keepalive_and_cleanup(self) -> None:
        status, created, _ = self._request(
            "POST",
            "/rooms",
            {
                "state": {
                    "player_count": 2,
                    "starting_life": 40,
                    "monarch_index": None,
                    "players": [{"name": "A", "life": 40}, {"name": "B", "life": 40}],
                }
            },
        )
        self.assertEqual(status, 201)
        code = created["code"]

        conn = http.client.HTTPConnection("127.0.0.1", self._port, timeout=5)
        conn.request("GET", f"/rooms/{code}/events")
        resp = conn.getresponse()
        self.assertEqual(resp.status, 200)
        self.assertIn("text/event-stream", resp.getheader("Content-Type", ""))

        def read_next_sse_frame() -> tuple[str | None, str | None, bool]:
            event_name = None
            data_lines = []
            saw_comment = False
            while True:
                raw_line = resp.fp.readline()
                if not raw_line:
                    return event_name, "\n".join(data_lines) if data_lines else None, saw_comment
                line = raw_line.decode("utf-8").rstrip("\r\n")
                if line == "":
                    if data_lines or saw_comment:
                        return (
                            event_name,
                            "\n".join(data_lines) if data_lines else None,
                            saw_comment,
                        )
                    continue
                if line.startswith(":"):
                    saw_comment = True
                elif line.startswith("event:"):
                    event_name = line[6:].strip()
                elif line.startswith("data:"):
                    data_lines.append(line[5:].lstrip())

        # Initial state event
        ev, data, _ = read_next_sse_frame()
        self.assertEqual(ev, "state")
        snap1 = json.loads(data or "{}")
        self.assertEqual(snap1["version"], 1)

        # Keep-alive comment arrives after ~0.25s idle
        ev, data, saw_comment = read_next_sse_frame()
        self.assertTrue(saw_comment)
        self.assertIsNone(data)

        # Live PATCH update arrives immediately
        t0 = time.monotonic()
        st, _, _ = self._request(
            "PATCH",
            f"/rooms/{code}",
            {"player_index": 0, "player_patch": {"life_delta": -5}},
        )
        self.assertEqual(st, 200)
        ev, data, _ = read_next_sse_frame()
        elapsed = time.monotonic() - t0
        self.assertLess(elapsed, 0.5)
        self.assertEqual(ev, "state")
        snap2 = json.loads(data or "{}")
        self.assertEqual(snap2["version"], 2)
        self.assertEqual(snap2["state"]["players"][0]["life"], 35)

        # Live PUT update arrives immediately
        st, _, _ = self._request(
            "PUT",
            f"/rooms/{code}",
            {
                "state": {
                    "player_count": 2,
                    "starting_life": 20,
                    "monarch_index": None,
                    "players": [{"name": "A", "life": 20}, {"name": "B", "life": 20}],
                }
            },
        )
        self.assertEqual(st, 200)
        ev, data, _ = read_next_sse_frame()
        self.assertEqual(ev, "state")
        snap3 = json.loads(data or "{}")
        self.assertEqual(snap3["version"], 3)
        self.assertEqual(snap3["state"]["players"][0]["life"], 20)

        # Disconnect cleans up subscriber
        resp.close()
        conn.close()
        for _ in range(20):
            with server.ROOM_HUB._lock:
                if code not in server.ROOM_HUB._rooms:
                    break
            time.sleep(0.05)
        with server.ROOM_HUB._lock:
            self.assertNotIn(code, server.ROOM_HUB._rooms)


class SyncServerAuthTests(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self._db_path = os.path.join(self._tmp.name, "auth_test.db")
        self._prev_db = server.DB
        self._prev_db_path = server.DB_PATH
        server.DB = server.init_db(self._db_path)
        self._httpd = server.SyncHTTPServer(("127.0.0.1", 0), server.SyncHandler)
        self._port = self._httpd.server_address[1]
        self._thread = threading.Thread(
            target=self._httpd.serve_forever, daemon=True
        )
        self._thread.start()

    def tearDown(self) -> None:
        self._httpd.shutdown()
        self._httpd.server_close()
        self._thread.join(timeout=2)
        if server.DB is not None:
            server.DB.close()
        server.DB = self._prev_db
        server.DB_PATH = self._prev_db_path
        self._tmp.cleanup()

    def _run_cli(self, *args: str) -> int:
        if server.DB is not None:
            server.DB.close()
            server.DB = None
        buf = io.StringIO()
        try:
            with contextlib.redirect_stdout(buf):
                return server.main(["--db", self._db_path, *args])
        finally:
            server.DB = server.init_db(self._db_path)

    def _request(
        self,
        method: str,
        path: str,
        body: dict | None = None,
        token: str | None = None,
    ) -> tuple[int, dict]:
        conn = http.client.HTTPConnection("127.0.0.1", self._port, timeout=5)
        try:
            headers = {"Content-Type": "application/json"}
            if token:
                headers["Authorization"] = f"Bearer {token}"
            raw = json.dumps(body).encode("utf-8") if body is not None else None
            conn.request(method, path, body=raw, headers=headers)
            resp = conn.getresponse()
            text = resp.read().decode("utf-8")
            return resp.status, json.loads(text) if text else {}
        finally:
            conn.close()

    def test_init_db_migrates_legacy_users_table(self) -> None:
        legacy_path = os.path.join(self._tmp.name, "legacy.db")
        legacy_conn = sqlite3.connect(legacy_path)
        legacy_conn.execute(
            """
            CREATE TABLE users (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                username TEXT NOT NULL UNIQUE COLLATE NOCASE,
                password_hash TEXT NOT NULL,
                salt TEXT NOT NULL,
                created_at INTEGER NOT NULL
            )
            """
        )
        salt = "00" * 16
        legacy_conn.execute(
            "INSERT INTO users (username, password_hash, salt, created_at) VALUES (?, ?, ?, ?)",
            ("legacy", server.hash_password("pw", salt), salt, 1000),
        )
        legacy_conn.commit()
        legacy_conn.close()

        migrated = server.init_db(legacy_path)
        try:
            cols = {
                row[1]
                for row in migrated.execute("PRAGMA table_info(users)").fetchall()
            }
            self.assertIn("must_change_password", cols)
            row = migrated.execute(
                "SELECT must_change_password FROM users WHERE username = 'legacy'"
            ).fetchone()
            self.assertEqual(row[0], 0)
        finally:
            migrated.close()

    def test_first_login_password_change_flag_and_clear(self) -> None:
        rc = self._run_cli("--create-user", "alice_user", "alice_user")
        self.assertEqual(rc, 0)

        status, login_body = self._request(
            "POST",
            "/auth/login",
            {"username": "alice_user", "password": "alice_user"},
        )
        self.assertEqual(status, 200)
        self.assertTrue(login_body["must_change_password"])
        token = login_body["token"]

        status, pw_body = self._request(
            "POST",
            "/auth/password",
            {"current_password": "alice_user", "new_password": "new_strong_password"},
            token=token,
        )
        self.assertEqual(status, 200)
        self.assertTrue(pw_body["ok"])

        status, old_login = self._request(
            "POST",
            "/auth/login",
            {"username": "alice_user", "password": "alice_user"},
        )
        self.assertEqual(status, 401)
        self.assertIn("error", old_login)

        status, new_login = self._request(
            "POST",
            "/auth/login",
            {"username": "alice_user", "password": "new_strong_password"},
        )
        self.assertEqual(status, 200)
        self.assertFalse(new_login["must_change_password"])

    def test_cli_force_password_change_flag_on_create_and_reset(self) -> None:
        self.assertEqual(self._run_cli("--create-user", "bob", "secret_pw"), 0)
        status, bob_login = self._request(
            "POST", "/auth/login", {"username": "bob", "password": "secret_pw"}
        )
        self.assertEqual(status, 200)
        self.assertFalse(bob_login["must_change_password"])

        self.assertEqual(
            self._run_cli(
                "--create-user", "carol", "temp_pw1", "--force-password-change"
            ),
            0,
        )
        status, carol_login = self._request(
            "POST", "/auth/login", {"username": "carol", "password": "temp_pw1"}
        )
        self.assertEqual(status, 200)
        self.assertTrue(carol_login["must_change_password"])

        self.assertEqual(
            self._run_cli(
                "--reset-password", "bob", "reset_temp", "--force-password-change"
            ),
            0,
        )
        status, bob_reset_login = self._request(
            "POST", "/auth/login", {"username": "bob", "password": "reset_temp"}
        )
        self.assertEqual(status, 200)
        self.assertTrue(bob_reset_login["must_change_password"])

        self.assertEqual(
            self._run_cli("--reset-password", "bob", "final_pw"),
            0,
        )
        status, bob_final_login = self._request(
            "POST", "/auth/login", {"username": "bob", "password": "final_pw"}
        )
        self.assertEqual(status, 200)
        self.assertFalse(bob_final_login["must_change_password"])

    def test_sync_history_empty_overwrite_protection_achievements_and_tombstones(
        self,
    ) -> None:
        self.assertEqual(self._run_cli("--create-user", "skity", "pw123456"), 0)
        status, login_body = self._request(
            "POST", "/auth/login", {"username": "skity", "password": "pw123456"}
        )
        self.assertEqual(status, 200)
        token = login_body["token"]

        # Initial history push with 1 match and 1 achievement
        status, put_res = self._request(
            "PUT",
            "/sync/history",
            {
                "version": 1,
                "revisions": [{"deck_name": "Boros", "deck_hash": "abc", "cards_text": ""}],
                "matches": [
                    {
                        "played_at": 1000,
                        "winner_name": "skity",
                        "notes": "Partida 1",
                        "updated_at": 1500,
                    }
                ],
                "achievements": {"pakal": 1600},
            },
            token=token,
        )
        self.assertEqual(status, 200)
        self.assertEqual(put_res, {"ok": True, "matches": 1})

        # Empty matches PUT must preserve existing matches & revisions and return preserved=True
        status, empty_res = self._request(
            "PUT",
            "/sync/history",
            {"version": 1, "revisions": [], "matches": []},
            token=token,
        )
        self.assertEqual(status, 200)
        self.assertEqual(empty_res, {"ok": True, "matches": 1, "preserved": True})

        status, hist = self._request("GET", "/sync/history", token=token)
        self.assertEqual(status, 200)
        self.assertEqual(len(hist["matches"]), 1)
        self.assertEqual(hist["matches"][0]["notes"], "Partida 1")
        self.assertEqual(hist["achievements"], {"pakal": 1600})

        # Empty matches PUT with earlier achievement & tombstone preserves matches and merges metadata
        status, empty_with_ach = self._request(
            "PUT",
            "/sync/history",
            {
                "version": 1,
                "revisions": [],
                "matches": [],
                "achievements": {"pakal": 1200, "second": 2000},
                "deleted_matches": {"900": 2500},
            },
            token=token,
        )
        self.assertEqual(status, 200)
        self.assertEqual(empty_with_ach, {"ok": True, "matches": 1, "preserved": True})

        status, hist2 = self._request("GET", "/sync/history", token=token)
        self.assertEqual(status, 200)
        self.assertEqual(len(hist2["matches"]), 1)
        self.assertEqual(hist2["achievements"], {"pakal": 1200, "second": 2000})
        self.assertEqual(hist2["deleted_matches"], {"900": 2500})

        # Non-empty PUT without achievements field still preserves server achievements
        status, put2 = self._request(
            "PUT",
            "/sync/history",
            {
                "version": 1,
                "revisions": [],
                "matches": [
                    {
                        "played_at": 1000,
                        "winner_name": "skity",
                        "notes": "Nota editada",
                        "updated_at": 3000,
                    }
                ],
                "achievements": {"pakal": 5000},
            },
            token=token,
        )
        self.assertEqual(status, 200)
        self.assertEqual(put2, {"ok": True, "matches": 1})
        status, hist3 = self._request("GET", "/sync/history", token=token)
        self.assertEqual(status, 200)
        self.assertEqual(hist3["matches"][0]["notes"], "Nota editada")
        self.assertEqual(hist3["achievements"], {"pakal": 1200, "second": 2000})

    def test_sync_history_deck_events_merge_and_deduplication(self) -> None:
        self.assertEqual(self._run_cli("--create-user", "evuser", "pw123456"), 0)
        status, login_body = self._request(
            "POST",
            "/auth/login",
            {"username": "evuser", "password": "pw123456"},
        )
        self.assertEqual(status, 200)
        token = login_body["token"]

        # Empty GET includes deck_events: []
        status, initial_hist = self._request("GET", "/sync/history", token=token)
        self.assertEqual(status, 200)
        self.assertEqual(initial_hist.get("deck_events"), [])

        # Push initial events out of chronological order + 1 match
        status, put1 = self._request(
            "PUT",
            "/sync/history",
            {
                "version": 1,
                "revisions": [{"deck_name": "Atraxa", "deck_hash": "h1"}],
                "matches": [{"played_at": 1000, "winner_name": "evuser", "updated_at": 1000}],
                "deck_events": [
                    {
                        "event_id": "ev-2",
                        "deck_key": "atraxa",
                        "deck_name": "Atraxa",
                        "timestamp_ms": 2000,
                        "source": "local",
                        "op": "add_card",
                        "summary": "+1 Sol Ring",
                        "diff": {"card": "Sol Ring", "qty": 1},
                    },
                    {
                        "event_id": "ev-1",
                        "deck_key": "atraxa",
                        "deck_name": "Atraxa",
                        "timestamp_ms": 1000,
                        "source": "archidekt",
                        "op": "external_sync",
                        "summary": "+2 adicionadas",
                        "diff": {"added": [{"name": "Arcane Signet", "qty": 1}]},
                    },
                ],
            },
            token=token,
        )
        self.assertEqual(status, 200)
        self.assertEqual(put1, {"ok": True, "matches": 1})

        # Second push with duplicate ev-2, earlier ev-0, later ev-3, and empty matches (preserved)
        status, put2 = self._request(
            "PUT",
            "/sync/history",
            {
                "version": 1,
                "revisions": [],
                "matches": [],
                "deck_events": [
                    {
                        "event_id": "ev-2",
                        "deck_key": "atraxa",
                        "deck_name": "Atraxa",
                        "timestamp_ms": 2000,
                        "source": "local",
                        "op": "add_card",
                        "summary": "+1 Sol Ring",
                        "diff": {"card": "Sol Ring", "qty": 1},
                    },
                    {
                        "event_id": "ev-3",
                        "deck_key": "atraxa",
                        "deck_name": "Atraxa",
                        "timestamp_ms": 3000,
                        "source": "local",
                        "op": "remove_card",
                        "summary": "-1 Island",
                        "diff": {"card": "Island", "qty": 1},
                    },
                    {
                        "event_id": "ev-0",
                        "deck_key": "atraxa",
                        "deck_name": "Atraxa",
                        "timestamp_ms": 500,
                        "source": "local",
                        "op": "rename",
                        "summary": "Atraxa v1 -> Atraxa",
                        "diff": {"old_name": "Atraxa v1", "new_name": "Atraxa"},
                    },
                ],
            },
            token=token,
        )
        self.assertEqual(status, 200)
        self.assertEqual(put2, {"ok": True, "matches": 1, "preserved": True})

        status, hist = self._request("GET", "/sync/history", token=token)
        self.assertEqual(status, 200)
        self.assertEqual(len(hist["revisions"]), 1)
        self.assertEqual(
            [e["event_id"] for e in hist["deck_events"]],
            ["ev-0", "ev-1", "ev-2", "ev-3"],
        )

    def test_sync_decks_empty_overwrite_protection_and_tombstones(self) -> None:
        self.assertEqual(self._run_cli("--create-user", "deckuser", "pw123456"), 0)
        status, login_body = self._request(
            "POST", "/auth/login", {"username": "deckuser", "password": "pw123456"}
        )
        self.assertEqual(status, 200)
        token = login_body["token"]

        status, put_res = self._request(
            "PUT",
            "/sync/decks",
            {
                "version": 1,
                "decks": [{"name": "Atraxa", "updated_at": 1000, "cards": []}],
            },
            token=token,
        )
        self.assertEqual(status, 200)
        self.assertEqual(put_res, {"ok": True, "decks": 1})

        # Empty decks PUT with tombstone preserves existing deck list while recording tombstone
        status, empty_res = self._request(
            "PUT",
            "/sync/decks",
            {
                "version": 1,
                "decks": [],
                "deleted_decks": {"Atraxa": 2000},
            },
            token=token,
        )
        self.assertEqual(status, 200)
        self.assertEqual(empty_res, {"ok": True, "decks": 1, "preserved": True})

        status, decks_snap = self._request("GET", "/sync/decks", token=token)
        self.assertEqual(status, 200)
        self.assertEqual(len(decks_snap["decks"]), 1)
        self.assertEqual(decks_snap["deleted_decks"], {"atraxa": 2000})

    def test_sync_collection_tombstones_and_empty_overwrite_protection(
        self,
    ) -> None:
        self.assertEqual(self._run_cli("--create-user", "coluser", "pw123456"), 0)
        status, login_body = self._request(
            "POST", "/auth/login", {"username": "coluser", "password": "pw123456"}
        )
        self.assertEqual(status, 200)
        token = login_body["token"]

        status, empty_init = self._request("GET", "/sync/collection", token=token)
        self.assertEqual(status, 200)
        self.assertEqual(empty_init.get("deleted_cards"), {})

        card_a = {
            "collection_name": "Minha coleção",
            "scryfall_id": "Card-A",
            "name": "Sol Ring",
            "language": "en",
            "finish": "nonfoil",
            "condition": "nm",
            "quantity": 1,
            "date_added": 1000,
            "updated_at": 1000,
        }
        card_b = {
            "collection_name": "Binder",
            "scryfall_id": "Card-B",
            "name": "Arcane Signet",
            "language": "pt",
            "finish": "foil",
            "condition": "lp",
            "quantity": 2,
            "date_added": 1500,
            "updated_at": 1500,
        }
        status, put_res = self._request(
            "PUT",
            "/sync/collection",
            {
                "version": 1,
                "collections": [{"name": "Minha coleção"}, {"name": "Binder"}],
                "cards": [card_a, card_b],
            },
            token=token,
        )
        self.assertEqual(status, 200)
        self.assertEqual(put_res, {"ok": True, "collections": 2, "cards": 2})

        # Empty collection PUT without tombstones preserves the 2 cards
        status, preserved_res = self._request(
            "PUT",
            "/sync/collection",
            {
                "version": 1,
                "collections": [{"name": "Minha coleção"}],
                "cards": [],
            },
            token=token,
        )
        self.assertEqual(status, 200)
        self.assertEqual(
            preserved_res,
            {"ok": True, "collections": 2, "cards": 2, "preserved": True},
        )
        status, snap1 = self._request("GET", "/sync/collection", token=token)
        self.assertEqual(status, 200)
        self.assertEqual(len(snap1["cards"]), 2)

        # Tombstone for 1 card removes only that card
        key_a = "minha coleção|card-a|en|nonfoil|nm"
        key_b = "binder|card-b|pt|foil|lp"
        status, del1_res = self._request(
            "PUT",
            "/sync/collection",
            {
                "version": 1,
                "collections": [{"name": "Minha coleção"}, {"name": "Binder"}],
                "cards": [],
                "deleted_cards": {"Minha Coleção|CARD-A|EN|Nonfoil|NM": 2000},
            },
            token=token,
        )
        self.assertEqual(status, 200)
        self.assertEqual(
            del1_res,
            {"ok": True, "collections": 2, "cards": 1, "preserved": True},
        )
        status, snap2 = self._request("GET", "/sync/collection", token=token)
        self.assertEqual(status, 200)
        self.assertEqual([c["scryfall_id"] for c in snap2["cards"]], ["Card-B"])
        self.assertEqual(snap2["deleted_cards"], {key_a: 2000})

        # Tombstone for the remaining card clears cards to []
        status, del2_res = self._request(
            "PUT",
            "/sync/collection",
            {
                "version": 1,
                "collections": [{"name": "Minha coleção"}, {"name": "Binder"}],
                "cards": [],
                "deleted_cards": {key_b: 2500},
            },
            token=token,
        )
        self.assertEqual(status, 200)
        self.assertEqual(del2_res, {"ok": True, "collections": 2, "cards": 0})
        status, snap3 = self._request("GET", "/sync/collection", token=token)
        self.assertEqual(status, 200)
        self.assertEqual(snap3["cards"], [])
        self.assertEqual(
            snap3["deleted_cards"],
            {key_a: 2000, key_b: 2500},
        )


class SyncServerMultiCardOcrTests(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self._db_path = os.path.join(self._tmp.name, "ocr_test.db")
        self._prev_db = server.DB
        server.DB = server.init_db(self._db_path)
        uid = server.create_user(server.DB, "ocr_user", "ocr_pass12")
        self._token = server.make_token(uid, "ocr_user")
        self._httpd = server.SyncHTTPServer(("127.0.0.1", 0), server.SyncHandler)
        self._port = self._httpd.server_address[1]
        self._thread = threading.Thread(
            target=self._httpd.serve_forever, daemon=True
        )
        self._thread.start()

    def tearDown(self) -> None:
        self._httpd.shutdown()
        self._httpd.server_close()
        self._thread.join(timeout=2)
        if server.DB is not None:
            server.DB.close()
        server.DB = self._prev_db
        self._tmp.cleanup()

    def _request(
        self,
        method: str,
        path: str,
        body: dict | None = None,
        *,
        use_auth: bool = True,
    ) -> tuple[int, dict]:
        conn = http.client.HTTPConnection("127.0.0.1", self._port, timeout=5)
        try:
            headers = {"Content-Type": "application/json"}
            if use_auth and self._token:
                headers["Authorization"] = f"Bearer {self._token}"
            raw = json.dumps(body).encode("utf-8") if body is not None else None
            conn.request(method, path, body=raw, headers=headers)
            resp = conn.getresponse()
            text = resp.read().decode("utf-8")
            return resp.status, json.loads(text) if text else {}
        finally:
            conn.close()

    def test_health_advertises_multi_card_ocr_with_protocol_v2(self) -> None:
        status, body = self._request("GET", "/health")
        self.assertEqual(status, 200)
        self.assertEqual(body["protocol_version"], 2)
        self.assertIn("multi_card_ocr", body["features"])

    def test_multi_card_ocr_opencv_crops_and_footer_extraction(self) -> None:
        sample_b64 = base64.b64encode(b"\x89PNG\r\n\x1a\nfake-png-data").decode("ascii")

        def fake_detect(img_path: str, work_dir: str, max_cards: int = 25) -> list[dict]:
            self.assertTrue(img_path.endswith(".png"))
            self.assertEqual(max_cards, 10)
            crops = []
            for idx, box in enumerate(([10, 20, 220, 310], [260, 25, 220, 310], [510, 30, 220, 310])):
                t_path = os.path.join(work_dir, f"card_{idx}_title.png")
                f_path = os.path.join(work_dir, f"card_{idx}_footer.png")
                with open(t_path, "wb") as tf:
                    tf.write(b"title")
                with open(f_path, "wb") as ff:
                    ff.write(b"footer")
                crops.append({"title_path": t_path, "footer_path": f_path, "box": box})
            return crops

        def fake_tesseract(image_path: str, *, psm: int = 6, timeout: int = 10) -> tuple[int, str, str]:
            name = os.path.basename(image_path)
            if name == "card_0_title.png":
                return (0, "Sol Ring  1 {1} ©", "") if psm == 7 else (0, "", "")
            if name == "card_0_footer.png":
                return (0, "M 0410\nCMM • EN", "")
            if name == "card_1_title.png":
                # psm 7 empty -> falls back to psm 6
                return (0, "", "") if psm == 7 else (0, "Arcane Signet 2", "")
            if name == "card_1_footer.png":
                return (0, "2023 Wizards\nCMM PT 0365", "")
            if name == "card_2_title.png":
                # noise-only crop should be skipped
                return (0, "|||", "")
            return (0, "", "")

        with (
            mock.patch.object(server, "_detect_card_crops_with_opencv", side_effect=fake_detect),
            mock.patch.object(server, "_run_tesseract_ocr", side_effect=fake_tesseract),
        ):
            status, body = self._request(
                "POST",
                "/ocr/multi-cards",
                {"image_base64": f"data:image/png;base64,{sample_b64}", "max_cards": 10},
            )

        self.assertEqual(status, 200)
        self.assertTrue(body["ok"])
        self.assertEqual(body["engine"], "opencv+tesseract")
        self.assertEqual(body["detected_regions"], 3)
        self.assertEqual(len(body["cards"]), 2)

        first = body["cards"][0]
        self.assertEqual(first["name"], "Sol Ring")
        self.assertEqual(first["set_code"], "CMM")
        self.assertEqual(first["collector_number"], "410")
        self.assertEqual(first["quantity"], 1)
        self.assertEqual(first["confidence"], 0.9)
        self.assertEqual(first["box"], [10, 20, 220, 310])

        second = body["cards"][1]
        self.assertEqual(second["name"], "Arcane Signet")
        self.assertEqual(second["set_code"], "CMM")
        self.assertEqual(second["collector_number"], "365")
        self.assertEqual(second["confidence"], 0.72)

    def test_multi_card_ocr_falls_back_to_tesseract_when_no_crops(self) -> None:
        sample_b64 = base64.b64encode(b"fake-jpg").decode("ascii")

        def fake_tesseract(image_path: str, *, psm: int = 6, timeout: int = 10) -> tuple[int, str, str]:
            self.assertEqual(psm, 6)
            return (
                0,
                "Mainboard\n2x Sol Ring\nLightning Bolt (M11) 149\n---",
                "",
            )

        with (
            mock.patch.object(server, "_detect_card_crops_with_opencv", return_value=None),
            mock.patch.object(server, "_run_tesseract_ocr", side_effect=fake_tesseract),
        ):
            status, body = self._request(
                "POST",
                "/ocr/multi-cards",
                {"image_base64": sample_b64},
            )

        self.assertEqual(status, 200)
        self.assertEqual(body["engine"], "tesseract_fallback")
        self.assertEqual(body["detected_regions"], 0)
        self.assertEqual(len(body["cards"]), 2)
        self.assertEqual(body["cards"][0]["name"], "Sol Ring")
        self.assertEqual(body["cards"][0]["quantity"], 2)
        self.assertEqual(body["cards"][1]["name"], "Lightning Bolt")
        self.assertEqual(body["cards"][1]["set_code"], "M11")
        self.assertEqual(body["cards"][1]["collector_number"], "149")

    def test_multi_card_ocr_validation_and_error_statuses(self) -> None:
        status, body = self._request("POST", "/ocr/multi-cards", {"image_base64": ""})
        self.assertEqual(status, 400)
        self.assertIn("error", body)

        status, body = self._request("POST", "/ocr/multi-cards", {"image_base64": "not*base64"})
        self.assertEqual(status, 400)
        self.assertIn("error", body)

        valid_b64 = base64.b64encode(b"img").decode("ascii")
        status, _ = self._request(
            "POST", "/ocr/multi-cards", {"image_base64": valid_b64, "max_cards": "abc"}
        )
        self.assertEqual(status, 400)

        with (
            mock.patch.object(server, "_detect_card_crops_with_opencv", return_value=[]),
            mock.patch.object(server, "_run_tesseract_ocr", side_effect=FileNotFoundError),
        ):
            status, body = self._request(
                "POST", "/ocr/multi-cards", {"image_base64": valid_b64}
            )
            self.assertEqual(status, 500)
            self.assertIn("tesseract", body["error"].lower())

        with (
            mock.patch.object(server, "_detect_card_crops_with_opencv", return_value=[]),
            mock.patch.object(
                server,
                "_run_tesseract_ocr",
                side_effect=subprocess.TimeoutExpired(cmd="tesseract", timeout=15),
            ),
        ):
            status, _ = self._request(
                "POST", "/ocr/multi-cards", {"image_base64": valid_b64}
            )
            self.assertEqual(status, 504)

    def test_opencv_helpers_dedup_sorting_and_subprocess_delegation(self) -> None:
        # Nested inner artbox inside card1 is removed; outer cluster enclosing card1+card2 is removed
        candidates = [
            {"area": 100000.0, "box": [0, 0, 500, 350]},  # cluster enclosing both cards
            {"area": 40000.0, "box": [10, 10, 200, 280]},  # card 1
            {"area": 12000.0, "box": [30, 50, 150, 110]},  # card 1 inner art box
            {"area": 41000.0, "box": [240, 15, 200, 280]},  # card 2
            {"area": 39500.0, "box": [242, 16, 198, 278]},  # duplicate contour of card 2
        ]
        deduped = server._deduplicate_card_candidates(candidates)
        boxes = [c["box"] for c in deduped]
        self.assertEqual(len(boxes), 2)
        self.assertIn([10, 10, 200, 280], boxes)
        self.assertIn([240, 15, 200, 280], boxes)

        # Reading order: row 1 (y~10..25) left-to-right, then row 2 (y~340) left-to-right
        unsorted = [
            {"box": [260, 340, 180, 250]},
            {"box": [260, 22, 180, 250]},
            {"box": [20, 330, 180, 250]},
            {"box": [20, 10, 180, 250]},
        ]
        ordered = server._sort_card_candidates_reading_order(unsorted)
        self.assertEqual(
            [c["box"] for c in ordered],
            [
                [20, 10, 180, 250],
                [260, 22, 180, 250],
                [20, 330, 180, 250],
                [260, 340, 180, 250],
            ],
        )

        # Subprocess fallback path when cv2 is missing in current interpreter
        with (
            mock.patch.dict("sys.modules", {"cv2": None}),
            mock.patch.object(server, "OPENCV_PYTHON_BIN", "/fake/usr/bin/python3"),
            mock.patch.object(server.shutil, "which", return_value="/fake/usr/bin/python3"),
            mock.patch.object(server.os.path, "realpath", side_effect=lambda p: p),
            mock.patch.object(
                server.subprocess,
                "run",
                return_value=subprocess.CompletedProcess(
                    args=[],
                    returncode=0,
                    stdout=json.dumps([{"title_path": "/tmp/a.png", "footer_path": "/tmp/b.png", "box": [1, 2, 3, 4]}]),
                    stderr="",
                ),
            ) as run_mock,
        ):
            crops = server._detect_card_crops_with_opencv("/tmp/img.jpg", "/tmp/work", max_cards=15)
            self.assertEqual(len(crops), 1)
            self.assertEqual(crops[0]["box"], [1, 2, 3, 4])
            cmd = run_mock.call_args[0][0]
            self.assertEqual(cmd[0], "/fake/usr/bin/python3")
            self.assertIn("--opencv-crop", cmd)


class SyncServerDeckProxyTests(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self._db_path = os.path.join(self._tmp.name, "proxy_test.db")
        self._prev_db = server.DB
        server.DB = server.init_db(self._db_path)
        uid = server.create_user(server.DB, "proxy_user", "proxy_pass12")
        self._token = server.make_token(uid, "proxy_user")
        self._httpd = server.SyncHTTPServer(("127.0.0.1", 0), server.SyncHandler)
        self._port = self._httpd.server_address[1]
        self._thread = threading.Thread(
            target=self._httpd.serve_forever, daemon=True
        )
        self._thread.start()

    def tearDown(self) -> None:
        self._httpd.shutdown()
        self._httpd.server_close()
        self._thread.join(timeout=2)
        if server.DB is not None:
            server.DB.close()
        server.DB = self._prev_db
        self._tmp.cleanup()

    def _get(
        self,
        path: str,
        *,
        use_auth: bool = True,
        origin: str | None = "http://localhost:8090",
    ) -> tuple[int, dict, dict[str, str]]:
        conn = http.client.HTTPConnection("127.0.0.1", self._port, timeout=5)
        try:
            headers: dict[str, str] = {}
            if use_auth and self._token:
                headers["Authorization"] = f"Bearer {self._token}"
            if origin is not None:
                headers["Origin"] = origin
            conn.request("GET", path, headers=headers)
            resp = conn.getresponse()
            resp_headers = {k.lower(): v for k, v in resp.getheaders()}
            raw = resp.read().decode("utf-8")
            parsed = json.loads(raw) if raw else {}
            return resp.status, parsed, resp_headers
        finally:
            conn.close()

    def test_proxy_allows_json_edhrec_with_cors_and_blocks_disallowed_hosts(
        self,
    ) -> None:
        self.assertIn("json.edhrec.com", server.ALLOWED_DECK_PROXY_HOSTS)

        edhrec_payload = {
            "header": "Atraxa, Praetors' Voice",
            "panels": {
                "taglinks": [
                    {"slug": "tokens", "value": "Tokens", "count": 601},
                ]
            },
            "container": {
                "json_dict": {
                    "cardlists": [
                        {
                            "header": "Top Cards",
                            "tag": "topcards",
                            "cardviews": [
                                {
                                    "name": "Sol Ring",
                                    "sanitized": "sol-ring",
                                    "num_decks": 800,
                                    "potential_decks": 1000,
                                    "synergy": 0.12,
                                }
                            ],
                        }
                    ]
                }
            },
        }
        encoded_bytes = json.dumps(edhrec_payload).encode("utf-8")

        fake_resp = mock.MagicMock()
        fake_resp.status = 200
        fake_resp.headers = {"Content-Type": "application/json; charset=utf-8"}
        fake_resp.read.return_value = encoded_bytes
        fake_resp.__enter__.return_value = fake_resp
        fake_resp.__exit__.return_value = False

        target_url = (
            "https://json.edhrec.com/pages/commanders/atraxa-praetors-voice.json"
        )
        encoded_url = server.urllib.parse.quote(target_url, safe="")

        with mock.patch.object(
            server.urllib.request, "urlopen", return_value=fake_resp
        ) as urlopen_mock:
            status, body, headers = self._get(f"/proxy/deck?url={encoded_url}")

        self.assertEqual(status, 200)
        self.assertEqual(body, edhrec_payload)
        self.assertEqual(headers.get("access-control-allow-origin"), "http://localhost:8090")
        self.assertIn("GET", headers.get("access-control-allow-methods", ""))
        self.assertIn("application/json", headers.get("content-type", ""))
        urlopen_mock.assert_called_once()
        self.assertEqual(urlopen_mock.call_args[0][0].full_url, target_url)

        disallowed_url = server.urllib.parse.quote(
            "https://example.com/private.json", safe=""
        )
        with mock.patch.object(server.urllib.request, "urlopen") as blocked_mock:
            status, body, headers = self._get(f"/proxy/deck?url={disallowed_url}")

        self.assertEqual(status, 403)
        self.assertIn("error", body)
        self.assertEqual(headers.get("access-control-allow-origin"), "http://localhost:8090")
        blocked_mock.assert_not_called()

    def test_proxy_deck_caches_successful_response_without_second_upstream_call(
        self,
    ) -> None:
        with server._DECK_PROXY_CACHE_LOCK:
            server._DECK_PROXY_CACHE.clear()

        payload = {"header": "Kinnan, Bonder Prodigy", "container": {"json_dict": {"cardlists": []}}}
        encoded_bytes = json.dumps(payload).encode("utf-8")

        fake_resp = mock.MagicMock()
        fake_resp.status = 200
        fake_resp.headers = {"Content-Type": "application/json; charset=utf-8"}
        fake_resp.geturl.return_value = (
            "https://json.edhrec.com/pages/commanders/kinnan-bonder-prodigy.json"
        )
        fake_resp.read.return_value = encoded_bytes
        fake_resp.__enter__.return_value = fake_resp
        fake_resp.__exit__.return_value = False

        target_url = (
            "https://json.edhrec.com/pages/commanders/kinnan-bonder-prodigy.json"
        )
        encoded_url = server.urllib.parse.quote(target_url, safe="")

        try:
            with mock.patch.object(
                server.urllib.request, "urlopen", return_value=fake_resp
            ) as urlopen_mock:
                status1, body1, headers1 = self._get(f"/proxy/deck?url={encoded_url}")
                status2, body2, headers2 = self._get(f"/proxy/deck?url={encoded_url}")

            self.assertEqual(status1, 200)
            self.assertEqual(body1, payload)
            self.assertEqual(headers1.get("x-proxy-cache"), "MISS")

            self.assertEqual(status2, 200)
            self.assertEqual(body2, payload)
            self.assertEqual(headers2.get("x-proxy-cache"), "HIT")

            urlopen_mock.assert_called_once()
        finally:
            with server._DECK_PROXY_CACHE_LOCK:
                server._DECK_PROXY_CACHE.clear()


class SyncServerTradeTests(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self._db_path = os.path.join(self._tmp.name, "trade_test.db")
        self._prev_db = server.DB
        server.DB = server.init_db(self._db_path)
        server.create_user(server.DB, "skity", "secret123")
        server.create_user(server.DB, "amigo", "secret456")
        self._httpd = server.SyncHTTPServer(("127.0.0.1", 0), server.SyncHandler)
        self._port = self._httpd.server_address[1]
        self._thread = threading.Thread(
            target=self._httpd.serve_forever, daemon=True
        )
        self._thread.start()

    def tearDown(self) -> None:
        self._httpd.shutdown()
        self._httpd.server_close()
        self._thread.join(timeout=2)
        if server.DB is not None:
            server.DB.close()
        server.DB = self._prev_db
        self._tmp.cleanup()

    def _req(
        self,
        method: str,
        path: str,
        body: dict | None = None,
        token: str | None = None,
    ) -> tuple[int, dict]:
        conn = http.client.HTTPConnection("127.0.0.1", self._port, timeout=5)
        try:
            headers = {"Content-Type": "application/json"}
            if token:
                headers["Authorization"] = f"Bearer {token}"
            raw = json.dumps(body).encode("utf-8") if body is not None else None
            conn.request(method, path, body=raw, headers=headers)
            resp = conn.getresponse()
            text = resp.read().decode("utf-8")
            return resp.status, json.loads(text) if text else {}
        finally:
            conn.close()

    def _req_raw(self, method: str, path: str) -> tuple[int, str, dict[str, str]]:
        conn = http.client.HTTPConnection("127.0.0.1", self._port, timeout=5)
        try:
            conn.request(method, path)
            resp = conn.getresponse()
            headers = {k.lower(): v for k, v in resp.getheaders()}
            text = resp.read().decode("utf-8")
            return resp.status, text, headers
        finally:
            conn.close()

    def test_trade_binder_public_guest_and_inbox_accept_flow(self) -> None:
        status, health = self._req("GET", "/health")
        self.assertEqual(status, 200)
        self.assertIn("trade_binder", health["features"])

        _, owner_login = self._req(
            "POST", "/auth/login", {"username": "skity", "password": "secret123"}
        )
        owner_token = owner_login["token"]

        status, initial = self._req("GET", "/trades/me", token=owner_token)
        self.assertEqual(status, 200)
        code = initial["share_code"]
        self.assertEqual(len(code), 6)

        status, saved = self._req(
            "PUT",
            "/trades/me",
            {
                "display_name": "Henrique",
                "bio": "Troco em SP",
                "have": [
                    {
                        "id": "have-sol-1",
                        "collection_card_id": 42,
                        "scryfall_id": "sol-ring",
                        "name": "Sol Ring",
                        "set_code": "cmm",
                        "collector_number": "410",
                        "quantity": 2,
                        "unit_price_usd": 2.5,
                    }
                ],
                "want": [
                    {
                        "id": "want-study-1",
                        "name": "Rhystic Study",
                        "quantity": 1,
                    }
                ],
            },
            token=owner_token,
        )
        self.assertEqual(status, 200)
        self.assertEqual(len(saved["have"]), 1)
        self.assertEqual(len(saved["want"]), 1)

        # Public view works without login
        status, pub = self._req("GET", f"/trades/public/{code}")
        self.assertEqual(status, 200)
        self.assertEqual(pub["display_name"], "Henrique")
        self.assertEqual(pub["have"][0]["name"], "Sol Ring")

        # Guest without name is rejected
        status, _ = self._req(
            "POST",
            f"/trades/public/{code}/interest",
            {"list_type": "have", "item_id": "have-sol-1", "requester_name": ""},
        )
        self.assertEqual(status, 400)

        # Guest with name succeeds without auth
        status, created = self._req(
            "POST",
            f"/trades/public/{code}/interest",
            {
                "list_type": "have",
                "item_id": "have-sol-1",
                "quantity": 1,
                "requester_name": "Visitante Lucas",
                "contact": "WhatsApp 11 99999-0000",
                "message": "Quero pegar sexta!",
            },
        )
        self.assertEqual(status, 201)
        interest_id = created["interest"]["id"]
        self.assertEqual(created["interest"]["requester_name"], "Visitante Lucas")
        self.assertIsNone(created["interest"]["requester_username"])

        # Owner sees pending notification in inbox
        status, inbox = self._req("GET", "/trades/inbox", token=owner_token)
        self.assertEqual(status, 200)
        self.assertEqual(inbox["pending_count"], 1)
        self.assertEqual(inbox["interests"][0]["id"], interest_id)

        # Owner accepts and updates binder quantity (2 -> 1)
        status, resolved = self._req(
            "PATCH",
            f"/trades/inbox/{interest_id}",
            {"status": "accepted", "update_binder": True},
            token=owner_token,
        )
        self.assertEqual(status, 200)
        self.assertEqual(resolved["interest"]["status"], "accepted")
        self.assertEqual(resolved["pending_count"], 0)

        status, after = self._req("GET", "/trades/me", token=owner_token)
        self.assertEqual(status, 200)
        self.assertEqual(after["have"][0]["quantity"], 1)

    def test_trade_matches_mutual_and_preserves_baseline_price_usd(self) -> None:
        server.create_user(server.DB, "alice", "alice_pw")
        server.create_user(server.DB, "bob", "bob_pw12")
        _, alice_login = self._req(
            "POST", "/auth/login", {"username": "alice", "password": "alice_pw"}
        )
        _, bob_login = self._req(
            "POST", "/auth/login", {"username": "bob", "password": "bob_pw12"}
        )
        alice_token = alice_login["token"]
        bob_token = bob_login["token"]

        # Unauthenticated /trades/matches -> 401
        status, _ = self._req("GET", "/trades/matches")
        self.assertEqual(status, 401)

        status, alice_binder = self._req(
            "PUT",
            "/trades/me",
            {
                "display_name": "Alice",
                "have": [
                    {
                        "id": "a-ragavan",
                        "name": "Ragavan, Nimble Pilferer",
                        "quantity": 1,
                        "unit_price_usd": 50.0,
                        "baseline_price_usd": 30.0,
                    },
                    {
                        "id": "a-bolt",
                        "name": "Lightning Bolt",
                        "quantity": 4,
                        "unit_price_usd": 1.5,
                    },
                ],
                "want": [
                    {
                        "id": "a-want-study",
                        "name": "Rhystic Study",
                        "quantity": 1,
                    }
                ],
            },
            token=alice_token,
        )
        self.assertEqual(status, 200)
        self.assertEqual(alice_binder["have"][0]["baseline_price_usd"], 30.0)
        self.assertEqual(alice_binder["have"][0]["unit_price_usd"], 50.0)
        self.assertEqual(alice_binder["have"][1]["baseline_price_usd"], 1.5)

        status, bob_binder = self._req(
            "PUT",
            "/trades/me",
            {
                "display_name": "Bob",
                "have": [
                    {
                        "id": "b-study",
                        "name": "Rhystic Study",
                        "quantity": 1,
                        "unit_price_usd": 42.0,
                        "image_uri": "https://cards.scryfall.io/normal/rhystic.jpg",
                    }
                ],
                "want": [
                    {
                        "id": "b-want-ragavan",
                        "name": "Ragavan Nimble Pilferer",
                        "quantity": 1,
                    }
                ],
            },
            token=bob_token,
        )
        self.assertEqual(status, 200)

        status, matches_res = self._req("GET", "/trades/matches", token=alice_token)
        self.assertEqual(status, 200)
        matches = matches_res["matches"]
        self.assertEqual(len(matches), 1)
        m = matches[0]
        self.assertEqual(m["partner_username"], "bob")
        self.assertEqual(m["partner_display_name"], "Bob")
        self.assertEqual(m["share_code"], bob_binder["share_code"])
        self.assertEqual(m["total_matches"], 2)
        self.assertEqual(
            [it["name"] for it in m["they_have_for_you"]],
            ["Rhystic Study"],
        )
        self.assertEqual(
            [it["name"] for it in m["you_have_for_them"]],
            ["Ragavan, Nimble Pilferer"],
        )
        self.assertEqual(m["you_have_for_them"][0]["baseline_price_usd"], 30.0)

    def test_opengraph_trade_and_room_previews_and_xss_escaping(self) -> None:
        _, alice_login = self._req(
            "POST", "/auth/login", {"username": "skity", "password": "secret123"}
        )
        token = alice_login["token"]
        status, binder = self._req(
            "PUT",
            "/trades/me",
            {
                "display_name": 'Alice <script>alert("xss")</script>',
                "have": [
                    {
                        "id": "og-1",
                        "name": 'Sol Ring <img src=x onerror=alert(1)>',
                        "quantity": 1,
                        "unit_price_usd": 12.5,
                        "image_uri": "https://cards.scryfall.io/normal/sol-ring.jpg",
                    }
                ],
                "want": [],
            },
            token=token,
        )
        self.assertEqual(status, 200)
        trade_code = binder["share_code"]

        st_trade, html_trade, headers_trade = self._req_raw(
            "GET",
            f"/s/trade/{trade_code}?server=https%3A%2F%2Fsrv.example.ts.net",
        )
        self.assertEqual(st_trade, 200)
        self.assertIn("text/html", headers_trade.get("content-type", ""))
        self.assertIn('property="og:title"', html_trade)
        self.assertIn('property="og:description"', html_trade)
        self.assertIn(
            '<meta property="og:image" content="https://cards.scryfall.io/normal/sol-ring.jpg">',
            html_trade,
        )
        self.assertNotIn('<script>alert("xss")</script>', html_trade)
        self.assertNotIn("<img src=x onerror=alert(1)>", html_trade)
        self.assertIn("&lt;script&gt;", html_trade)
        self.assertIn(f"trade={trade_code}", html_trade)
        self.assertIn("server=https%3A%2F%2Fsrv.example.ts.net", html_trade)

        st_404, _, _ = self._req_raw("GET", "/s/trade/NOPE99")
        self.assertEqual(st_404, 404)

        status, room = self._req(
            "POST",
            "/rooms",
            {
                "generate_token": True,
                "state": {
                    "player_count": 2,
                    "starting_life": 40,
                    "players": [
                        {
                            "name": "Bob <b>Host</b>",
                            "life": 40,
                            "commander_name": "Atraxa <script>bad()</script>",
                            "commander_image_uri": "https://cards.scryfall.io/normal/atraxa.jpg",
                        },
                        {
                            "name": "Carol",
                            "life": 40,
                        },
                    ],
                },
            },
        )
        self.assertEqual(status, 201)
        room_code = room["code"]
        room_tok = room["token"]

        st_room, html_room, headers_room = self._req_raw(
            "GET",
            f"/s/room/{room_code}?token={room_tok}&server=https%3A%2F%2Fsrv.example.ts.net",
        )
        self.assertEqual(st_room, 200)
        self.assertIn("text/html", headers_room.get("content-type", ""))
        self.assertIn(f"Mesa Ao Vivo {room_code} — 2 jogadores | MTG Vault", html_room)
        self.assertIn('property="og:title"', html_room)
        self.assertIn('property="og:description"', html_room)
        self.assertIn(
            '<meta property="og:image" content="https://cards.scryfall.io/normal/atraxa.jpg">',
            html_room,
        )
        self.assertNotIn("<script>bad()</script>", html_room)
        self.assertIn(f"room={room_code}", html_room)
        self.assertIn(f"token={room_tok}", html_room)

        st_room_404, _, _ = self._req_raw("GET", "/s/room/NOPE99")
        self.assertEqual(st_room_404, 404)


class SyncServerHardeningAndMergeTests(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self._db_path = os.path.join(self._tmp.name, "hardening_test.db")
        self._prev_db = server.DB
        self._prev_db_path = server.DB_PATH
        self._prev_secret = server.SECRET
        server.DB = server.init_db(self._db_path)
        server.create_user(server.DB, "alice", "alice_pw")
        server.create_user(server.DB, "bob", "bob_pw12")
        self._httpd = server.SyncHTTPServer(("127.0.0.1", 0), server.SyncHandler)
        self._port = self._httpd.server_address[1]
        self._thread = threading.Thread(
            target=self._httpd.serve_forever, daemon=True
        )
        self._thread.start()

    def tearDown(self) -> None:
        self._httpd.shutdown()
        self._httpd.server_close()
        self._thread.join(timeout=2)
        if server.DB is not None:
            server.DB.close()
        server.DB = self._prev_db
        server.DB_PATH = self._prev_db_path
        server.SECRET = self._prev_secret
        self._tmp.cleanup()

    def _req(
        self,
        method: str,
        path: str,
        body: dict | None = None,
        *,
        token: str | None = None,
        headers: dict[str, str] | None = None,
    ) -> tuple[int, dict]:
        conn = http.client.HTTPConnection("127.0.0.1", self._port, timeout=5)
        try:
            req_headers = {"Content-Type": "application/json"}
            if token:
                req_headers["Authorization"] = f"Bearer {token}"
            if headers:
                req_headers.update(headers)
            raw = json.dumps(body).encode("utf-8") if body is not None else None
            conn.request(method, path, body=raw, headers=req_headers)
            resp = conn.getresponse()
            text = resp.read().decode("utf-8")
            return resp.status, json.loads(text) if text else {}
        finally:
            conn.close()

    def _login(self, username: str, password: str) -> str:
        status, body = self._req(
            "POST", "/auth/login", {"username": username, "password": password}
        )
        self.assertEqual(status, 200, body)
        return body["token"]

    def test_item_level_lww_merge_across_two_devices_without_data_loss(self) -> None:
        token = self._login("alice", "alice_pw")

        # --- Decks: Device A pushes Alpha; outdated Device B pushes Beta ---
        status, res_a = self._req(
            "PUT",
            "/sync/decks",
            {
                "version": 1,
                "decks": [
                    {"name": "Alpha", "updated_at": 2000, "cards": [{"name": "Sol Ring"}]}
                ],
            },
            token=token,
        )
        self.assertEqual(status, 200)
        self.assertEqual(res_a["decks"], 1)

        # Device B hasn't pulled Alpha; pushes Beta and stale edit to Alpha (ts=1000 < 2000)
        status, res_b = self._req(
            "PUT",
            "/sync/decks",
            {
                "version": 1,
                "decks": [
                    {"name": "Alpha", "updated_at": 1000, "cards": []},
                    {"name": "Beta", "updated_at": 2500, "cards": [{"name": "Arcane Signet"}]},
                ],
            },
            token=token,
        )
        self.assertEqual(status, 200)
        self.assertEqual(res_b["decks"], 2)

        status, decks_snap = self._req("GET", "/sync/decks", token=token)
        self.assertEqual(status, 200)
        by_name = {d["name"]: d for d in decks_snap["decks"]}
        self.assertEqual(set(by_name.keys()), {"Alpha", "Beta"})
        # Alpha's newer snapshot (2000) was not overwritten by older push (1000)
        self.assertEqual(len(by_name["Alpha"]["cards"]), 1)

        # Delete Alpha via tombstone while keeping Beta
        status, _ = self._req(
            "PUT",
            "/sync/decks",
            {
                "version": 1,
                "decks": [{"name": "Beta", "updated_at": 2500, "cards": []}],
                "deleted_decks": {"alpha": 3000},
            },
            token=token,
        )
        self.assertEqual(status, 200)
        status, decks_after_del = self._req("GET", "/sync/decks", token=token)
        self.assertEqual([d["name"] for d in decks_after_del["decks"]], ["Beta"])

        # --- Collection: Device A pushes Card Alpha; Device B pushes Card Beta ---
        card_alpha = {
            "collection_name": "Pasta A",
            "scryfall_id": "alpha-1",
            "name": "Card Alpha",
            "language": "en",
            "finish": "nonfoil",
            "condition": "nm",
            "quantity": 1,
            "updated_at": 2000,
        }
        card_beta = {
            "collection_name": "Pasta B",
            "scryfall_id": "beta-1",
            "name": "Card Beta",
            "language": "en",
            "finish": "nonfoil",
            "condition": "nm",
            "quantity": 2,
            "updated_at": 2500,
        }
        status, _ = self._req(
            "PUT",
            "/sync/collection",
            {
                "version": 1,
                "collections": [{"name": "Pasta A", "updated_at": 2000}],
                "cards": [card_alpha],
            },
            token=token,
        )
        self.assertEqual(status, 200)
        status, col_res = self._req(
            "PUT",
            "/sync/collection",
            {
                "version": 1,
                "collections": [{"name": "Pasta B", "updated_at": 2500}],
                "cards": [card_beta],
            },
            token=token,
        )
        self.assertEqual(status, 200)
        self.assertEqual(col_res["cards"], 2)
        self.assertEqual(col_res["collections"], 2)

        status, col_snap = self._req("GET", "/sync/collection", token=token)
        self.assertEqual(status, 200)
        self.assertEqual(
            {c["name"] for c in col_snap["cards"]},
            {"Card Alpha", "Card Beta"},
        )
        self.assertEqual(
            {c["name"] for c in col_snap["collections"]},
            {"Pasta A", "Pasta B"},
        )

        # Tombstone deletes Card Alpha while Card Beta remains
        key_alpha = "pasta a|alpha-1|en|nonfoil|nm"
        status, _ = self._req(
            "PUT",
            "/sync/collection",
            {
                "version": 1,
                "collections": [{"name": "Pasta B"}],
                "cards": [card_beta],
                "deleted_cards": {key_alpha: 3000},
            },
            token=token,
        )
        self.assertEqual(status, 200)
        status, col_after_del = self._req("GET", "/sync/collection", token=token)
        self.assertEqual(
            [c["name"] for c in col_after_del["cards"]],
            ["Card Beta"],
        )

        # --- History: Device A pushes Match Alpha; Device B pushes Match Beta ---
        status, _ = self._req(
            "PUT",
            "/sync/history",
            {
                "version": 1,
                "revisions": [{"deck_name": "Alpha", "deck_hash": "h1"}],
                "matches": [{"played_at": 1000, "winner_name": "alice", "updated_at": 2000}],
            },
            token=token,
        )
        self.assertEqual(status, 200)
        status, hist_res = self._req(
            "PUT",
            "/sync/history",
            {
                "version": 1,
                "revisions": [
                    {"deck_name": "Alpha", "deck_hash": "h1"},
                    {"deck_name": "Beta", "deck_hash": "h2"},
                ],
                "matches": [{"played_at": 2000, "winner_name": "bob", "updated_at": 2500}],
            },
            token=token,
        )
        self.assertEqual(status, 200)
        self.assertEqual(hist_res["matches"], 2)

        status, hist_snap = self._req("GET", "/sync/history", token=token)
        self.assertEqual(status, 200)
        self.assertEqual({m["played_at"] for m in hist_snap["matches"]}, {1000, 2000})
        self.assertEqual(len(hist_snap["revisions"]), 2)

        # Tombstone deletes Match 1000 while Match 2000 remains
        status, _ = self._req(
            "PUT",
            "/sync/history",
            {
                "version": 1,
                "revisions": [],
                "matches": [{"played_at": 2000, "winner_name": "bob", "updated_at": 2500}],
                "deleted_matches": {"1000": 3000},
            },
            token=token,
        )
        self.assertEqual(status, 200)
        status, hist_after_del = self._req("GET", "/sync/history", token=token)
        self.assertEqual([m["played_at"] for m in hist_after_del["matches"]], [2000])

    def test_token_revocation_on_password_change_expiration_and_persistent_secret(self) -> None:
        old_token = self._login("alice", "alice_pw")
        status, _ = self._req("GET", "/sync/decks", token=old_token)
        self.assertEqual(status, 200)

        # Change password -> old token must fail with 401; returned token must work
        status, pw_body = self._req(
            "POST",
            "/auth/password",
            {"current_password": "alice_pw", "new_password": "alice_new_pw"},
            token=old_token,
        )
        self.assertEqual(status, 200)
        new_token = pw_body.get("token")
        self.assertTrue(isinstance(new_token, str) and len(new_token) > 10)
        self.assertNotEqual(new_token, old_token)

        status, _ = self._req("GET", "/sync/decks", token=old_token)
        self.assertEqual(status, 401)

        status, _ = self._req("GET", "/sync/decks", token=new_token)
        self.assertEqual(status, 200)

        # Expired token is rejected both by verify_token and HTTP endpoint
        expired_token = server.make_token(1, "alice", token_version=2, ttl_seconds=-5)
        self.assertIsNone(server.verify_token(expired_token))
        status, _ = self._req("GET", "/sync/decks", token=expired_token)
        self.assertEqual(status, 401)

        # Persistent secret rejects public placeholder and persists 0600 file
        secret_dir = os.path.join(self._tmp.name, "secret_persist")
        os.makedirs(secret_dir, exist_ok=True)
        db_file = os.path.join(secret_dir, "mtg_sync.db")
        err_buf = io.StringIO()
        with mock.patch.dict(
            os.environ, {"SYNC_SECRET": "troque-por-uma-chave-secreta-longa"}
        ), contextlib.redirect_stderr(err_buf):
            sec1 = server.resolve_sync_secret(db_file)
            sec2 = server.resolve_sync_secret(db_file)
        self.assertIn("SECURITY WARNING", err_buf.getvalue())
        self.assertNotEqual(sec1, "troque-por-uma-chave-secreta-longa")
        self.assertEqual(sec1, sec2)
        self.assertEqual(len(sec1), 64)
        mode = os.stat(os.path.join(secret_dir, ".sync_secret")).st_mode & 0o777
        self.assertEqual(mode, 0o600)

    def test_room_token_enforcement_and_open_room_compat(self) -> None:
        base_state = {
            "player_count": 2,
            "starting_life": 40,
            "players": [{"name": "P1", "life": 40}, {"name": "P2", "life": 40}],
        }
        # Protected room with explicit room_token
        status, created = self._req(
            "POST",
            "/rooms",
            {"state": base_state, "room_token": "segredo-da-mesa"},
        )
        self.assertEqual(status, 201)
        code = created["code"]
        self.assertNotIn("token", created)

        # Missing or wrong X-Room-Token -> 403
        status, _ = self._req("GET", f"/rooms/{code}")
        self.assertEqual(status, 403)
        status, _ = self._req(
            "PATCH",
            f"/rooms/{code}",
            {"player_index": 0, "player_patch": {"life_delta": -2}},
            headers={"X-Room-Token": "errado"},
        )
        self.assertEqual(status, 403)
        status, _ = self._req(
            "PUT",
            f"/rooms/{code}",
            {"state": base_state},
        )
        self.assertEqual(status, 403)

        # Valid X-Room-Token -> 200
        status, got = self._req(
            "GET",
            f"/rooms/{code}",
            headers={"X-Room-Token": "segredo-da-mesa"},
        )
        self.assertEqual(status, 200)
        self.assertEqual(got["code"], code)
        status, patched = self._req(
            "PATCH",
            f"/rooms/{code}",
            {"player_index": 0, "player_patch": {"life_delta": -3}},
            headers={"X-Room-Token": "segredo-da-mesa"},
        )
        self.assertEqual(status, 200)
        self.assertEqual(patched["state"]["players"][0]["life"], 37)

        # Room created with generate_token=True returns token and accepts ?token=
        status, gen_room = self._req(
            "POST",
            "/rooms",
            {"state": base_state, "generate_token": True},
        )
        self.assertEqual(status, 201)
        gen_token = gen_room.get("token")
        self.assertTrue(isinstance(gen_token, str) and len(gen_token) >= 12)
        status, _ = self._req("GET", f"/rooms/{gen_room['code']}")
        self.assertEqual(status, 403)
        status, _ = self._req(
            "GET", f"/rooms/{gen_room['code']}?token={gen_token}"
        )
        self.assertEqual(status, 200)

        # Room created without token remains accessible by code alone
        status, open_room = self._req("POST", "/rooms", {"state": base_state})
        self.assertEqual(status, 201)
        status, _ = self._req("GET", f"/rooms/{open_room['code']}")
        self.assertEqual(status, 200)

    def test_rate_limiting_trade_limits_and_proxy_ssrf_oom_protection(self) -> None:
        owner_token = self._login("alice", "alice_pw")
        status, binder = self._req(
            "PUT",
            "/trades/me",
            {
                "display_name": "Alice",
                "have": [
                    {
                        "id": "card-1",
                        "name": "Sol Ring",
                        "quantity": 2,
                    }
                ],
                "want": [],
            },
            token=owner_token,
        )
        self.assertEqual(status, 200)
        code = binder["share_code"]

        # Quantity > 99 is rejected with 400
        status, _ = self._req(
            "POST",
            f"/trades/public/{code}/interest",
            {
                "list_type": "have",
                "item_id": "card-1",
                "quantity": 100,
                "requester_name": "Visitante",
            },
        )
        self.assertEqual(status, 400)

        # Quantity > available stock (2) is clamped to 2
        status, clamped = self._req(
            "POST",
            f"/trades/public/{code}/interest",
            {
                "list_type": "have",
                "item_id": "card-1",
                "quantity": 10,
                "requester_name": "Visitante",
            },
        )
        self.assertEqual(status, 201)
        self.assertEqual(clamped["interest"]["quantity"], 2)

        # Rate limit on trade interest
        with mock.patch.object(server, "RATE_LIMIT_TRADE_INTEREST_PER_MIN", 2):
            self._httpd.rate_limiter.reset()
            for _ in range(2):
                st, _ = self._req(
                    "POST",
                    f"/trades/public/{code}/interest",
                    {
                        "list_type": "have",
                        "item_id": "card-1",
                        "quantity": 1,
                        "requester_name": "Visitante",
                    },
                )
                self.assertEqual(st, 201)
            st_429, _ = self._req(
                "POST",
                f"/trades/public/{code}/interest",
                {
                    "list_type": "have",
                    "item_id": "card-1",
                    "quantity": 1,
                    "requester_name": "Visitante",
                },
            )
            self.assertEqual(st_429, 429)

        # Rate limit on /auth/login
        with mock.patch.object(server, "RATE_LIMIT_LOGIN_PER_MIN", 3):
            self._httpd.rate_limiter.reset()
            for _ in range(3):
                st, _ = self._req(
                    "POST",
                    "/auth/login",
                    {"username": "alice", "password": "wrong"},
                )
                self.assertEqual(st, 401)
            st_429, body_429 = self._req(
                "POST",
                "/auth/login",
                {"username": "alice", "password": "wrong"},
            )
            self.assertEqual(st_429, 429)
            self.assertIn("error", body_429)

        # SSRF redirect handler blocks disallowed redirect targets
        redirector = server._SafeDeckProxyRedirectHandler()
        req = server.urllib.request.Request("https://json.edhrec.com/test.json")
        with self.assertRaises(PermissionError):
            redirector.redirect_request(
                req, None, 302, "Found", {}, "http://127.0.0.1:8090/secret"
            )

        # Oversized proxy response (> 4 MiB) returns 413
        oversized_resp = mock.MagicMock()
        oversized_resp.status = 200
        oversized_resp.headers = {"Content-Type": "application/json"}
        oversized_resp.geturl.return_value = "https://json.edhrec.com/big.json"
        oversized_resp.read.return_value = b"x" * (server.MAX_PROXY_RESPONSE_BYTES + 1)
        oversized_resp.__enter__.return_value = oversized_resp
        oversized_resp.__exit__.return_value = False
        encoded_url = server.urllib.parse.quote(
            "https://json.edhrec.com/big.json", safe=""
        )
        with mock.patch.object(
            server.urllib.request, "urlopen", return_value=oversized_resp
        ):
            st_413, body_413 = self._req(
                "GET", f"/proxy/deck?url={encoded_url}", token=owner_token
            )
        self.assertEqual(st_413, 413)
        self.assertIn("error", body_413)

    def test_perform_db_backup_creates_valid_wal_backup_and_enforces_retention(self) -> None:
        self.assertIsNone(server.perform_db_backup(server.DB, ":memory:"))

        backup_dir = os.path.join(self._tmp.name, "backups")
        os.makedirs(backup_dir, exist_ok=True)
        for old_name in (
            "mtg_sync_20250101.db",
            "mtg_sync_20250102.db",
            "mtg_sync_20250103.db",
        ):
            with open(os.path.join(backup_dir, old_name), "wb") as fh:
                fh.write(b"old")

        backup_path = server.perform_db_backup(server.DB, self._db_path, keep=2)
        self.assertIsNotNone(backup_path)
        self.assertTrue(os.path.isfile(backup_path))

        # Verify backup integrity and data
        bconn = sqlite3.connect(backup_path)
        try:
            users = {
                r[0]
                for r in bconn.execute("SELECT username FROM users").fetchall()
            }
            self.assertEqual(users, {"alice", "bob"})
        finally:
            bconn.close()

        remaining = sorted(
            f for f in os.listdir(backup_dir) if f.startswith("mtg_sync_") and f.endswith(".db")
        )
        self.assertEqual(len(remaining), 2)
        self.assertIn(os.path.basename(backup_path), remaining)
        self.assertIn("mtg_sync_20250103.db", remaining)


class SyncServerStage1SecurityTests(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self._db_path = os.path.join(self._tmp.name, "stage1_test.db")
        self._prev_db = server.DB
        self._prev_db_path = server.DB_PATH
        self._prev_secret = server.SECRET
        server.DB = server.init_db(self._db_path)
        self._httpd = server.SyncHTTPServer(("127.0.0.1", 0), server.SyncHandler)
        self._port = self._httpd.server_address[1]
        self._thread = threading.Thread(
            target=self._httpd.serve_forever, daemon=True
        )
        self._thread.start()

    def tearDown(self) -> None:
        self._httpd.shutdown()
        self._httpd.server_close()
        self._thread.join(timeout=2)
        if server.DB is not None:
            server.DB.close()
        server.DB = self._prev_db
        server.DB_PATH = self._prev_db_path
        server.SECRET = self._prev_secret
        self._tmp.cleanup()

    def _req(
        self,
        method: str,
        path: str,
        body: dict | None = None,
        *,
        token: str | None = None,
        headers: dict[str, str] | None = None,
    ) -> tuple[int, dict, dict[str, str]]:
        conn = http.client.HTTPConnection("127.0.0.1", self._port, timeout=5)
        try:
            req_headers = {"Content-Type": "application/json"}
            if token:
                req_headers["Authorization"] = f"Bearer {token}"
            if headers:
                req_headers.update(headers)
            raw = json.dumps(body).encode("utf-8") if body is not None else None
            conn.request(method, path, body=raw, headers=req_headers)
            resp = conn.getresponse()
            resp_headers = {k.lower(): v for k, v in resp.getheaders()}
            text = resp.read().decode("utf-8")
            return resp.status, (json.loads(text) if text else {}), resp_headers
        finally:
            conn.close()

    def test_cors_allowlist_and_safe_defaults(self) -> None:
        with mock.patch.object(server, "CORS_ALLOWED_ORIGINS", []):
            st, _, hdrs = self._req(
                "OPTIONS", "/health", headers={"Origin": "http://localhost:8090"}
            )
            self.assertEqual(st, 200)
            self.assertEqual(
                hdrs.get("access-control-allow-origin"), "http://localhost:8090"
            )
            self.assertIn("Origin", hdrs.get("vary", ""))

            st, _, hdrs = self._req(
                "GET",
                "/health",
                headers={
                    "Origin": "https://vault.lan:8443",
                    "Host": "vault.lan:8443",
                },
            )
            self.assertEqual(st, 200)
            self.assertEqual(
                hdrs.get("access-control-allow-origin"), "https://vault.lan:8443"
            )

            st, _, hdrs = self._req(
                "GET", "/health", headers={"Origin": "https://evil.example.com"}
            )
            self.assertEqual(st, 200)
            self.assertIsNone(hdrs.get("access-control-allow-origin"))

        with mock.patch.object(
            server, "CORS_ALLOWED_ORIGINS", ["https://app.example.com"]
        ):
            st, _, hdrs = self._req(
                "GET", "/health", headers={"Origin": "https://app.example.com"}
            )
            self.assertEqual(st, 200)
            self.assertEqual(
                hdrs.get("access-control-allow-origin"), "https://app.example.com"
            )

            st, _, hdrs = self._req(
                "GET", "/health", headers={"Origin": "http://localhost:8090"}
            )
            self.assertEqual(st, 200)
            self.assertIsNone(hdrs.get("access-control-allow-origin"))

    def test_require_auth_for_tools_default_true(self) -> None:
        self.assertTrue(server.REQUIRE_AUTH_FOR_TOOLS)
        st_proxy, _, _ = self._req(
            "GET", "/proxy/deck?url=https%3A%2F%2Fjson.edhrec.com%2Ftest.json"
        )
        self.assertEqual(st_proxy, 401)

        st_ocr_multi, _, _ = self._req(
            "POST", "/ocr/multi-cards", {"image_base64": "aGVsbG8="}
        )
        self.assertEqual(st_ocr_multi, 401)

        st_ocr_scan, _, _ = self._req(
            "POST", "/ocr/scan", {"image_base64": "aGVsbG8="}
        )
        self.assertEqual(st_ocr_scan, 401)

    def test_password_min_length_enforced_everywhere(self) -> None:
        with self.assertRaises(ValueError):
            server.create_user(server.DB, "shorty", "1234567")

        server.create_user(server.DB, "valid_user", "valid_pass_8")
        with self.assertRaises(ValueError):
            server.reset_password(server.DB, "valid_user", "short7")

        with mock.patch.object(server, "ALLOW_REGISTRATION", True):
            st_reg, body_reg, _ = self._req(
                "POST",
                "/auth/register",
                {"username": "newuser", "password": "abc"},
            )
            self.assertEqual(st_reg, 400)
            self.assertIn("8", body_reg["error"])

        _, login_body, _ = self._req(
            "POST",
            "/auth/login",
            {"username": "valid_user", "password": "valid_pass_8"},
        )
        token = login_body["token"]
        st_pw, body_pw, _ = self._req(
            "POST",
            "/auth/password",
            {"current_password": "valid_pass_8", "new_password": "short"},
            token=token,
        )
        self.assertEqual(st_pw, 400)
        self.assertIn("8", body_pw["error"])

    def test_register_and_password_rate_limits_and_trusted_proxy(self) -> None:
        with (
            mock.patch.object(server, "ALLOW_REGISTRATION", True),
            mock.patch.object(server, "RATE_LIMIT_REGISTER_PER_MIN", 2),
        ):
            self._httpd.rate_limiter.reset()
            for i in range(2):
                st, _, _ = self._req(
                    "POST",
                    "/auth/register",
                    {"username": f"reguser{i}", "password": "strong_pass_1"},
                )
                self.assertEqual(st, 201)
            st_429, _, _ = self._req(
                "POST",
                "/auth/register",
                {"username": "reguser_over", "password": "strong_pass_1"},
            )
            self.assertEqual(st_429, 429)

            # Trusted proxy (127.0.0.1) honors X-Forwarded-For for rate limit bucket
            st_xff, _, _ = self._req(
                "POST",
                "/auth/register",
                {"username": "reguser_xff", "password": "strong_pass_1"},
                headers={"X-Forwarded-For": "203.0.113.42"},
            )
            self.assertEqual(st_xff, 201)

        # Untrusted peer ignores X-Forwarded-For
        with (
            mock.patch.object(server, "ALLOW_REGISTRATION", True),
            mock.patch.object(server, "RATE_LIMIT_REGISTER_PER_MIN", 1),
            mock.patch.object(server, "TRUSTED_PROXY_IPS", frozenset()),
        ):
            self._httpd.rate_limiter.reset()
            st_1, _, _ = self._req(
                "POST",
                "/auth/register",
                {"username": "untrusted1", "password": "strong_pass_1"},
                headers={"X-Forwarded-For": "198.51.100.1"},
            )
            self.assertEqual(st_1, 201)
            st_2, _, _ = self._req(
                "POST",
                "/auth/register",
                {"username": "untrusted2", "password": "strong_pass_1"},
                headers={"X-Forwarded-For": "198.51.100.2"},
            )
            self.assertEqual(st_2, 429)

        # Rate limit on /auth/password
        server.create_user(server.DB, "pwuser", "initial_pass_1")
        _, login_body, _ = self._req(
            "POST",
            "/auth/login",
            {"username": "pwuser", "password": "initial_pass_1"},
        )
        tok = login_body["token"]
        with mock.patch.object(server, "RATE_LIMIT_PASSWORD_PER_MIN", 2):
            self._httpd.rate_limiter.reset()
            for _ in range(2):
                st, _, _ = self._req(
                    "POST",
                    "/auth/password",
                    {"current_password": "wrong_pass", "new_password": "new_pass_123"},
                    token=tok,
                )
                self.assertEqual(st, 401)
            st_pw_429, _, _ = self._req(
                "POST",
                "/auth/password",
                {"current_password": "wrong_pass", "new_password": "new_pass_123"},
                token=tok,
            )
            self.assertEqual(st_pw_429, 429)

    def test_per_username_failed_login_lockout(self) -> None:
        server.create_user(server.DB, "target_user", "correct_pass_1")
        server.create_user(server.DB, "other_user", "correct_pass_2")
        with (
            mock.patch.object(server, "RATE_LIMIT_LOGIN_PER_MIN", 50),
            mock.patch.object(server, "LOGIN_MAX_FAILURES", 3),
            mock.patch.object(server, "LOGIN_LOCKOUT_BASE_SECONDS", 30.0),
        ):
            self._httpd.rate_limiter.reset()
            self._httpd.login_backoff.reset()
            for _ in range(3):
                st, _, _ = self._req(
                    "POST",
                    "/auth/login",
                    {"username": "target_user", "password": "wrong_pass"},
                )
                self.assertEqual(st, 401)

            # Locked even with correct password
            st_locked, body_locked, _ = self._req(
                "POST",
                "/auth/login",
                {"username": "target_user", "password": "correct_pass_1"},
            )
            self.assertEqual(st_locked, 429)
            self.assertGreater(body_locked.get("retry_after", 0), 0)

            # Another user is unaffected
            st_other, _, _ = self._req(
                "POST",
                "/auth/login",
                {"username": "other_user", "password": "correct_pass_2"},
            )
            self.assertEqual(st_other, 200)

    def test_refresh_token_and_logout_lifecycle(self) -> None:
        self.assertEqual(server.TOKEN_TTL_SECONDS, 3600)
        with mock.patch.object(server, "ALLOW_REGISTRATION", True):
            st_reg, reg_body, _ = self._req(
                "POST",
                "/auth/register",
                {
                    "username": "session_user",
                    "password": "session_pass_1",
                    "device": "unit-test",
                },
            )
            self.assertEqual(st_reg, 201)
            self.assertIn("refresh_token", reg_body)
            rt1 = reg_body["refresh_token"]

        # Refresh token is stored as SHA-256 hash, not plaintext
        row = server.DB.execute(
            "SELECT token_hash, username, device, revoked FROM refresh_tokens WHERE username = ?",
            ("session_user",),
        ).fetchone()
        self.assertIsNotNone(row)
        self.assertEqual(row[0], server._hash_refresh_token(rt1))
        self.assertNotEqual(row[0], rt1)
        self.assertEqual(row[2], "unit-test")
        self.assertEqual(row[3], 0)

        # /auth/refresh rotates refresh_token and returns new access token
        st_ref, ref_body, _ = self._req(
            "POST", "/auth/refresh", {"refresh_token": rt1}
        )
        self.assertEqual(st_ref, 200)
        rt2 = ref_body["refresh_token"]
        access2 = ref_body["token"]
        self.assertNotEqual(rt2, rt1)

        # Old refresh_token cannot be reused
        st_reuse, _, _ = self._req(
            "POST", "/auth/refresh", {"refresh_token": rt1}
        )
        self.assertEqual(st_reuse, 401)

        # Access token works before logout
        st_decks_ok, _, _ = self._req("GET", "/sync/decks", token=access2)
        self.assertEqual(st_decks_ok, 200)

        # /auth/logout revokes refresh_token and increments token_version
        st_out, out_body, _ = self._req(
            "POST",
            "/auth/logout",
            {"refresh_token": rt2},
            token=access2,
        )
        self.assertEqual(st_out, 200)
        self.assertTrue(out_body["ok"])

        # Access token is immediately invalidated
        st_decks_401, _, _ = self._req("GET", "/sync/decks", token=access2)
        self.assertEqual(st_decks_401, 401)

        # Revoked refresh_token is rejected on /auth/refresh
        st_ref_401, _, _ = self._req(
            "POST", "/auth/refresh", {"refresh_token": rt2}
        )
        self.assertEqual(st_ref_401, 401)

        # Login issues new tokens; logout with refresh_token only also revokes
        _, login_body, _ = self._req(
            "POST",
            "/auth/login",
            {"username": "session_user", "password": "session_pass_1"},
        )
        rt3 = login_body["refresh_token"]
        st_out2, _, _ = self._req(
            "POST", "/auth/logout", {"refresh_token": rt3}
        )
        self.assertEqual(st_out2, 200)
        st_ref_401_2, _, _ = self._req(
            "POST", "/auth/refresh", {"refresh_token": rt3}
        )
        self.assertEqual(st_ref_401_2, 401)


class SyncServerArchidektIntegrationTests(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self._db_path = os.path.join(self._tmp.name, "test.db")
        self._prev_db = server.DB
        self._prev_allow_reg = server.ALLOW_REGISTRATION
        self._prev_archidekt_secret = server.ARCHIDEKT_KEY_SECRET
        self._prev_opener = server.ARCHIDEKT_HTTP_OPENER
        server.ALLOW_REGISTRATION = True
        server.ARCHIDEKT_KEY_SECRET = server.resolve_archidekt_secret(self._db_path)
        server.DB = server.init_db(self._db_path)
        self._httpd = server.SyncHTTPServer(("127.0.0.1", 0), server.SyncHandler)
        self._port = self._httpd.server_address[1]
        self._thread = threading.Thread(
            target=self._httpd.serve_forever, daemon=True
        )
        self._thread.start()

    def tearDown(self) -> None:
        self._httpd.shutdown()
        self._httpd.server_close()
        self._thread.join(timeout=2)
        if server.DB is not None:
            server.DB.close()
        server.DB = self._prev_db
        server.ALLOW_REGISTRATION = self._prev_allow_reg
        server.ARCHIDEKT_KEY_SECRET = self._prev_archidekt_secret
        server.ARCHIDEKT_HTTP_OPENER = self._prev_opener
        self._tmp.cleanup()

    def _req(
        self,
        method: str,
        path: str,
        body: dict | None = None,
        token: str | None = None,
    ) -> tuple[int, dict]:
        conn = http.client.HTTPConnection("127.0.0.1", self._port, timeout=5)
        try:
            headers = {"Content-Type": "application/json"}
            if token:
                headers["Authorization"] = f"Bearer {token}"
            raw = json.dumps(body).encode("utf-8") if body is not None else None
            conn.request(method, path, body=raw, headers=headers)
            resp = conn.getresponse()
            text = resp.read().decode("utf-8")
            return resp.status, (json.loads(text) if text else {})
        finally:
            conn.close()

    def _register_user(self, username: str = "arch_user") -> str:
        st, body = self._req(
            "POST",
            "/auth/register",
            {"username": username, "password": "strong_password_1"},
        )
        self.assertEqual(st, 201)
        return body["token"]

    def test_connect_status_disconnect_and_encryption_at_rest(self) -> None:
        # Unauthenticated requests rejected
        self.assertEqual(self._req("GET", "/integrations/archidekt/status")[0], 401)
        self.assertEqual(
            self._req(
                "POST",
                "/integrations/archidekt/connect",
                {"token": "raw-secret-jwt", "archidekt_username": "planeswalker"},
            )[0],
            401,
        )
        self.assertEqual(
            self._req("DELETE", "/integrations/archidekt/connect")[0], 401
        )

        token = self._register_user()

        # Secret file created with 0o600 and distinct from SYNC_SECRET
        secret_file = os.path.join(self._tmp.name, ".archidekt_secret")
        self.assertTrue(os.path.isfile(secret_file))
        self.assertEqual(os.stat(secret_file).st_mode & 0o777, 0o600)
        self.assertNotEqual(server.ARCHIDEKT_KEY_SECRET, server.SECRET)

        # Initially disconnected
        st, status_body = self._req(
            "GET", "/integrations/archidekt/status", token=token
        )
        self.assertEqual(st, 200)
        self.assertFalse(status_body["connected"])
        self.assertIsNone(status_body["archidekt_username"])

        # Connect
        raw_archidekt_token = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.archidekt-secret"
        st, conn_body = self._req(
            "POST",
            "/integrations/archidekt/connect",
            {"token": raw_archidekt_token, "archidekt_username": "skity_mtg"},
            token=token,
        )
        self.assertEqual(st, 200)
        self.assertTrue(conn_body["connected"])
        self.assertEqual(conn_body["archidekt_username"], "skity_mtg")
        self.assertNotIn(raw_archidekt_token, json.dumps(conn_body))

        # Verify encryption at rest in SQLite
        row = server.DB.execute(
            "SELECT archidekt_username, encrypted_token FROM user_integrations WHERE provider = 'archidekt'"
        ).fetchone()
        self.assertIsNotNone(row)
        self.assertEqual(row[0], "skity_mtg")
        self.assertNotIn(raw_archidekt_token, row[1])
        self.assertTrue(row[1].startswith("v1:"))
        self.assertEqual(
            server.decrypt_integration_token(row[1]), raw_archidekt_token
        )
        # Tampered ciphertext fails HMAC verification
        parts = row[1].split(":")
        tampered = f"{parts[0]}:{parts[1]}:{parts[2]}:AAAA"
        self.assertIsNone(server.decrypt_integration_token(tampered))

        # Status returns connected without exposing token
        st, status_body2 = self._req(
            "GET", "/integrations/archidekt/status", token=token
        )
        self.assertEqual(st, 200)
        self.assertTrue(status_body2["connected"])
        self.assertEqual(status_body2["archidekt_username"], "skity_mtg")
        self.assertNotIn("token", status_body2)

        # Disconnect removes row
        st, del_body = self._req(
            "DELETE", "/integrations/archidekt/connect", token=token
        )
        self.assertEqual(st, 200)
        self.assertFalse(del_body["connected"])
        st, status_body3 = self._req(
            "GET", "/integrations/archidekt/status", token=token
        )
        self.assertEqual(st, 200)
        self.assertFalse(status_body3["connected"])

    def test_authenticated_deck_push_uses_decrypted_token(self) -> None:
        token = self._register_user("push_user")

        # Pushing before connecting returns 400
        st_no_conn, _ = self._req(
            "POST",
            "/integrations/archidekt/decks/987654/push",
            {"cards": [{"name": "Sol Ring", "quantity": 1}]},
            token=token,
        )
        self.assertEqual(st_no_conn, 400)

        # Connect integration
        raw_archidekt_token = "archidekt-live-token-xyz"
        self._req(
            "POST",
            "/integrations/archidekt/connect",
            {"token": raw_archidekt_token, "archidekt_username": "push_user"},
            token=token,
        )

        # Invalid deck id rejected
        st_bad_id, _ = self._req(
            "POST",
            "/integrations/archidekt/decks/not-a-number/push",
            {"cards": []},
            token=token,
        )
        self.assertEqual(st_bad_id, 400)

        captured: dict = {}

        class _FakeResponse:
            status = 200

            def __enter__(self):
                return self

            def __exit__(self, exc_type, exc, tb):
                return False

            def read(self, n=-1):
                return json.dumps(
                    {"id": 987654, "updatedAt": "2026-12-29T14:00:00Z"}
                ).encode("utf-8")

        def _fake_opener(req, timeout=12):
            captured["url"] = req.full_url
            captured["method"] = req.get_method()
            captured["auth"] = req.get_header("Authorization")
            captured["body"] = json.loads(req.data.decode("utf-8"))
            captured["timeout"] = timeout
            return _FakeResponse()

        server.ARCHIDEKT_HTTP_OPENER = _fake_opener

        payload = {
            "name": "Atraxa Sync",
            "cards": [{"name": "Sol Ring", "quantity": 1, "zone": "mainboard"}],
        }
        st_push, push_body = self._req(
            "POST",
            "/integrations/archidekt/decks/987654/push",
            payload,
            token=token,
        )
        self.assertEqual(st_push, 200)
        self.assertTrue(push_body["ok"])
        self.assertEqual(push_body["deck_id"], "987654")
        self.assertEqual(push_body["upstream_status"], 200)
        self.assertNotIn(raw_archidekt_token, json.dumps(push_body))

        self.assertEqual(
            captured["url"], "https://archidekt.com/api/decks/987654/"
        )
        self.assertEqual(captured["method"], "PATCH")
        self.assertEqual(captured["auth"], f"JWT {raw_archidekt_token}")
        self.assertEqual(captured["body"], payload)


class SyncServerEmailAndRecoveryTests(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self._db_path = os.path.join(self._tmp.name, "test.db")
        self._prev_db = server.DB
        self._prev_allow_reg = server.ALLOW_REGISTRATION
        self._prev_email_sender = server.EMAIL_SENDER
        self._prev_smtp_host = server.SMTP_HOST
        server.DB = server.init_db(self._db_path)
        server.ALLOW_REGISTRATION = True
        server.EMAIL_SENDER = None
        server.SMTP_HOST = ""
        self._httpd = server.SyncHTTPServer(("127.0.0.1", 0), server.SyncHandler)
        self._port = self._httpd.server_address[1]
        self._thread = threading.Thread(
            target=self._httpd.serve_forever, daemon=True
        )
        self._thread.start()

    def tearDown(self) -> None:
        self._httpd.shutdown()
        self._httpd.server_close()
        self._thread.join(timeout=2)
        if server.DB is not None:
            server.DB.close()
        server.DB = self._prev_db
        server.ALLOW_REGISTRATION = self._prev_allow_reg
        server.EMAIL_SENDER = self._prev_email_sender
        server.SMTP_HOST = self._prev_smtp_host
        self._tmp.cleanup()

    def _req(
        self,
        method: str,
        path: str,
        body: dict | None = None,
        token: str | None = None,
    ) -> tuple[int, dict]:
        conn = http.client.HTTPConnection("127.0.0.1", self._port, timeout=5)
        try:
            headers = {"Content-Type": "application/json"}
            if token:
                headers["Authorization"] = f"Bearer {token}"
            raw = json.dumps(body).encode("utf-8") if body is not None else None
            conn.request(method, path, body=raw, headers=headers)
            resp = conn.getresponse()
            text = resp.read().decode("utf-8")
            return resp.status, (json.loads(text) if text else {})
        finally:
            conn.close()

    def _extract_code(self, body_text: str) -> str:
        import re

        m = re.search(r"\b(\d{6})\b", body_text)
        self.assertIsNotNone(m, f"Expected 6-digit code in: {body_text}")
        return m.group(1)

    def test_smtp_not_configured_returns_503(self) -> None:
        st_reg, reg = self._req(
            "POST",
            "/auth/register",
            {"username": "nosmtp", "password": "Password123!"},
        )
        self.assertEqual(st_reg, 201)
        st_req, req_body = self._req(
            "POST",
            "/auth/email/request-verification",
            {"email": "user@example.com"},
            token=reg["token"],
        )
        self.assertEqual(st_req, 503)
        self.assertIn("SMTP", req_body["error"])

        st_forgot, forgot_body = self._req(
            "POST",
            "/auth/password/forgot",
            {"identifier": "nosmtp"},
        )
        self.assertEqual(st_forgot, 503)
        self.assertIn("SMTP", forgot_body["error"])

    def test_email_verification_and_login_refresh_fields(self) -> None:
        sent_emails: list[tuple[str, str, str]] = []
        server.EMAIL_SENDER = lambda to, subj, body: sent_emails.append((to, subj, body))

        st_reg, reg = self._req(
            "POST",
            "/auth/register",
            {"username": "alice", "password": "Password123!"},
        )
        self.assertEqual(st_reg, 201)
        self.assertFalse(reg["email_verified"])
        self.assertIsNone(reg["email"])

        st_login, login_body = self._req(
            "POST",
            "/auth/login",
            {"username": "alice", "password": "Password123!"},
        )
        self.assertEqual(st_login, 200)
        self.assertFalse(login_body["email_verified"])
        self.assertIsNone(login_body["email"])

        # Invalid email rejected
        st_bad_email, _ = self._req(
            "POST",
            "/auth/email/request-verification",
            {"email": "not-an-email"},
            token=login_body["token"],
        )
        self.assertEqual(st_bad_email, 400)

        # Request verification code
        st_req, req_body = self._req(
            "POST",
            "/auth/email/request-verification",
            {"email": "Alice@Example.com"},
            token=login_body["token"],
        )
        self.assertEqual(st_req, 200)
        self.assertTrue(req_body["ok"])
        self.assertEqual(req_body["email"], "alice@example.com")
        self.assertEqual(len(sent_emails), 1)
        code = self._extract_code(sent_emails[0][2])

        # Wrong code fails
        st_wrong, _ = self._req(
            "POST",
            "/auth/email/confirm",
            {"email": "alice@example.com", "code": "000000"},
            token=login_body["token"],
        )
        if code != "000000":
            self.assertEqual(st_wrong, 400)

        # Confirm with valid code
        st_ok, ok_body = self._req(
            "POST",
            "/auth/email/confirm",
            {"email": "alice@example.com", "code": code},
            token=login_body["token"],
        )
        self.assertEqual(st_ok, 200)
        self.assertTrue(ok_body["email_verified"])
        self.assertEqual(ok_body["email"], "alice@example.com")

        # Re-using same code fails
        st_reuse, _ = self._req(
            "POST",
            "/auth/email/confirm",
            {"email": "alice@example.com", "code": code},
            token=login_body["token"],
        )
        self.assertEqual(st_reuse, 400)

        # Login & refresh now reflect verified email
        st_login2, login2 = self._req(
            "POST",
            "/auth/login",
            {"username": "alice", "password": "Password123!"},
        )
        self.assertEqual(st_login2, 200)
        self.assertTrue(login2["email_verified"])
        self.assertEqual(login2["email"], "alice@example.com")

        st_ref, ref_body = self._req(
            "POST",
            "/auth/refresh",
            {"refresh_token": login2["refresh_token"]},
        )
        self.assertEqual(st_ref, 200)
        self.assertTrue(ref_body["email_verified"])
        self.assertEqual(ref_body["email"], "alice@example.com")

        # Another user cannot claim the same verified email
        _, bob_reg = self._req(
            "POST",
            "/auth/register",
            {"username": "bob", "password": "Password123!"},
        )
        st_dup, _ = self._req(
            "POST",
            "/auth/email/request-verification",
            {"email": "alice@example.com"},
            token=bob_reg["token"],
        )
        self.assertEqual(st_dup, 409)

    def test_expired_email_code_rejected(self) -> None:
        sent_emails: list[tuple[str, str, str]] = []
        server.EMAIL_SENDER = lambda to, subj, body: sent_emails.append((to, subj, body))

        _, reg = self._req(
            "POST",
            "/auth/register",
            {"username": "expuser", "password": "Password123!"},
        )
        st_req, _ = self._req(
            "POST",
            "/auth/email/request-verification",
            {"email": "exp@example.com"},
            token=reg["token"],
        )
        self.assertEqual(st_req, 200)
        code = self._extract_code(sent_emails[0][2])

        with server.DB_LOCK:
            server.DB.execute(
                "UPDATE email_codes SET expires_at = ? WHERE target_email = ?",
                (int(time.time()) - 10, "exp@example.com"),
            )
            server.DB.commit()

        st_conf, _ = self._req(
            "POST",
            "/auth/email/confirm",
            {"email": "exp@example.com", "code": code},
            token=reg["token"],
        )
        self.assertEqual(st_conf, 400)

    def test_password_forgot_and_reset_flow(self) -> None:
        sent_emails: list[tuple[str, str, str]] = []
        server.EMAIL_SENDER = lambda to, subj, body: sent_emails.append((to, subj, body))

        # Create user with must_change_password=1 and verify email
        uid = server.create_user(
            server.DB, "carol", "TempPass123!", must_change_password=True
        )

        _, login1 = self._req(
            "POST",
            "/auth/login",
            {"username": "carol", "password": "TempPass123!"},
        )
        self.assertTrue(login1["must_change_password"])

        # Unknown user still returns generic 200 without sending email
        st_unk, _ = self._req(
            "POST",
            "/auth/password/forgot",
            {"identifier": "nonexistent_user"},
        )
        self.assertEqual(st_unk, 200)
        self.assertEqual(len(sent_emails), 0)

        # Unverified user returns generic 200 without sending email
        st_unver, _ = self._req(
            "POST",
            "/auth/password/forgot",
            {"identifier": "carol"},
        )
        self.assertEqual(st_unver, 200)
        self.assertEqual(len(sent_emails), 0)

        # Verify carol's email
        self._req(
            "POST",
            "/auth/email/request-verification",
            {"email": "carol@example.com"},
            token=login1["token"],
        )
        vcode = self._extract_code(sent_emails[-1][2])
        self._req(
            "POST",
            "/auth/email/confirm",
            {"email": "carol@example.com", "code": vcode},
            token=login1["token"],
        )

        # Forgot password by email
        st_forgot, _ = self._req(
            "POST",
            "/auth/password/forgot",
            {"identifier": "Carol@Example.com"},
        )
        self.assertEqual(st_forgot, 200)
        self.assertEqual(len(sent_emails), 2)
        rcod = self._extract_code(sent_emails[-1][2])

        # Weak password rejected
        st_weak, _ = self._req(
            "POST",
            "/auth/password/reset",
            {"identifier": "carol", "code": rcod, "new_password": "123"},
        )
        self.assertEqual(st_weak, 400)

        # Wrong code rejected
        if rcod != "999999":
            st_bad_code, _ = self._req(
                "POST",
                "/auth/password/reset",
                {
                    "identifier": "carol",
                    "code": "999999",
                    "new_password": "NewStrongPassword1!",
                },
            )
            self.assertEqual(st_bad_code, 400)

        # Valid reset succeeds, clears must_change_password, revokes tokens
        st_reset, reset_body = self._req(
            "POST",
            "/auth/password/reset",
            {
                "identifier": "carol@example.com",
                "code": rcod,
                "new_password": "NewStrongPassword1!",
            },
        )
        self.assertEqual(st_reset, 200)
        self.assertTrue(reset_body["ok"])

        # Old access token & refresh token are invalidated
        st_decks, _ = self._req("GET", "/sync/decks", token=login1["token"])
        self.assertEqual(st_decks, 401)
        st_ref, _ = self._req(
            "POST",
            "/auth/refresh",
            {"refresh_token": login1["refresh_token"]},
        )
        self.assertEqual(st_ref, 401)

        # Old password fails, new password succeeds and must_change_password is False
        st_old_pw, _ = self._req(
            "POST",
            "/auth/login",
            {"username": "carol", "password": "TempPass123!"},
        )
        self.assertEqual(st_old_pw, 401)

        st_new_pw, login2 = self._req(
            "POST",
            "/auth/login",
            {"username": "carol", "password": "NewStrongPassword1!"},
        )
        self.assertEqual(st_new_pw, 200)
        self.assertFalse(login2["must_change_password"])
        self.assertTrue(login2["email_verified"])
        self.assertGreater(uid, 0)


if __name__ == "__main__":
    unittest.main()
