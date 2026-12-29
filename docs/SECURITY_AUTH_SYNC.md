# Segurança de Contas, Sync e Roadmap Live (MTG Vault)

Este documento registra as melhorias da **Etapa 1 (Endurecimento de Contas e Sync)** implementadas no cliente Flutter e no servidor Python, além das etapas seguintes planejadas para histórico de decks e sincronização bidirecional ao vivo com o Archidekt.

---

## 1. Correções Implementadas (Etapa 1)

### Servidor (`deploy/sync_server/server.py` e `docker-compose.yml`)
- **CORS restrito:** substituído `Access-Control-Allow-Origin: *` por `CORS_ALLOWED_ORIGINS` (allowlist configurável + `Vary: Origin`, permitindo apenas `localhost`/`127.0.0.1`/`::1` ou mesmo host por padrão).
- **Autenticação em ferramentas:** `REQUIRE_AUTH_FOR_TOOLS` alterado para `true` por padrão, exigindo `Bearer` em `/proxy/deck`, `/ocr/multi-cards` e `/ocr/scan`.
- **Rate limit e proxy confiável:**
  - Rate limiting aplicado também em `POST /auth/register` (`RATE_LIMIT_REGISTER_PER_MIN=10`) e `POST /auth/password` (`RATE_LIMIT_PASSWORD_PER_MIN=10`).
  - `LoginBackoffTracker` por `username` (bloqueio exponencial após 5 falhas, 30s até 300s).
  - `_client_ip()` só aceita `X-Forwarded-For` / `X-Real-IP` quando o peer está em `TRUSTED_PROXY_IPS` (padrão `127.0.0.1,::1`).
- **Política de senha:** `validate_password_strength()` exige mínimo de **8 caracteres** em registro, troca de senha e CLI (`--create-user` / `--reset-password`).
- **Ciclo de sessão (`/auth/refresh` e `/auth/logout`):**
  - TTL padrão do access token reduzido de 30 dias para **1 hora** (`SYNC_TOKEN_TTL_SECONDS=3600`).
  - Tabela `refresh_tokens` armazenando hash SHA-256 do refresh token (TTL padrão 30 dias) com rotação em `POST /auth/refresh`.
  - `POST /auth/logout` revoga refresh tokens e incrementa `token_version` para invalidar access tokens ativos imediatamente.

### Cliente Flutter (`lib/data/sync_client.dart`)
- **HTTPS e bloqueio de downgrade:** `_normalizeStatic` assume `https://` para qualquer host público (permitindo `http://` apenas para IPs/hosts privados de LAN como `192.168.*`, `10.*`, `172.16-31.*`, `localhost`, `127.0.0.1`) e `_sendWithFailover` bloqueia downgrade de `https://` para `http://` fora da LAN.
- **Proteção de sessão em repouso:** `SyncSession` agora é selado com envelope autenticado (HMAC-SHA256 + stream cipher via `package:crypto`, versão `v: 1`) antes de gravar no `CollectionStore.writeCache`, mantendo compatibilidade de leitura com sessões legadas.
- **Refresh e Logout:** `SyncSession` suporta `refresh_token`, `SyncClient.refreshSession()` renova via `POST /auth/refresh` e `SyncClient.logout()` chama `POST /auth/logout` antes de limpar a sessão local.

> **Nota técnica:** Para proteção de chave em hardware (Keystore/Keychain), o próximo passo recomendado ao adicionar dependências nativas é migrar o envelope local para `flutter_secure_storage` (e cookie `HttpOnly; Secure` na Web).

---

## 2. Histórico de Transações de Decks (Etapa 2 — Implementada)

- **Modelo e persistência local ([deck_history_event.dart](file:///home/skity/.gemini/antigravity/scratch/mtg-vault/lib/domain/deck_history_event.dart)):** `DeckHistoryEvent` (`eventId`, `deckKey`, `deckName`, `timestampMs`, `source: local | archidekt | sync`, `op`, `summary`, `diff`, `baseHash`) persistido via `DeckHistoryStore` em `mtg-local:deck_history_events`.
- **Emissão automática:**
  - Edições locais em `lib/features/decks/deck_builder_screen.dart` (`add_card`, `remove_card`, `set_qty`, `change_zone`, `rename`).
  - Sincronizações externas em `lib/domain/deck_external_sync.dart` (`applyExternalSync` quando `diff.hasChanges`).
- **Sync incremental (`/sync/history`):** `exportHistorySnapshot` / `importHistorySnapshot` (`collection_store_io.dart` e `collection_store_web.dart`) e `_merge_deck_events` no servidor (`deploy/sync_server/server.py`), com deduplicação por `event_id` mantendo compatibilidade com `revisions`.

---

## 3. Archidekt Live Two-Way (Etapa 3 — Implementada)

- **Cofre de credenciais no servidor ([server.py](file:///home/skity/.gemini/antigravity/scratch/mtg-vault/deploy/sync_server/server.py), [docker-compose.yml](file:///home/skity/.gemini/antigravity/scratch/mtg-vault/deploy/sync_server/docker-compose.yml)):**
  - Tabela `user_integrations` armazenando `encrypted_token` criptografado em repouso (HMAC-SHA256 + CTR com segredo dedicado `ARCHIDEKT_KEY_SECRET` / `.archidekt_secret` `0o600`, separado de `SYNC_SECRET`).
  - Endpoints autenticados: `GET /integrations/archidekt/status`, `POST /integrations/archidekt/connect`, `DELETE /integrations/archidekt/connect` e `POST /integrations/archidekt/decks/<deck_id>/push`.
- **Cliente Flutter ([deck_external_sync.dart](file:///home/skity/.gemini/antigravity/scratch/mtg-vault/lib/domain/deck_external_sync.dart), [sync_client.dart](file:///home/skity/.gemini/antigravity/scratch/mtg-vault/lib/data/sync_client.dart), [deck_builder_screen.dart](file:///home/skity/.gemini/antigravity/scratch/mtg-vault/lib/features/decks/deck_builder_screen.dart)):**
  - `DeckSourceLink` estendido com `remoteDeckId`, `remoteUpdatedAt`, `lastSyncedHash` e `syncMode` (`pull` | `push` | `two_way`).
  - `computeThreeWayDiff` para detecção de conflitos por carta.
  - Auto-push com debounce de 2s em `_recordDeckEvent` quando `syncMode` está em `push` ou `two_way`, registrando `DeckHistoryEvent` e falhando silenciosamente offline.

---

## 4. Verificações Executadas
- `python3 -m unittest discover -s deploy/sync_server -p "test_*.py"`: **34 testes executados — OK** (inclui `SyncServerArchidektIntegrationTests`).
- `flutter analyze` nos arquivos das Etapas 1, 2 e 3: **0 erros e 0 avisos** (apenas `info` pré-existente de `deprecated_member_use` no import do Material).
