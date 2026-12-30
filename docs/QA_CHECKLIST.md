# MTG Vault — QA Checklist

Lightweight pre-merge and pre-release verification checklist.

## 1. Automated Checks

- [ ] **Static analysis:**
  ```bash
  flutter analyze --no-fatal-infos
  ```
- [ ] **Flutter unit/widget tests:**
  ```bash
  flutter test
  ```
- [ ] **Python sync server tests:**
  ```bash
  cd deploy/sync_server && python3 -m unittest test_server.py -v
  ```
- [ ] **Sync `/health` check:**
  - Verify `GET /health` returns `200 OK` with expected `PROTOCOL_VERSION` and `SERVER_FEATURES`.

## 2. Core Functional Smoke Tests

- [ ] **Login & Sync:** Sign in, push local collection/deck changes, pull on a clean or second session, and verify deletions (tombstones) propagate cleanly.
- [ ] **Archidekt Pull / Push:** Import a deck from Archidekt, modify cards/categories, push changes back, and confirm deck parity.
- [ ] **EDHREC PT-BR:** Open EDHREC recommendations in PT-BR locale and verify localized card names/labels, synergy data, and fallback behavior load without errors.

## 3. Build & Runtime Smoke Tests

- [ ] **Web:** Build (`flutter build web --release`) and verify app boots, routes render, and no console errors occur on core screens.
- [ ] **Android APK:** Install release/debug APK on device/emulator and verify launch, collection view, deck builder, and sync connectivity.
