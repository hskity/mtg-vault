# MTG Vault — Diretrizes de Engenharia e Arquitetura

## 1. Visão Geral do Projeto
* **Nome:** MTG Vault (Card Scanner & Collection Manager)
* **Repositório Central:** Self-hosted no servidor CasaOS: `ssh://git@192.168.15.4:2222/skity/card-scan.git`
* **Tecnologias:** Flutter / Dart (Multiplataforma: Android Mobile + Web Nginx/CasaOS)
* **Versão Nativa Atual:** 0.1.31 (code2032)
* **Versão Web Atual:** `workspace-20261118-v1` (deploy ativo em `192.168.15.4:8088` e `:8443`)

---

## 2. Estrutura de Branches
* `main`: Código-fonte estável do aplicativo Android (APKs, OCR, catálogo nativo).
* `web/browser-mvp`: Versão adaptada para navegador (Flutter Web + CanvasKit + bridges JavaScript para IndexedDB e webcam).

---

## 3. Arquitetura de Dados e Armazenamento
* **App Android:** Armazenamento local SQLite/Hive offline com snapshot de catálogo integrado.
* **Webapp:** Persistência no navegador via IndexedDB (`vault_workspace.js` e `vault_bridge.js`).
* **Isolamento de Origem:** HTTP (`:8088`) e HTTPS (`:8443`) possuem origens distintas no navegador; migração entre eles requer backup V1/V2.
* **Sem Contas / Sem Backend Central:** A coleção e listas residem no dispositivo do usuário, garantindo privacidade e funcionamento offline.

---

## 4. Diretrizes de Desenvolvimento e Deploy
1. **Preservação de Versões:** Nunca sobrescrever builds ou pacotes existentes no servidor sem criar backup prévio versionado.
2. **Câmera & Permissões:**
   * No Android: uso do camera plugin com permissões de hardware declaradas no `AndroidManifest.xml`.
   * Na Web: captura de webcam exige contexto seguro (`HTTPS` ou `localhost`). Em conexões HTTP puro na LAN, o navegador bloqueia `getUserMedia()`.
3. **Qualidade e Testes:** Executar `flutter analyze` e os testes unitários antes de criar tags de release.

---

## 5. Toolchain, Build & Deploy (Procedimento Oficial)
* **Ambiente Flutter/JDK/Android SDK:**
  ```bash
  source /home/skity/Documents/Codex/2026-10-22/p/work/mtg-env.sh
  ```
* **Keystore Original:** `android/app/development.keystore` (preservar sempre para não quebrar atualizações por cima dos dados do usuário).
* **Build APK ARM64 Release:**
  ```bash
  flutter build apk --release --target-platform android-arm64 --split-per-abi --no-pub
  ```
* **Instalação via ADB preservando dados:**
  ```bash
  adb install -r build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
  ```
* **Deploy Web (CasaOS):** Via interface web CasaOS Files em `http://192.168.15.4/` para `/DATA/AppData/mtg-references/public/vault` (sempre mantendo backup da pasta anterior).

---

## 6. Regra Obrigatória de Sincronia em Toda Atualização
Nenhuma atualização do app (APK ou Web) pode ser liberada sem garantir sincronia ponta a ponta entre:
1. **Contrato de protocolo (`PROTOCOL_VERSION` e `features`)** em `deploy/sync_server/server.py` e `lib/data/sync_client.dart`.
2. **Servidor Sync no CasaOS (`192.168.15.4:8090`):** atualizar `/DATA/AppData/mtg-vault-sync/server.py` (sempre com backup prévio), reiniciar `mtg-vault-sync` e validar `/health`.
3. **Sincronia de dados da conta no app:** Decks, Histórico/Revisões de partidas, Coleção de cartas e Pastas (`collections`).
4. **Build + Repositório Git:** rodar o pipeline unificado antes de gerar/instalar qualquer release:
   ```bash
   python3 tools/release_sync.py --deploy-server --build-apk --install-adb
   ```
   O script bloqueia automaticamente o build do APK caso o servidor Sync no CasaOS esteja desatualizado em relação ao app.


## Autonomia de Correções e Versionamento (Git)
- **Correções diretas:** ao identificar erros ou ajustes necessários para cumprir a demanda (ou falhas surgidas durante o desenvolvimento/CI), aplicar a correção diretamente sem perguntar. Só consultar o usuário se a mudança alterar a experiência esperada.
- **Versionamento contínuo:** sempre commitar alterações verificadas em commits claros e enviar para o remoto `github` (`git push github main`) ao final de cada entrega para garantir histórico e backup completos.

## Escopo do Produto
- **Uso pessoal + Sala Ao Vivo multiplayer:** o app é voltado para uso pessoal (coleção, decks com Archidekt/EDHREC, histórico e sync na nuvem) com compartilhamento multiplayer focado apenas na **Sala Ao Vivo** do contador de vida, onde todos os celulares conectados salvam o histórico da partida ao finalizar.
