# Continuação autorizada — todas as etapas — 14/10/2026

Usuário autorizou todas as etapas, revogando as pausas entre etapas. Sem subagentes. Base real retomada/mtg_vault, 0.1.10+11, 74 testes e APK anterior validado. Snapshot base_010_antes_etapas_2_6.zip. Chave preservada.

Pendências: completar benchmark com p95/cenários mistos e comparação controlada; caminho seletivo; biblioteca local de edições com download explícito/cancelável; última leitura/+1/desfazer/edição em lote e fotos não resolvidas; experimento visual limitado separado do padrão; três modos medidos. Validações físicas no S22 indisponíveis, sem promessas de latência/acerto. APK final e fontes serão entregues após testes e validações.

## Checkpoint antes das validações completas
- Biblioteca por edição implementada sobre cache SQLite; até cinco edições/20 MB cada; páginas com variantes/idiomas, cancelamento entre consultas, atualização explícita em sete dias, dados incompletos não substituem snapshot.
- Modos e caminho seletivo; rápido sem OCR extra/fuzzy desnecessário, rigoroso não seleciona ambiguidades; preferência local não vence evidência de outra edição.
- Última leitura, +1/desfazer, batch transacional para idioma/condição/acabamento; JSON antigo assume condição não informada. Fotos não identificadas separadas, sem confirmar coleção.
- Piloto visual desligado: até três edições/200 referências/20MB, quatro cantos conservadores, projeção, shortlist e OCR soberano. Sem expansão da base nem API paga/servidor.
- 17 testes direcionados aprovados após corrigir fixtures de rodapé e rejeição de imagem inválida. Falha de Material na última leitura corrigida, falta repetir fluxo completo.
- Benchmark misto aprovado: mesmo lote de 120 tentativas em cada scheduler; 100 identificadas simuladas, 10 fotos não resolvidas, 10 erros, repetição, SQLite real e rede de imagem bloqueada. Pico pendências 110→3; espera medida 105→0. Median/p95/RSS registrados em mixed_session.json. Memória é do processo Flutter/Linux, não S22; OCR/API/revisão simulados.
- Limite de cache de imagens em disco 256MB e aborto HTTP no timeout da API acrescentados; ainda requerem regressões.

## Etapas 5 e 6 medidas
Piloto com três referências oficiais (M11 #149, CLU #141 mesma arte, SLZ #63 alternativa), 45.550 bytes e 864 inteiros de assinatura; 15 transformações sintéticas. Preparação ~177,7ms; visual mediana 98,7ms/p95 163,3ms no notebook. OCR/API simulados: não é desempenho físico. Similaridade preservou múltiplos IDs; evidência set/collector decidiu mesmo com reimpressões. Piloto permanece desligado/limitado, sem ampliação definitiva.
Modos comparados no mesmo lote de 30 entradas: rápido 30 consultas, equilibrado/rigoroso 40; revisão necessária 20/10/20. Tempo de API nos testes é controlado, metas físicas não declaradas atingidas. Equilibrado padrão. Contradições sempre exigem revisão.
Cache API persistente agora limitado a 512 respostas/32MB, separado de metadados locais; imagens em disco 256MB com índice incremental. Sem varrer todo o histórico a cada leitura. Alterações adicionais exigem análise/suíte final.

## Antes do build 0.1.11+12
flutter analyze --no-pub: sem issues. Suíte completa: 104 testes aprovados em 53s (tests_final_011.log). Depois da limpeza da foto transitória na pausa, sete regressões de fluxo/lifetime aprovadas em explicit_cancel_final.log. Sem outras alterações funcionais pendentes.
Relatório das seis etapas salvo em mtg_vault/docs/RELATORIO_ETAPAS_1_A_6_011.md. Piloto medido e limitado, sem ampliação definitiva. Cache API 128/8MB em memória e 512/32MB em disco; imagens 512 entradas/256MB. Dados SQLite schema v5, assinatura e identificador preservados.
Inicia compilação incremental ARM64 release. Ainda faltam DEX/mapping/assinatura/manifesto/hash/ABI e empacotamento. Nenhum desempenho físico declarado.

Regressão após ampliar fotos em erro: fixture de captura inválida (um byte) acionava isolate desnecessário e impedia pumpAndSettle do teste automático. Caminho de erro agora rejeita buffer curto antes de enviar para isolate; imagens válidas continuam gerando miniatura. Log preservado em tests_011_failed_invalid_fixture.log. Build anterior não é a entrega final; recompilar somente após suíte aprovada.

Antes do build final: análise limpa e suíte completa aprovadas; casos de foto válida em falha de OCR e buffer inválido verificados. Inicia compilação ARM64 definitiva.

## Entrega final
0.1.11+12, versionCode2012, br.com.henrique.mtg_vault, ARM64 exclusivo, min24/target36.
105 testes aprovados; análise sem issues. Todas as seis etapas implementadas, com piloto visual opcional/limitado e validações Linux descritas em RELATORIO_ETAPAS_1_A_6_011.md.
Assinatura v2 válida, certificado SHA256 298b88ae2a5a8edf634ce19cffdf1656633ab60699ebae39f7261564d3642397, idêntico à chave preservada e APK anterior.
Plugins SQLite/câmera/OCR/registrador Flutter e construtores públicos ML Kit presentes no DEX, mapping da compilação atual conferido.
APK 33167091 bytes; SHA256 5441abc55c4bbd7eb138d98ddde20ce45b034c203a761ba018555d8f274da6fa.
Schema SQLite v5 e pubspec.lock preservados. Novos atributos de pendências em JSON retrocompatível.
Sem S22 conectado. Não comprovadas metas de tempo/precisão/memória/aquecimento físicos. Nenhum servidor novo, API paga ou integração LigaMagic.

Comandos finais: flutter analyze --no-pub; flutter test --no-pub; flutter build apk --release --target-platform android-arm64 --split-per-abi; python3 tools/check_android_plugins.py --apk build/app/outputs/flutter-apk/app-arm64-v8a-release.apk; apksigner verify --verbose --print-certs; aapt dump badging; keytool -exportcert; verificação ZIP/hash/ABI em Python; adb devices -l.
Entregas em retomada/entrega_0.1.11: APK consolidado, fontes, relatório e evidências. Ativação Linux em retomada/toolchains/ativar_ambiente.sh. Não usar /workspace nem substituir a chave. Nenhum subagente utilizado. Etapas 1–6 entregues nos limites disponíveis; teste físico e expansão futura do piloto ainda exigem avaliação do usuário.
