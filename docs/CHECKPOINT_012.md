# 0.1.12 — revisão de velocidade e tela acordada
Base local 0.1.11+12 preservada em base_011_antes_otimizacao.zip. Sem subagentes. Chave/schema/coleções preservados.
Constatado: três modos conectados a OCR/resolvedor, mas preparação/captura iguais e Equilibrado verificava reimpressões antes do feedback. Na mão já usa 240ms de estabilidade; Alta precisão usa800ms. Timer automático400ms pode acrescentar espera. Não pressupor lentidão por memória nem inventar medição S22.
Plano autorizado: preparar crop/qualidade/miniatura com uma decodificação; verificação de reimpressões na revisão no caminho equilibrado com evidência completa; modo visível/persistido; polling automático mais ágil; tela acordada somente no scanner ativo. Testes/benchmark/build/validação ARM64 pendentes.

## Implementação antes da validação final
0.1.12+13. Preparação unificada crop/qualidade/miniatura; limites de largura OCR Rápido1100/Equilibrado1400/Rigoroso1800. Captura veryHigh preservada. Perfis visíveis e persistidos, timer200ms; estabilidade Na mão240ms/Precisão800ms preservada. Consulta de reimpressões adiada nos resultados completos do Equilibrado e nos caminhos locais/Rápido; marca JSON needs_print_check impede commit até conferência ou escolha explícita. Revisão deduplica consulta por impressão, conserva pendência em erro/stale/cancelamento. Tela acordada por FLAG_KEEP_SCREEN_ON no scanner ativo, removida em pausa/rotas/background/dispose.
Testes específicos de modo/tela/revisão passaram. Suíte inicial revelou timers de timeout da nova ponte nativa ao desmontar testes e expectativa antiga de consulta síncrona Equilibrado; removido timer (canal não bloqueia navegação), teste de cancelamento de reimpressão agora usa Rigoroso. Teste geométrico corrigido para amostrar coordenada real do rodapé. Análise final sem issues; suíte completa em execução. Benchmark piloto Linux: preparação804727→424822µs mediana, apenas CPU de imagem, sem câmera/OCR/rede e sem garantia de ganho S22. Nenhum aparelho conectado anteriormente.

## Antes de benchmark final e build
Suíte completa: 113 testes aprovados, análise sem issues. Teste antigo de foto com erro agora espera a conclusão real do isolate em vez de 200ms fixos (falhava sob concorrência); regressão de retenção da foto passou. Pendentes: medição isolada final, compilação ARM64, assinatura/manifest/plugins, pacote de fontes/evidências.

## Antes da compilação ARM64
Benchmark final isolado aprovado (4 testes): mediana CPU de imagens 1410214→769929µs; economia 45.4%. Não representa tempo total no S22. Versão 0.1.12+13 e fonte final validadas. Chave não modificada.

## Entrega concluída
0.1.12+13, versionCode 2013, br.com.henrique.mtg_vault, ARM64 exclusivo, min24/target36.
113 testes aprovados, 4 testes/benchmarks isolados aprovados; análise sem issues.
APK: 33167315 bytes; SHA256 b122f94ca48f8f99f323ba3caafe3466436484b353aa48b970c041157fd5a478.
Assinatura v2 válida, certificado SHA256 298b88ae2a5a8edf634ce19cffdf1656633ab60699ebae39f7261564d3642397; chave idêntica à base 0.1.11.
Schema SQLite v5, pubspec.lock e applicationId preservados.
Plugins câmera/SQLite/OCR e registradores ML Kit presentes no DEX da compilação atual.
Canal Android screen_awake e setEnabled presentes no DEX.
Preparação de imagens Linux: mediana 1410.2→769.9ms, redução 45.4%; p95 1661.7→884.0ms. 8 pares, mesma foto/guia, sem câmera/OCR/rede.
Nenhum teste físico de cadência/precisão/tela/temperatura no S22; aparelhos listados em devices_012.log.

Entregas em entrega_0.1.12: APK, fontes, evidências, relatório e SHA256SUMS. Nenhum subagente. Não substituir chave nem usar /workspace. Ativação Linux: retomada/toolchains/ativar_ambiente.sh.
