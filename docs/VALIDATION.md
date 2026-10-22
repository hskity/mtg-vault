# Validação atual — 0.1.26, 22/10/2026

274 testes Flutter aprovados, um corpus opt-in ignorado; 15 testes Python e 8 testes Kotlin aprovados; análise estática limpa. Resultados dos APKs e limites em [REVISAO_CODIGO_026.md](REVISAO_CODIGO_026.md). Os registros abaixo são históricos, preservados com as versões e datas originais.

# Validação — 7 de outubro de 2026

Flutter 3.47.6, Dart 3.13.5, Java17, Android compile/target36, min24.
flutter analyze: No issues found.
21 testes passaram: cliente API/cache, OCR/recorte, resolução de impressão, bloqueio de repetição, armazenamento concorrente/migração e layout inicial.
Tela inicial renderizada em 390x844 e inspecionada (home.png).
Consulta Scryfall ao vivo: Lightning Bolt — m11 — collector149 — en.

## APK
Release ARM64, versionName0.1.0, versionCode2001, package br.com.henrique.mtg_vault.
Build concluído em 383,4 segundos. APK 19.105.564 bytes.
Assinatura APK v2 verificada com apksigner; chave de desenvolvimento.
Permissões: CAMERA, INTERNET e permissão interna de receiver. Sem microfone ou armazenamento externo.
APK SHA256: 831f3e54d5fa41cd4b32a711079d08721af5e53007d5f3a629c63498f916759e
A chave de desenvolvimento foi preservada no código-fonte para permitir novas versões de teste com a mesma assinatura.

## Pendências da etapa9C
Câmera, OCR real, precisão de impressão, latência e scanner rápido precisam ser testados no celular.
Índice de confiança é heurístico, não calibrado. Não afirmar precisão comprovada de97%.
Impressões antigas sem set code legível podem exigir escolha/manual.
Leia TESTE_NO_CELULAR.md; começar com auto-add desligado.
Preços LigaMagic adiados para possívelv2.

## Correção 0.1.1 — falha encontrada no Galaxy S22
O APK 0.1.0 omitiu o registro nativo dos plugins porque pub get foi executado antes da criação de android/ e o build usou --no-pub. Falhou ao abrir SQLite com MissingPluginException. Os testes Dart não detectaram a omissão.
Após regenerar os registros, 0.1.1 compilou em 278,4s. Análise novamente sem issues. Verificação de definições DEX confirmou registrador Flutter e classes nativas SQLite/câmera/ML Kit. Assinatura verificada e igual a 0.1.0; pacote igual, versionCode 2002. Permissões CAMERA, INTERNET, ACCESS_NETWORK_STATE e receiver interno. Sem microfone ou armazenamento externo.
APK: 32816911 bytes; SHA256: f95c533bab41a6c6d8de6bba50a85655b81eb1992a3f712fada111b3026825a9.
Instalar como atualização sem desinstalar. A confirmação de abertura no S22 e os testes de scanner continuam pendentes.

## 0.1.2 — inicialização ML Kit
Stack do usuário remapeado com mapping R8 0.1.1. usage.txt confirmou remoção dos construtores dos três registradores ML Kit. Adicionada regra explícita para ComponentRegistrar e construtor público sem argumentos. Verificação DEX ampliada: falhou no APK 0.1.1 e passou no 0.1.2. APK compilado em 81,1s, versionCode 2003, assinatura verificada e idêntica à anterior.
SHA256: d88c623f4976ff86752656c3106079c0db24cbda322f86950b0e5a0bdcaba32b. Tamanho: 32816911 bytes.
Sem mudanças Dart; os 21 testes anteriores não foram repetidos. Sem teste Android local: aguarda reteste do scanner no Galaxy S22.

## 0.1.3 — previews, estabilidade e foil
Análise de código limpa. Suíte completa de 29 testes aprovada: 21 anteriores, quatro de qualidade/estabilidade, três de preview/foil, um de scanner simulado. O scanner simulado confirma guia e controles em 320x700, captura automática bloqueada em imagem escura e checkbox do lote. Não é teste da câmera real.
APK final compilado com Flutter 3.47.6 / JDK 17 completo. Package br.com.henrique.mtg_vault, versionCode 2004, versão 0.1.3, ARM64, minSdk24. Assinatura validada e comparada à chave de desenvolvimento preservada. Verificação DEX confirmou SQLite/câmera/OCR/registrador Flutter e construtores públicos dos três registradores ML Kit.
SHA256: 10cca3ab0a92fe3bbb7aecccafb2df64c10ba50373e740b1fdffd354407dd9bc. Tamanho: 32948111 bytes.
0.1.2 funcionou no S22 segundo usuário. A experiência 0.1.3 aguarda teste físico de foco, estabilidade, preview e foil; limiares heurísticos não calibrados em aparelhos reais. A meta de latência e precisão não foi validada.

## 0.1.4 — captura na mão (2026-10-07)
Flutter analyze sem problemas; 31 testes passaram. Novos casos: pequenas translações contínuas e oscilação de luminância liberam Na mão, critérios anteriores permanecem na Alta precisão; movimento grande interrompe prontidão; trocar modo reinicia avaliação. Widget em 320px valida troca do modo e captura manual sem verde usando câmera simulada (erro de captura intencional). Sem teste físico do novo limiar no S22.

APK release ARM64 0.1.4, versionCode 2005, pacote br.com.henrique.mtg_vault, minSdk24/target36. Assinatura válida, mesma chave da 0.1.3. Verificador confirmou classes SQLite/câmera/OCR/registrador Flutter e construtores públicos ML Kit no DEX final. Build concluído em 129,9s.

## 0.1.5 — validação do código
Flutter3.47.6 / Dart3.13.5. flutter analyze sem problemas. 40 testes passaram, incluindo ciclo automático câmera simulada/OCR/beep, ausência de confirmação durante captura, bloqueio de duplicação, troca automática, ausência de beep em falha de gravação, idioma ausente, agrupamento de idiomas da mesma impressão, sessão persistente e confirmação atômica, recuperação e migração v3 com coleção preenchida.
O fluxo usa mocks de câmera, OCR e API nos testes. Beep real, retirada do guia, sensibilidade, foco, latência e revisão de imagens exigem teste no Galaxy S22. APK ainda em compilação neste checkpoint.

APK release ARM64 0.1.5, versionCode 2006, pacote br.com.henrique.mtg_vault. Assinatura válida e mesma chave preservada. Plugins SQLite/câmera/OCR e construtores ML Kit validados no APK final. SHA256: 407506bbe18d1dda7f7064025b3fa94bfc536ec2945c539a18d2de1273692e92. Tamanho: 33079283 bytes. Teste físico no S22 pendente.

## 0.1.6 — código validado
Flutter analyze sem problemas. Suíte completa de 48 testes passou. Cobertura adicional: regressão de bloqueio Future do cache de imagens; miniaturas, deduplicação, disco offline e concorrência limitada; migração real v4 preservando IDs/quantidades/metadata/cache/pendências; merge por coleção e falha de destino preservando lote; escolha de coleção na revisão; CSV LigaMagic (13 cabeçalhos do anexo), inglês, BOM, escapes, quantidade, alias editável, foil/etched; payload de salvamento Android com seletor cancelado; início sem scanner individual. Testes não acessam câmera/serviços reais.
APK em compilação neste checkpoint. Importação real em LigaMagic, Moxfield e Archidekt e seletor Android real precisam de teste no S22. Sem benchmark de latência/imagens no aparelho.

APK release ARM64 0.1.6, versionCode 2007, pacote br.com.henrique.mtg_vault, minSdk24/target36. Assinatura válida e mesma chave preservada. Plugins SQLite/câmera/OCR e construtores ML Kit validados no APK final. SHA256: 5bc62ef0f87939c20df8c160b1c4b6737410a0e14ed8c6c99cf81b7d8c935f6d. Tamanho: 33210371 bytes. Seletor Android real e importações nos serviços pendentes de teste físico.

## 0.1.7 — 2026-10-08
- Flutter analyze --no-pub: sem problemas.
- 54 testes aprovados: 53 na suíte inicial e o teste de scanner longo aprovado na repetição isolada após corrigir nomes numéricos da fixture (interpretados corretamente pelo OCR como custo de mana). Logs test_017.log e test_017_flow.log documentam a correção; não foi necessária alteração de produção para essa falha.
- Sessão de 20 cartas em viewport 320x700: automático continua após erro de OCR na sexta, após falha de gravação e após stream sem frames. Contagem/identidades corretas; carta mantida não repete; candidatos alternativos não bloqueiam a carta seguinte; gravação precede beep; PRÓXIMO verde/negrito só no sucesso.
- Seleção: normal/confetti, preços faltantes, desempate por preço, prioridade de collector, idioma e ambiguidade de identidade.
- Não validado fisicamente nesta sessão: volume de mídia no S22, latência e troca de cartas reais com sleeves. A falha relatada após sexta carta não foi reproduzida com logs reais do aparelho; foram corrigidos caminhos concretos de interrupção e bloqueio.

APK release concluído: SQLite, câmera e OCR registrados para Android.
APK contém as classes nativas de SQLite, câmera, OCR e o registrador Flutter.
Construtores públicos dos registradores ML Kit preservados no DEX.

Assinatura válida, mesma chave preservada.
package: name='br.com.henrique.mtg_vault' versionCode='2008' versionName='0.1.7' platformBuildVersionName='16' platformBuildVersionCode='36' compileSdkVersion='36' compileSdkVersionCodename='16'
SHA256 APK: 66768896bfc7db5b12532f9d236d8522f3b4a453230703ae80f5f0e24c63a5bb
Tamanho: 33210371 bytes


## 0.1.8 — 2026-10-09
- Análise estática sem problemas (analyze_018.log).
- 59 testes da suíte aprovados, incluindo sessão de 20 cartas, reset cancelado, exclusão com falha, reset bem-sucedido, contador/antirrepetição/feedback e nova captura da mesma identidade.
- Teste SQLite confirma: reset preserva coleção, remove pendências inclusive após reabrir o banco e permite nova sessão.
- OCR: correções contextuais preservam nome/set/sufixos, números de copyright não são usados e número corrigido recebe confiança reduzida.
- Pré-processamento: geometria do rodapé, normalização, ampliação e limite de largura verificados com imagens sintéticas.
- 4 testes adicionais com canal ML Kit simulado: passagem normal completa faz só uma chamada; dados ausentes fazem duas; falha extra preserva a primeira leitura; informações conflitantes permanecem marcadas. Arquivos temporários são removidos e reconhecedor fechado.
- Total: 63 testes aprovados. OCR real e melhora de precisão/latência no S22 ainda não medidos.

SQLite, câmera e OCR registrados para Android.
APK contém as classes nativas de SQLite, câmera, OCR e o registrador Flutter.
Construtores públicos dos registradores ML Kit preservados no DEX.

Assinatura válida, mesma chave preservada.
package: name='br.com.henrique.mtg_vault' versionCode='2009' versionName='0.1.8' platformBuildVersionName='16' platformBuildVersionCode='36' compileSdkVersion='36' compileSdkVersionCodename='16'
SHA256 APK: ae734b1dc4f1028537bdbf0d342bab22c7a1cb6244b23be08cf32ae1f8fcaa6b
Tamanho: 33210463 bytes

## 0.1.9 — 2026-10-12
- Base confirmada: código 0.1.8+9. Flutter 3.44.9 / Dart 3.12.2; análise estática sem problemas; 68 testes aprovados. Câmera, OCR e Scryfall nos testes usam dublês, não o hardware real.
- Sessão simulada de 20 cartas atravessou erro de OCR, falha de gravação, stream sem quadros e reset cancelado/falho/concluído. OCR extra ocorre somente diante de rodapé incompleto; o reconhecedor é reutilizado e fechado no fim da sessão.
- APK release ARM64, pacote `br.com.henrique.mtg_vault`, versionName 0.1.9, versionCode 2010, minSdk 24 e targetSdk 36. Assinatura v2 válida, SHA-256 do certificado `298b88ae2a5a8edf634ce19cffdf1656633ab60699ebae39f7261564d3642397`, igual à chave de desenvolvimento preservada. SQLite, câmera e OCR registrados; classes e construtores públicos ML Kit conferidos no DEX.
- SHA-256 do APK: `a2e872ab62de0d0ac616e46acf3a316dddfef79cb95c5fbd70d01eb021b44b43`; tamanho: 33.101.403 bytes. Tempo do build final: 143,6s após preparar JDK 17 completo, Android SDK 36, NDK 28.2 e CMake 3.22.1.
- Nenhum S22 conectado nesta execução. Latência real, acerto de impressão, feedback de áudio e taxa de cartas corretamente catalogadas por minuto aguardam medição no aparelho. Meta de 1–2 segundos não declarada atingida. Roteiro em `TESTE_NO_CELULAR.md`.

## 0.1.10 — etapa 1 — 14/10/2026

0.1.10+11, versionCode 2011, ARM64 exclusivo, package br.com.henrique.mtg_vault, minSdk24/targetSdk36.
Build release concluído em 308,1s. APK 33101407 bytes; SHA256 360d9cb937aca85e5649600162434bf7a901aec66cb7b17fda35d7c7c0c46a26.
Assinatura v2 válida; certificado SHA256 298b88ae2a5a8edf634ce19cffdf1656633ab60699ebae39f7261564d3642397, igual ao APK 0.1.9 e ao certificado exportado da chave preservada.
Chave SHA256 f753ce4c4d12f63aa9abbc4d0939bbd37f4f28e82f9549d5d2bd63bb637d3fb5. Schema v5 e pubspec.lock idênticos à base.
Plugins SQLite/câmera/OCR/registrador Flutter e construtores públicos ML Kit validados no DEX usando mapping R8 desta compilação.
Análise sem issues; 74 testes passaram. Simulação de 100 leituras documentada; sem teste físico S22.

Ver DIAGNOSTICO_ETAPA_1_010.md para medições, hipóteses e limites.

## 0.1.11 — seis etapas — 14/10/2026

0.1.11+12, versionCode2012, br.com.henrique.mtg_vault, ARM64 exclusivo, min24/target36.
105 testes aprovados; análise sem issues. Todas as seis etapas implementadas, com piloto visual opcional/limitado e validações Linux descritas em RELATORIO_ETAPAS_1_A_6_011.md.
Assinatura v2 válida, certificado SHA256 298b88ae2a5a8edf634ce19cffdf1656633ab60699ebae39f7261564d3642397, idêntico à chave preservada e APK anterior.
Plugins SQLite/câmera/OCR/registrador Flutter e construtores públicos ML Kit presentes no DEX, mapping da compilação atual conferido.
APK 33167091 bytes; SHA256 5441abc55c4bbd7eb138d98ddde20ce45b034c203a761ba018555d8f274da6fa.
Schema SQLite v5 e pubspec.lock preservados. Novos atributos de pendências em JSON retrocompatível.
Sem S22 conectado. Não comprovadas metas de tempo/precisão/memória/aquecimento físicos. Nenhum servidor novo, API paga ou integração LigaMagic.

## 0.1.12 — scanner e tela acordada
Ver RELATORIO_VELOCIDADE_012.md e APK_012_CHECKS.txt para medições/validações finais. Preservados schema v5, assinatura e dependências.

## 0.1.13 — confirmação explícita de impressão

0.1.13+14, versionCode 2014, br.com.henrique.mtg_vault, ARM64 exclusivo, min24/target36.
117 testes completos aprovados; 24 testes específicos aprovados (incluídos na suíte); análise sem issues.
APK: 33167311 bytes; SHA256 f3bd13b5007dc2592033b2b0a2fdfcb75586ceefd4d3955bec8cdfe181fff28c.
Assinatura v2 válida, certificado SHA256 298b88ae2a5a8edf634ce19cffdf1656633ab60699ebae39f7261564d3642397; chave idêntica à base 0.1.12.
Schema SQLite v5 e pubspec.lock preservados. Sem migração de dados/alteração de coleção já confirmada.
Empate não é decidido por preço/tratamento; inferência exige escolha explícita antes de commit.
Falha de escolha gravada mantém bloqueio; lote bloqueado não salva parcialmente; reabertura SQLite preserva inferência.
+1 mantém flags, não confirma inferências. Reset/pausa/saída/duplicação/tela acordada passaram nos testes.
OCR/perfis/gates/cliente Scryfall/cache de imagens/ponte Android preservados byte a byte.
Plugins câmera/SQLite/OCR e registradores ML Kit presentes no DEX; canal screen_awake preservado.
Sem teste físico de câmera/latência/precisão no S22; dispositivos em devices_013.log.
Esta correção não comprova ganho de velocidade. Imagens local/servidor avaliadas em documento separado; arquitetura visual não modificada.

## 0.1.14 — consultas/cache e diagnóstico

0.1.14+15, versionCode2015, br.com.henrique.mtg_vault, ARM64 exclusivo, min24/target36.
126 testes Dart da suíte com diagnósticos habilitados e1 teste adicional SQLite (127 distintos);6 testes Python aprovados.
13 testes focados de diagnóstico e6 de API/benchmark aprovados (já incluídos nos127); análise sem issues.
APK normal: 453efb604422a6a6492dce1a2ac21d895c512d2edb2f00df317a0a14674b8470.
APK diagnóstico: bfe52f92ed839082206f99c3ddc00b093e720061ba41b56c872c0edcafdb542b.
Ambos assinados v2; certificadoSHA256 298b88ae2a5a8edf634ce19cffdf1656633ab60699ebae39f7261564d3642397; chave idêntica à base013.
Plugins câmera/SQLite/OCR e registradores ML Kit presentes; canal de tela acordada preservado.
Resolvedor, proteção inferred/needsPrintCheck/ready, schema v5, lock, perfis, gates, cache de imagens e ponteAndroid preservados byte a byte.
Cache válido fora da fila HTTP; mesmas leituras compartilham consulta; intervalo150ms;429/RetryAfter/cancelamento/timeout/stale preservados.
Medição controlada com HTTPmock:100misses500ms=49,560s e150ms=14,923s; não representa velocidade/precisão do S22.
Coletor/exportador exercitados com30tentativas simuladas:22guardadas,5canceladas,1duplicada rejeitada,2erros, nenhum dado de precisão inventado.
APK normal sem novos eventos; diagnóstico comMTG_DIAGNOSTICS=true, mesma versão/assinatura para atualização preservando coleção.
Flutter3.44.9/Dart3.12.2/JDK17/AndroidSDK36 confirmados; Androidtoolchain aprovado. Doctor global tem pendências deChrome/Linuxdesktop fora do alvoAndroid.
Sem S22 conectado e sem validação física nesta execução. Etapas1–2 concluídas;3 depende do aparelho/lote;4–6 condicionais aos dados físicos.

## 0.1.15 — consultas/cache e diagnóstico

0.1.15+16, versionCode2016, br.com.henrique.mtg_vault, ARM64 exclusivo, min24/target36.
143 testes completos mais1viewport adicional (144distintos);7 ferramentasPython aprovadas; análise sem issues.
16 testes focados UI/domínio e16core/benchmark aprovados, incluídos nos144.
APK normal: b4c29c34f87e9ce7c484e6dbd6c975d31ccc25f804783ed82c4587fe408ddeab.
APK diagnóstico: 76d91650ce2481d7502a7369edd8d86c26d6df271f4dc4aacc9fcf726f9b162b.
Ambos assinadosv2, certificadoSHA256 298b88ae2a5a8edf634ce19cffdf1656633ab60699ebae39f7261564d3642397, chave idêntica à base014.
Plugins câmera/SQLite/OCR e registradores MLKit preservados; canal screen_awake presente.
SchemaSQLitev5, lock, perfis, gates, imagemcache e ponteAndroid preservados; nenhuma coleção/rascunho apagado.
Pendências centralizadas: filtro/posição/nome/foto/motivo/ações; previewsem imagem arbitrária de impressão inferida.
Inglês em novasleituras automáticas; dadosantigos e escolha manualpreservados; aliases/faces indexados.
Impressãoúnica assumida apenas comnomeexato, queryglobalEnglishcompleta/fresca/mesmoOracle e evidência semconflito.
Footercúbicogray preserva pixels4casos eJPEGdo input632x883; benchmarknotebook med1.008025s→.286825s; não élatência/acertoS22medidos.
Diagnóstico separa footerprepare/arquivo/native; MTG_LEGACY_FOOTER=true permitecaminho antigo paraA/B.
Coletor registra quedadeUSB/reconecta/replaydeduplicado; Androidbuffer limitado podeperderlinhas.
Semnova validaçãofísicado015/Bolha; catálogo/motorvisualantesOCR/distribuição permanecementregas seguintes.

## 0.1.15 — consultas/cache e diagnóstico

0.1.15+16, versionCode2016, br.com.henrique.mtg_vault, ARM64 exclusivo, min24/target36.
143 testes completos mais2casosUI adicionais (145distintos);7 ferramentasPython aprovadas; análise sem issues.
17 testes focados UI/domínio e16core/benchmark aprovados, incluídos nos145.
APK normal: 15f1aeee977c0daae25d9cf871790c1338ff8beddd58dcbdbeb8e544065ea124.
APK diagnóstico: b94de463cfa6532e5a149e9fa4075f364ea737ba0a0c8f37bcf6bd49de1bbb99.
Ambos assinadosv2, certificadoSHA256 298b88ae2a5a8edf634ce19cffdf1656633ab60699ebae39f7261564d3642397, chave idêntica à base014.
Plugins câmera/SQLite/OCR e registradores MLKit preservados; canal screen_awake presente.
SchemaSQLitev5, lock, perfis, gates, imagemcache e ponteAndroid preservados; nenhuma coleção/rascunho apagado.
Pendências centralizadas: filtro/posição/nome/foto/motivo/ações; previewsem imagem arbitrária de impressão inferida.
Inglês em novasleituras automáticas; dadosantigos e escolha manualpreservados; aliases/faces indexados.
Impressãoúnica assumida apenas comnomeexato, queryglobalEnglishcompleta/fresca/mesmoOracle e evidência semconflito.
Footercúbicogray preserva pixels4casos eJPEGdo input632x883; benchmarknotebook med1.008025s→.286825s; não élatência/acertoS22medidos.
Diagnóstico separa footerprepare/arquivo/native; MTG_LEGACY_FOOTER=true permitecaminho antigo paraA/B.
Coletor registra quedadeUSB/reconecta/replaydeduplicado; Androidbuffer limitado podeperderlinhas.
Semnova validaçãofísicado015/Bolha; catálogo/motorvisualantesOCR/distribuição permanecementregas seguintes.

## 0.1.16 —15/10/2026
Suíte completa166testesaprovados; mais2regressõesDowninTheValley nosperfisRápido/Equilibrado,total168distintos.23testespolíticafinalpassaram,37revisão/domínio/legacy e27regressõespassaram, incluídosnototal. Análisefinalsemissues. Nenhumtestefísico016concluído; teste015emRESULTADO_TESTE_015.md. Não confundirimpressãoassumidapreferidacomediçãolida. Chave/schema/OCR/câmera/perfis/cache/redepreservados.
