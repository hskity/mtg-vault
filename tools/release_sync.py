#!/usr/bin/env python3
"""Pipeline obrigatório de sincronia para toda atualização do MTG Vault.

Garante que:
1. O contrato de protocolo entre app (sync_client.dart) e servidor (server.py) coincide.
2. O servidor local passa no teste de fumaça (/health, /auth, /sync/*, /rooms).
3. O servidor Sync no CasaOS (192.168.15.4:8090) é atualizado com backup prévio via SSH/SCP
   e validado em /health ANTES de qualquer build de APK.
4. O APK release é gerado (e instalado via ADB opcionalmente) apenas com tudo sincronizado.
5. O status do Git é auditado para não deixar alterações fora do repositório central.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SERVER_PY = ROOT / "deploy" / "sync_server" / "server.py"
SYNC_CLIENT_DART = ROOT / "lib" / "data" / "sync_client.dart"
ENV_SCRIPT = Path("/home/skity/Documents/Codex/2026-10-22/p/work/mtg-env.sh")
REMOTE_SERVER_PATH = "/DATA/AppData/mtg-vault-sync/server.py"
CONTAINER_NAME = "mtg-vault-sync"


def log(step: str, msg: str) -> None:
    print(f"[{step}] {msg}", flush=True)


def parse_local_contract() -> tuple[int, list[str]]:
    server_src = SERVER_PY.read_text(encoding="utf-8")
    client_src = SYNC_CLIENT_DART.read_text(encoding="utf-8")

    m_srv_ver = re.search(r"PROTOCOL_VERSION\s*=\s*(\d+)", server_src)
    m_cli_ver = re.search(r"requiredProtocolVersion\s*=\s*(\d+)", client_src)
    if not m_srv_ver or not m_cli_ver:
        raise RuntimeError("Não foi possível ler PROTOCOL_VERSION em server.py ou sync_client.dart.")
    srv_ver = int(m_srv_ver.group(1))
    cli_ver = int(m_cli_ver.group(1))
    if srv_ver != cli_ver:
        raise RuntimeError(
            f"Contrato divergente: server.py={srv_ver} vs sync_client.dart={cli_ver}."
        )

    m_srv_feat = re.search(r"SERVER_FEATURES\s*=\s*\[([^\]]+)\]", server_src)
    m_cli_feat = re.search(r"requiredFeatures\s*=\s*\[([^\]]+)\]", client_src, re.S)
    if not m_srv_feat or not m_cli_feat:
        raise RuntimeError("Não foi possível ler features em server.py ou sync_client.dart.")
    srv_feat = re.findall(r"['\"]([^'\"]+)['\"]", m_srv_feat.group(1))
    cli_feat = re.findall(r"['\"]([^'\"]+)['\"]", m_cli_feat.group(1))
    missing_in_server = [f for f in cli_feat if f not in srv_feat]
    if missing_in_server:
        raise RuntimeError(
            f"Features exigidas pelo app ausentes no server.py: {missing_in_server}"
        )
    log("CONTRATO", f"OK — protocolo v{srv_ver}, features={srv_feat}")
    return srv_ver, srv_feat


def smoke_test_local_server(expected_ver: int, expected_features: list[str]) -> None:
    log("TESTE-SERVER", "Validando endpoints locais (/health, /auth, /sync/*, /rooms)...")
    port = 18199
    with tempfile.TemporaryDirectory() as tmp:
        db_path = os.path.join(tmp, "smoke.db")
        env = os.environ.copy()
        env["SYNC_DB_PATH"] = db_path
        env["PORT"] = str(port)
        subprocess.run(
            [sys.executable, str(SERVER_PY), "--create-user", "ci", "secret"],
            env=env,
            check=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
        proc = subprocess.Popen(
            [sys.executable, str(SERVER_PY)],
            env=env,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
        try:
            base = f"http://127.0.0.1:{port}"
            for _ in range(25):
                try:
                    with urllib.request.urlopen(f"{base}/health", timeout=1) as r:
                        health = json.loads(r.read().decode())
                    break
                except Exception:
                    time.sleep(0.15)
            else:
                raise RuntimeError("Servidor local não subiu no teste de fumaça.")

            assert health.get("ok") is True, health
            assert health.get("protocol_version") == expected_ver, health
            for feat in expected_features:
                assert feat in health.get("features", []), (feat, health)

            def req_json(method: str, path: str, body: dict | None = None, token: str | None = None) -> dict:
                headers = {"Content-Type": "application/json"}
                if token:
                    headers["Authorization"] = f"Bearer {token}"
                data = json.dumps(body).encode("utf-8") if body is not None else None
                req = urllib.request.Request(f"{base}{path}", data=data, headers=headers, method=method)
                with urllib.request.urlopen(req, timeout=5) as resp:
                    return json.loads(resp.read().decode("utf-8"))

            try:
                req_json("POST", "/auth/register", {"username": "intruder", "password": "secret"})
                raise AssertionError("Cadastro público deveria retornar 403 por padrão.")
            except urllib.error.HTTPError as err:
                assert err.code == 403, err.code

            auth = req_json("POST", "/auth/login", {"username": "ci", "password": "secret"})
            token = auth["token"]

            req_json("PUT", "/sync/decks", {"version": 1, "decks": [{"name": "Test"}]}, token)
            req_json("PUT", "/sync/history", {"version": 1, "revisions": [], "matches": []}, token)
            req_json(
                "PUT",
                "/sync/collection",
                {"version": 1, "collections": [{"name": "Minha coleção"}], "cards": []},
                token,
            )
            col = req_json("GET", "/sync/collection", token=token)
            assert len(col["collections"]) == 1, col

            room = req_json("POST", "/rooms", {"state": {"player_count": 4, "players": []}}, token)
            code = room["code"]
            fetched = req_json("GET", f"/rooms/{code}")
            assert fetched["version"] == 1, fetched
            updated = req_json("PUT", f"/rooms/{code}", {"state": {"player_count": 4, "players": [{"life": 38}]}}, token)
            assert updated["version"] == 2, updated
            log("TESTE-SERVER", f"OK — todos os endpoints validados (sala teste {code}).")
        finally:
            proc.terminate()
            proc.wait(timeout=3)


def fetch_remote_health(server_url: str) -> dict:
    url = server_url.rstrip("/") + "/health"
    with urllib.request.urlopen(url, timeout=5) as resp:
        return json.loads(resp.read().decode("utf-8"))


def is_health_compatible(health: dict, expected_ver: int, expected_features: list[str]) -> bool:
    if not health.get("ok"):
        return False
    if int(health.get("protocol_version", 1)) < expected_ver:
        return False
    feats = set(health.get("features", []))
    return all(f in feats for f in expected_features)


def deploy_server_via_ssh(ssh_target: str, ssh_port: int, ssh_key: str | None) -> None:
    ts = datetime.now().strftime("%Y%m%d_%H%M%S")
    ssh_opts = ["-o", "ConnectTimeout=8", "-o", "IdentitiesOnly=no", "-p", str(ssh_port)]
    scp_opts = ["-o", "ConnectTimeout=8", "-o", "IdentitiesOnly=no", "-P", str(ssh_port)]
    if ssh_key:
        ssh_opts += ["-i", ssh_key]
        scp_opts += ["-i", ssh_key]

    log("DEPLOY-SYNC", f"Fazendo backup de {REMOTE_SERVER_PATH} em {ssh_target}...")
    backup_cmd = (
        f"if [ -f {REMOTE_SERVER_PATH} ]; then "
        f"cp {REMOTE_SERVER_PATH} {REMOTE_SERVER_PATH}.bak.{ts}; fi"
    )
    subprocess.run(["ssh", *ssh_opts, ssh_target, backup_cmd], check=True)

    log("DEPLOY-SYNC", f"Enviando {SERVER_PY.name} para {ssh_target}:{REMOTE_SERVER_PATH}...")
    subprocess.run(
        ["scp", *scp_opts, str(SERVER_PY), f"{ssh_target}:{REMOTE_SERVER_PATH}"],
        check=True,
    )

    log("DEPLOY-SYNC", f"Reiniciando container {CONTAINER_NAME}...")
    subprocess.run(
        ["ssh", *ssh_opts, ssh_target, f"docker restart {CONTAINER_NAME}"],
        check=True,
    )


def verify_remote_server(
    server_url: str,
    expected_ver: int,
    expected_features: list[str],
    deploy_server: bool,
    ssh_target: str,
    ssh_port: int,
    ssh_key: str | None,
) -> None:
    current: dict | None = None
    try:
        current = fetch_remote_health(server_url)
    except Exception as exc:
        log("SERVIDOR", f"Aviso: não foi possível consultar {server_url}/health ({exc}).")

    needs_deploy = deploy_server or not (
        current and is_health_compatible(current, expected_ver, expected_features)
    )
    if needs_deploy and deploy_server:
        try:
            deploy_server_via_ssh(ssh_target, ssh_port, ssh_key)
        except subprocess.CalledProcessError as exc:
            raise RuntimeError(
                f"Falha ao atualizar server.py via SSH ({ssh_target}). "
                f"Configure sua chave SSH (ex.: ssh-copy-id {ssh_target}) ou envie "
                f"{SERVER_PY} pelo CasaOS Files para {REMOTE_SERVER_PATH} e reinicie {CONTAINER_NAME}."
            ) from exc

        for _ in range(15):
            time.sleep(0.8)
            try:
                current = fetch_remote_health(server_url)
                if is_health_compatible(current, expected_ver, expected_features):
                    break
            except Exception:
                continue

    if not current or not is_health_compatible(current, expected_ver, expected_features):
        raise RuntimeError(
            f"BLOQUEADO: Servidor Sync em {server_url} não está sincronizado "
            f"(atual={current}, esperado=v{expected_ver} {expected_features}). "
            f"Rode com --deploy-server (SSH) ou atualize {REMOTE_SERVER_PATH} no CasaOS."
        )
    log("SERVIDOR", f"OK — {server_url} sincronizado (v{current['protocol_version']}).")


def run_flutter(cmd: str) -> None:
    prefix = f"source {ENV_SCRIPT} && " if ENV_SCRIPT.exists() else ""
    full = f"{prefix}cd {ROOT} && {cmd}"
    subprocess.run(["bash", "-lc", full], check=True)


def check_git_status(require_clean: bool) -> None:
    out = subprocess.check_output(
        ["git", "-C", str(ROOT), "status", "--porcelain"], text=True
    ).strip()
    if out:
        msg = f"Existem alterações não commitadas no Git:\n{out}"
        if require_clean:
            raise RuntimeError(msg)
        log("GIT", f"Aviso: {msg}")
    else:
        log("GIT", "OK — working tree limpo.")


def run_server_unit_tests() -> None:
    log("TESTE-PYTHON", "Executando suíte unitária do servidor (test_server.py)...")
    server_dir = ROOT / "deploy" / "sync_server"
    env = os.environ.copy()
    prev_pp = env.get("PYTHONPATH", "")
    env["PYTHONPATH"] = (
        f"{server_dir}{os.pathsep}{prev_pp}" if prev_pp else str(server_dir)
    )
    subprocess.run(
        [sys.executable, "-m", "unittest", "test_server.py", "-v"],
        cwd=str(server_dir),
        env=env,
        check=True,
    )


def main() -> int:
    parser = argparse.ArgumentParser(description="Pipeline de sincronia MTG Vault")
    parser.add_argument("--server-url", default="http://192.168.15.4:8090")
    parser.add_argument("--ssh-target", default="skity@192.168.15.4")
    parser.add_argument("--ssh-port", type=int, default=22)
    parser.add_argument("--ssh-key", default=None)
    parser.add_argument("--deploy-server", action="store_true", help="Faz backup, envia server.py e reinicia container via SSH")
    parser.add_argument("--skip-remote-check", action="store_true", help="Pula checagem do servidor remoto (apenas CI offline)")
    parser.add_argument("--build-apk", action="store_true", help="Gera APK ARM64 release após validar sincronia")
    parser.add_argument("--install-adb", action="store_true", help="Instala APK no dispositivo via adb install -r")
    parser.add_argument("--all-tests", action="store_true", help="Executa toda a suíte flutter test")
    parser.add_argument("--require-clean-git", action="store_true", help="Falha se houver arquivos pendentes no Git")
    args = parser.parse_args()

    expected_ver, expected_features = parse_local_contract()
    run_server_unit_tests()
    smoke_test_local_server(expected_ver, expected_features)

    log("FLUTTER", "Executando flutter analyze...")
    run_flutter("flutter analyze --no-pub --no-fatal-infos")

    log("FLUTTER", "Executando testes de sincronia e menu...")
    if args.all_tests:
        run_flutter("flutter test --no-pub")
    else:
        run_flutter("flutter test --no-pub test/life_counter_menu_and_rooms_test.dart")

    if not args.skip_remote_check:
        verify_remote_server(
            server_url=args.server_url,
            expected_ver=expected_ver,
            expected_features=expected_features,
            deploy_server=args.deploy_server,
            ssh_target=args.ssh_target,
            ssh_port=args.ssh_port,
            ssh_key=args.ssh_key,
        )

    if args.build_apk:
        log("APK", "Gerando APK ARM64 release...")
        run_flutter(
            "flutter build apk --release --target-platform android-arm64 --split-per-abi --no-pub"
        )
        if args.install_adb:
            log("ADB", "Instalando APK preservando dados...")
            run_flutter(
                "adb install -r build/app/outputs/flutter-apk/app-arm64-v8a-release.apk"
            )

    check_git_status(require_clean=args.require_clean_git)
    log("PRONTO", "Pipeline de sincronia concluído com sucesso!")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as err:
        print(f"\n[ERRO] {err}", file=sys.stderr)
        raise SystemExit(1)
