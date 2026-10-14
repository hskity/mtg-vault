# Checkpoint etapa 1 — 0.1.10+11 — 14/10/2026

Raiz real: retomada/mtg_vault. Código preservado; snapshot diagnostico/base_local_antes_etapa1.zip. Pacote usado somente para instruções/setup. Sem subagentes; somente etapa 1.

Setup executado com --project raiz real --tools-dir retomada/toolchains: Flutter 3.44.9, Dart 3.12.2, Temurin JDK completo 17.0.20.1, SDK/build-tools 36.0.0 e NDK 28.2.13676358. Android/rede aprovados em doctor_linux.log. Chrome/Linux desktop não configurados, não necessários para Android. Nenhum Android conectado. local.properties criado. Chave SHA256 f753ce4c4d12f63aa9abbc4d0939bbd37f4f28e82f9549d5d2bd63bb637d3fb5 preservada.

Base: 68 testes existentes + diagnóstico = 69 aprovados. Reprodução: 100 imagens solicitadas em rede bloqueada, 4 ativas e 96 esperando. Evidência baseline_queue.log. Não prova vazamento nem causa da lentidão física.

Alterações: pré-busca opcional com orçamento concurrency-1 (3), sem backlog, demandas limitadas a 32, deduplicação/retry/disco preservados; timeout de imagem sinaliza aborto HTTP. Resolvedor verifica validade após API e impede follow-ups de tentativas pausadas/puladas/expiradas. Não cancela OCR/API já em curso. Logs para miniatura/persistência, bytes/candidatos de sessão, fila API e imagens.

8 regressões direcionadas aprovadas. 100 leituras simuladas com miniatura em isolate e SQLite em disco reais, resolução/OCR/API simulados e HTTP de imagens bloqueado. 100 IDs persistidos/recuperados, coleção intacta. Pico imagens=3, espera=0, 97 prefetches dispensados e retry permitido. JPEGs retidos=313100 bytes, candidatos=100: crescimento esperado, não heap. Mediana total início/meio/fim=43.162/41.424/41.289 ms; p90=47.454/47.886/50.601 ms (long_session.json). Não mede S22/câmera/OCR nativo.

Suíte final em andamento. Próximo: análise limpa, build ARM64, validação mapping/plugins/assinatura/pacote/ABI. APK novo ainda não gerado; etapa 1 ainda aberta. Próximas etapas só com aprovação.

Antes do build: flutter analyze --no-pub sem issues; flutter test --no-pub: 74 aprovados em 54s. Plugins pré-build registrados. Build release ARM64 inicia agora; usar GRADLE_USER_HOME dentro de toolchains. Assinatura/DEX ainda pendentes.

CMake 3.22.1 instalado automaticamente pelo build Android. Ativação local persistida com PUB_CACHE/GRADLE_USER_HOME em toolchains, reutilizando caches desta execução. tools/setup_mtg_linux.py incluído nas fontes com esses caminhos relativos ao diretório de ferramentas. Cópia original recebida continua intacta em setup_atualizado. Reprodução direta da base confirmada: active=4 pending=100 waiting=96 (baseline_queue_measured.log).

## Entrega concluída
0.1.10+11, versionCode 2011, ARM64 exclusivo, package br.com.henrique.mtg_vault, minSdk24/targetSdk36.
Build release concluído em 308,1s. APK 33101407 bytes; SHA256 360d9cb937aca85e5649600162434bf7a901aec66cb7b17fda35d7c7c0c46a26.
Assinatura v2 válida; certificado SHA256 298b88ae2a5a8edf634ce19cffdf1656633ab60699ebae39f7261564d3642397, igual ao APK 0.1.9 e ao certificado exportado da chave preservada.
Chave SHA256 f753ce4c4d12f63aa9abbc4d0939bbd37f4f28e82f9549d5d2bd63bb637d3fb5. Schema v5 e pubspec.lock idênticos à base.
Plugins SQLite/câmera/OCR/registrador Flutter e construtores públicos ML Kit validados no DEX usando mapping R8 desta compilação.
Análise sem issues; 74 testes passaram. Simulação de 100 leituras documentada; sem teste físico S22.

Comandos finais: flutter analyze --no-pub; flutter test --no-pub; flutter build apk --release --target-platform android-arm64 --split-per-abi; python3 tools/check_android_plugins.py --apk build/app/outputs/flutter-apk/app-arm64-v8a-release.apk; apksigner verify --verbose --print-certs (APKs novo e antigo); aapt dump badging; keytool -exportcert; ZIP testzip e verificação de ABI/hash em Python.
Fontes incluem tools/setup_mtg_linux.py, diagnóstico, testes e este checkpoint. Ferramentas locais permanecem em retomada/toolchains, ativação inclui caches. Sem subagentes; somente etapa 1. Correções de filas e lifetime validadas em Linux; causa/desempenho no S22 ainda exigem roteiro físico. Etapa seguinte aguardando aprovação.
