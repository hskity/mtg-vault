# Auditoria independente do MTG Vault 0.1.12

14/10/2026. Auditoria de código, fontes primárias e experimentos controlados no Linux. Sem subagentes. O aplicativo, a chave, o schema e o APK anterior foram preservados; hashes antes/depois conferidos. Foram acrescentados apenas documentos e probes externos ao aplicativo. Nenhuma troca de motor, refatoração ou criação de modos neste pedido.

## Diagnóstico executivo

**O caminho atual tem uma limitação estrutural de cadência: transforma cada tentativa em fotografia JPEG, preparação, arquivo para OCR, resolução de catálogo e persistência, e só então retoma a análise de vídeo e avisa o usuário.** Essa estrutura é diferente de reconhecer continuamente quadros do vídeo. Isso não prova que seja necessário reescrever o motor, nem que OCR seja inviável. Há custos pontuais confirmados e grandes tempos físicos ainda desconhecidos.

**O segundo problema é a definição de sucesso.** O beep e o contador podem representar uma sugestão guardada, com reimpressão pendente ou pouca evidência. Nome, arte, impressão e coleção final são etapas distintas. Antecipar o beep ou adiar uma consulta pode melhorar a fluidez, mas não comprova mais cartas corretamente catalogadas por minuto incluindo revisão.

**Não há base para prometer equivalência ao Delver, atribuir o atraso ao Flutter, nem afirmar que a lentidão após cerca de 16 cartas foi resolvida no S22.** O teste de 120 tentativas não mostrou essa quebra no subsistema simulado. Câmera, OCR nativo, thermal throttling e interação humana ficaram fora dele.

**Minha proposta anterior de três perfis e de prioridade por impressão comum/preço merece correção.** Os perfis alteram esforço, tamanho do OCR e exigência de revisão; não são três motores nem têm precisão calibrada. O preço influencia uma escolha em empate sem evidência física e a marca `inferred` não obriga escolha individual antes da confirmação global. A auditoria reproduziu esse comportamento. Isso prejudica a validade do indicador “identificadas”.

## Estado local e histórico

Raiz real: `/home/skity/.codex/.chatgpt-projects/g-p-6ac130c499e08191a03e2cd84724cd5d/retomada/mtg_vault`. Único `pubspec.yaml` do app encontrado em /home/skity, excluindo SDKs/caches. Versão **0.1.12+13**, APK ARM64 versionCode **2013**; applicationId `br.com.henrique.mtg_vault`, schema SQLite v5. Checkpoint de entrega: `retomada/CHECKPOINT_012.md`. `docs/CHECKPOINT_018.md` corresponde à antiga **0.1.8**, não a 0.1.18. A pesquisa evitou confundir nomes de documentos com versões.

Não existe repositório Git nessa raiz nem no espelho do projeto: `git status/log/rev-parse` retornam “not a git repository”. Portanto não há commits, branch ou diff Git a inventar. O histórico recuperável são checkpoints, ZIPs de base/entrega e `alteracoes_011.diff`/`alteracoes_012.diff`. `base_012_antes_auditoria.zip` e `estado_inicial_sha256.json` registram o estado desta auditoria. `sources/` permaneceu somente leitura. Não foi substituído código pelo ZIP 0.1.9 nem usado /workspace.

O APK existente já tinha 113 testes aprovados e análise limpa. Nesta auditoria passaram **30 testes selecionados**, incluindo 3 probes, sessão de 120 tentativas, 100 leituras auxiliares, cancelamento/reset/saída, persistência e fallback de OCR. Em seguida passaram **4 probes isolados**, três deles repetidos e um novo de serialização de candidatos. Isso significa 31 casos distintos nesta seleção, não 34. Não houve aparelho conectado em `adb devices -l`.

## Delver Lens: o que se sabe e o que não se sabe

| Categoria | Evidência e limite |
|---|---|
| Fato documentado, Android Lens | O desenvolvedor diz que Lens usa uma versão mais rápida do modelo chamado lambda do Delver X. O próprio site separa Lens Android de X web/iOS. Isso não publica arquitetura, formato de descritor ou execução local/remota. [Site oficial](https://delver.app/). |
| Fato documentado, instruções Android | A descrição publicada pelo desenvolvedor pede borda da carta visível e boa luz/contraste; informa reconhecimento da carta inteira. “Carta inteira” não determina se há OCR, rede neural, hash ou outro algoritmo. [Descrição oficial na Play Store](https://play.google.com/store/apps/details?id=delverlab.delverlens). |
| Fato documentado, material do desenvolvedor | Tutoriais ressaltam reflexos, sombras e contraste. O changelog registra atualizações de base, correções de reconhecimento de edição e melhorias de velocidade, sem benchmark comparável ou algoritmo. [Tutoriais/changelog Lens](https://www.delverlab.com/). O changelog resumido em delver.app contém datas inconsistentes; não o usei para afirmar a versão instalada. |
| Observação relatada | Você percebe Lens praticamente instantâneo no mesmo S22. É uma observação relevante do usuário; não é uma temporização feita nesta auditoria e não esclarece por si só se a impressão foi corretamente resolvida. |
| Hipóteses técnicas | Análise contínua, base preparada ou candidatos visuais podem explicar parte da experiência. Precisam de teste, não são descrição do concorrente. |
| Indisponível | Algoritmo de lambda, arquitetura Android, formato/tamanho dos índices, uso de acelerador, latência de impressão, dependência de rede no reconhecimento e precisão com o nosso lote. A informação de funcionamento offline no FAQ geral/sincronização ou sobre preços/texto Oracle não prova reconhecimento Android offline. |

Não atribuo ao Delver ORB, pHash, embeddings, CNN, OCR ou servidor. O protocolo separado compara Lens **Android** instalado com Vault, e não X/web/iOS.

## Caminho completo do Vault

```mermaid
flowchart LR
  A[Vídeo YUV] --> B[Amostra de luminância e gates]
  B --> C[Parar análise e tirar foto JPEG]
  C --> D[Decodificar e preparar crop, qualidade e miniatura]
  D --> E[Arquivo e OCR Latin]
  E --> F[Rodapé adicional se necessário]
  F --> G[Candidatos locais ou Scryfall]
  G --> H[Impressão sugerida ou dúvida]
  H --> I[Persistir pendência]
  I --> J[Retomar análise e feedback]
  J --> B
  I --> K[Revisar e conferir reimpressões]
  K --> L[Confirmar impressão e acabamento]
  L --> M[Transação na coleção]
```

“Detectar carta” hoje é uma heurística de contraste/detalhe na região do guia; não há detector semântico de carta no caminho padrão. A detecção de bordas do piloto opcional não decide o instante de captura.

| Etapa / arquivo e função | Necessária em toda leitura? / tempo disponível | Trabalho e dependências atuais | O que poderia sair do caminho crítico; evidência necessária |
|---|---|---|---|
| Abertura: `scanner_screen._initialize`, `EditionLibrary.load/_index`, `VisualExperiment.load` | Uma vez por entrada no scanner; tempo S22 não medido | JSON de edições selecionadas e do piloto são lidos/decodificados antes da câmera. O piloto é carregado mesmo desligado. Até 5 edições × 20 MB serializados não equivalem a orçamento real de heap. | Carregamento seletivo/lazy pode reduzir primeira leitura. Medir partida com 0/1/5 edições; garantir que a primeira consulta local já tenha índice disponível. |
| Vídeo/qualidade: [_startMonitoring](/home/skity/.codex/.chatgpt-projects/g-p-6ac130c499e08191a03e2cd84724cd5d/retomada/mtg_vault/lib/features/scanner/scanner_screen.dart:627), [FrameQualityGate.observe](/home/skity/.codex/.chatgpt-projects/g-p-6ac130c499e08191a03e2cd84724cd5d/retomada/mtg_vault/lib/recognition/frame_quality.dart:182) | Para disparo automático; manual não exige gate verde. Tempo CPU S22 desconhecido | Plugin entrega planos YUV; app usa apenas luminância 96×136. Ignora amostras com intervalo menor que 160 ms, mas essa decisão ocorre depois da entrega pelo plugin. Contraste/detalhe não prova carta. | Medir custo de entrega/cópia por quadro e idade do quadro. Não prescrever nativo/isolate se a amostragem não dominar CPU/jank. |
| Seleção: timer de `scanner_screen._openCamera`, [QuickScanGate.shouldRead](/home/skity/.codex/.chatgpt-projects/g-p-6ac130c499e08191a03e2cd84724cd5d/retomada/mtg_vault/lib/recognition/quick_scan_gate.dart:75) | Protege estabilidade/duplicação; duração depende de estado | Estabilidade configurada 240/800 ms, amostragem 160 ms, timer 200 ms. Cooldown mínimo 900 ms desde o início da tentativa; troca/guia vazio requer 320 ms; carta igual pode ser reprocessada depois de 3 s; erro espera 2 s. | Teste de gates calcula primeira captura no tick 800/1200 ms desde origem artificial, antes de foto/OCR. Não somar todas as esperas: várias se sobrepõem e algumas só valem em erro/duplicação. Qualquer redução precisa preservar tremor, mesma arte/edição diferente, cópias e falsas capturas. |
| Foto: [_runCapture](/home/skity/.codex/.chatgpt-projects/g-p-6ac130c499e08191a03e2cd84724cd5d/retomada/mtg_vault/lib/features/scanner/scanner_screen.dart:790) | A implementação atual exige foto em todas as tentativas; necessidade arquitetural não provada | Para stream, pede `veryHigh`, recebe foto em arquivo JPEG e a relê em bytes. `capture` do log agrega parada + fotografia. Não separa os dois tempos. | A/B com quadro de vídeo é um experimento, não troca imediata. Confirmar que vídeo tem rodapé legível e que conversão/rotação não anulam a economia. O conversor ML Kit instalado não aceita os três planos YUV diretamente por `fromBytes`; suporta NV21/YV12 nesse caminho. |
| Preparação: [prepareOcrInput](/home/skity/.codex/.chatgpt-projects/g-p-6ac130c499e08191a03e2cd84724cd5d/retomada/mtg_vault/lib/recognition/ocr_service.dart:84) / `_cropImage` | Crop/alinhamento necessário; JPEG, miniatura e qualidade na mesma barreira não são inevitáveis | Decodifica JPEG, aplica orientação/rotação, copia crop, limita largura 1100/1400/1800, gera JPEG, luminância e miniatura em `compute`. Ainda há cópias, codificação e retorno de buffers. | Benchmark anterior Linux, mesma imagem: 1410.21→769.93 ms mediana de CPU de preparação; p95 1661.68→884.02. Não mede S22. Miniatura poderia ser produzida depois do primeiro reconhecimento, se durabilidade/latência real justificar. Não adicionar isolates apenas por serem assíncronos. |
| Reconhecimento: [OcrService._read](/home/skity/.codex/.chatgpt-projects/g-p-6ac130c499e08191a03e2cd84724cd5d/retomada/mtg_vault/lib/recognition/ocr_service.dart:134) | No fluxo atual, OCR da carta/guia inteira sempre; reforço do rodapé só em campo ausente/corrigido/conflitante | Escreve crop em pasta temporária; native InputImage lê esse arquivo. ML Kit Latin é reutilizado, vem empacotado e não depende de API remota para OCR. Plugin produz detalhes de blocos/elementos/símbolos que o app em grande parte descarta. | Tempo nativo S22 desconhecido. Medir primeira/segunda passagem, pixels do rodapé e frequência de fallback. OCR direcionado a título + rodapé pode poupar texto de regras, mas pode perder layout antigo/alternativo. Caracteres legíveis/foco precisam prevalecer sobre mera largura fixa. |
| Piloto visual: [VisualExperiment.shortlist](/home/skity/.codex/.chatgpt-projects/g-p-6ac130c499e08191a03e2cd84724cd5d/retomada/mtg_vault/lib/recognition/visual_experiment.dart:240) | Opcional, desligado por padrão | Depois do OCR, decodifica novamente, detecta/retifica e ranqueia até 200 referências. Dois computes sequenciais; descritor é RGB 12×8 da arte, não embedding ou pHash. Depende do nome extraído para complementar o resolvedor. | Não é a estratégia B. Não evita OCR nem busca de rede, e não resgata nome ausente. Limitar a experimento até medir recall/top-k, desconhecidas e ganho total. |
| Candidatos/impressão: [PrintResolver.resolve](/home/skity/.codex/.chatgpt-projects/g-p-6ac130c499e08191a03e2cd84724cd5d/retomada/mtg_vault/lib/recognition/print_resolver.dart:129), [EditionLibrary.candidates](/home/skity/.codex/.chatgpt-projects/g-p-6ac130c499e08191a03e2cd84724cd5d/retomada/mtg_vault/lib/data/edition_library.dart:139), [Recognition.suggestedPrint](/home/skity/.codex/.chatgpt-projects/g-p-6ac130c499e08191a03e2cd84724cd5d/retomada/mtg_vault/lib/recognition/print_resolver.dart:34) | Identificar impressão é necessário; todas as buscas não | Índices locais em Map por nome/rodapé já existem. Fora das edições escolhidas: exata→reimpressões ou busca→fuzzy→prints, com paginação sequencial. Equilibrado adia reimpressões no caminho completo. Scores como .97 são constantes heurísticas, não probabilidades calibradas. | Catálogo local compacto/indexado pode evitar rede. Nome confiável ou set+número permite terminar cedo só com estado explícito de validação. Mesma arte/rodapé preservado, variantes e idiomas impedem tratar todo match como exato. |
| Rede/cache: [ScryfallClient._get](/home/skity/.codex/.chatgpt-projects/g-p-6ac130c499e08191a03e2cd84724cd5d/retomada/mtg_vault/lib/data/scryfall_client.dart:201), [ScryfallClient._request](/home/skity/.codex/.chatgpt-projects/g-p-6ac130c499e08191a03e2cd84724cd5d/retomada/mtg_vault/lib/data/scryfall_client.dart:234) | Não em hit local/cache; necessária para desconhecida sem base | Todas as consultas, inclusive hits, entram na mesma fila. Miss impõe 500 ms entre inícios; grava cache SQLite antes de retornar, redecodifica JSON mesmo no cache quente. Memória do payload: 128 entradas/8 MB; persistente: 512/32 MB. | Probes: consultas novas subsequentes ~0,5 s mesmo com HTTP simulado instantâneo; hit quente em mediana 0.46 ms, p95 1.10 ms. Hit bloqueado por miss em voo por 104.67 ms no ensaio de espera 100 ms. Não há motivo para obrigar hit a aguardar rede. Espaçamento só adiciona o saldo não coberto por câmera/OCR/HTTP anterior. |
| Persistência da leitura: [_stage](/home/skity/.codex/.chatgpt-projects/g-p-6ac130c499e08191a03e2cd84724cd5d/retomada/mtg_vault/lib/features/scanner/scanner_screen.dart:171), [saveScanDraft](/home/skity/.codex/.chatgpt-projects/g-p-6ac130c499e08191a03e2cd84724cd5d/retomada/mtg_vault/lib/data/collection_store.dart:149) | Sim, antes do sinal de leitura guardada | Uma linha SQLite por tentativa aceita; thumbnail reduzida; JSON completo de todos os candidatos e também do selecionado. `toRow` é síncrono na UI. Campos do contador são atualizados O(1); `fold` da sessão está em recuperação/revisão/reset, não em cada quadro. | Gravação não deve ser adiada para depois de um beep de sucesso. Otimizar payload/IDs só se perfil revelar custo relevante. Probe com 512 repetições de uma carta real serializa 2.98 MB por draft, mediana 15.21 ms no Linux; isso não é heap medido nem lote real. |
| Feedback/próxima: [_notifyReady](/home/skity/.codex/.chatgpt-projects/g-p-6ac130c499e08191a03e2cd84724cd5d/retomada/mtg_vault/lib/features/scanner/scanner_screen.dart:346), [ScanFeedback.accepted](/home/skity/.codex/.chatgpt-projects/g-p-6ac130c499e08191a03e2cd84724cd5d/retomada/mtg_vault/lib/recognition/scan_feedback.dart:7), `scanner_screen._runCapture.finally` | Feedback e retomada necessários; sequência atual não necessariamente | Apaga foto temporária, reinicia stream/reset de qualidade e só depois emite áudio/haptic. `_monitoring=true` é posto após pedir stream, sem aguardar primeiro quadro; não prova gate pronto. Beep/haptic têm timeout de 2 s cada em falha. Foco inicia na abertura ou toque; não encontrei reinício forçado de foco em toda leitura normal. | Separar reinício do stream, primeiro quadro, áudio solicitado/audível e próxima captura realmente habilitada. Um beep antecipado sozinho não aumenta reconhecimento/correção. |
| Revisão/coleção: [_verifyPrints](/home/skity/.codex/.chatgpt-projects/g-p-6ac130c499e08191a03e2cd84724cd5d/retomada/mtg_vault/lib/features/scanner/session_review_screen.dart:293), [commitScanDrafts](/home/skity/.codex/.chatgpt-projects/g-p-6ac130c499e08191a03e2cd84724cd5d/retomada/mtg_vault/lib/data/collection_store.dart:181) | Necessária para inferências/alternativas; lote sempre confirmado pelo usuário | Reimpressões agrupadas por print ID, consultas sequenciais, resultado vencido/erro/cancelamento conserva pendência. Confirmação final é transação. UI de revisão usa `ListView.builder`; não reconstrói/decodifica a lista inteira a cada quadro. | Contar o tempo humano e todos os erros. Campos inferidos precisam escolha explícita; hoje [ScanDraft.ready/toCollection](/home/skity/.codex/.chatgpt-projects/g-p-6ac130c499e08191a03e2cd84724cd5d/retomada/mtg_vault/lib/domain/scan_draft.dart:53) não bloqueia apenas por `inferred`. Guardar ID bruto não resolve ambiguidade física. |

### O que a instrumentação existente mede incorretamente ou não mede

`MTG_SCAN` começa no disparo da foto, não na entrada física. `capture` mistura stop stream + foto; `ocr` inclui releitura/preparação/arquivo/OCR; `scryfall` inclui o piloto visual; `finished` agrega limpeza, retomada e feedback. RSS é amostrado a cada 10 tentativas, não separa heap Dart/nativo/GPU. Não há correlação completa de emissão do áudio com o instante em que ele foi ouvido.

`_guideEntry` usa contraste/detalhe: pode marcar o fundo como carta. Ao trocar diretamente uma carta por outra, `_hadCard` pode continuar verdadeiro e não gerar novo instante; ao final do beep `_guideEntry` vira null. Portanto `guide_estimate_to_feedback` não é uma medida confiável para todas as cartas. Não derive percentis de entrada→impressão desses logs.

Não há evento independente de nome inicial válido nem impressão validada, nem comparação com ground truth.

| Métrica física pedida | Resultado desta auditoria |
|---|---|
| Entrada→nome inicial; entrada→impressão resolvida | Mediana/p95 indisponíveis; OCR/identidade pré-gerados nos testes não são medidas de câmera. |
| Entrada→persistência/feedback; apto à próxima | Mediana/p95 indisponíveis; logs agrupam etapas e o marco de entrada é incompleto. |
| Acerto de nome; impressão; erros aceitos automaticamente | Taxas físicas indisponíveis. Captura não adiciona automaticamente à coleção; aceitação global de sugestão equivocada é possível e foi reproduzida. |
| Pendências/duplicações e produtividade com revisão humana | Indisponíveis no S22. Simulação programa 10 pendências/10 erros e não valida proteção física de repetidas. |

Não preencher dados indisponíveis com zero nem transformar 100 sugestões de mock em 100 acertos. O contador “identificadas” usa `selected != null`, podendo incluir `inferred`/`needsPrintCheck`. O protocolo usa vídeo externo e resultado final verificado para contornar isso agora; uma instrumentação futura deverá manter esses estados separados e contar resultados falhos/cancelados.

## Gargalos confirmados versus hipóteses

**Confirmado por código/probes:** espaçamento de 500 ms em miss próximo de outro request; hit quente aguardando a fila de rede; várias consultas sequenciais nos caminhos incompletos/Rigoroso; JPEG/arquivo/retomada por tentativa; estabilização quantizada; reprobe de carta igual após 3 s; piloto visual adiciona trabalho depois do OCR; payload de candidatos cresce linearmente; inferência/preço pode habilitar confirmação global. Nem todo custo confirmado é o maior gargalo no S22.

**Ainda não medido no S22:** custo dominante de captura/rebind CameraX; preparação versus OCR versus transporte do plugin; qualidade perdida pelos limites de largura; quantidade de consultas/reimpressões e tempo humano por carta; jank de JSON/miniaturas; envelhecimento de quadros na ponte; aquecimento/thermal throttling; timeout nativo deixando recurso ocupado. Os percentuais de precisão ou uma meta de 0,5 s seriam inventados.

| Hipótese | Menor teste que a distingue |
|---|---|
| Foto/retomada domina | 20 capturas no S22 com timestamps separados stop/foto/read/start/primeiro quadro; repetir sem OCR/API e com o mesmo preset. |
| OCR de regras e resolução fixa dominam | As mesmas 20 fotos com full-guide versus título+rodapé, contando primeira/segunda passagem, pixels das letras e ground truth. Incluir antigas/layouts especiais, sem aceitar silêncio como acerto. |
| Rede/serialização é a maior espera | 20 cartas novas versus 20 repetidas, logs de cada URI/queue/cache/wait/HTTP/write; repetir em base preparada offline. Não reduzir chamadas se gerar impressão incerta. |
| Cache por edição favorece indevidamente uma impressão | Mesma arte, mesmo nome, impressão fora das edições escolhidas; conferir alternativa e ID final. Medir taxa de rejeição fora da base e posterior revisão. |
| Retenção de candidatos/imagens causa degradação | ≥100 leituras, registrar candidatos/bytes por draft, PSS/heap/nativo/imageCache/filas em início/meio/fim. Repetir lote com poucas e muitas candidatas. Crescimento esperado de sessão não é vazamento. |
| Calor/erro persistente explica sessões longas | ≥100 leituras sem carregar o celular, rede/lanterna constantes, thermal status/temperatura/frequência, latência e timeouts; repetir depois de esfriar. Não reiniciar câmera periodicamente como tratamento. |
| Fila de quadros antigos pela ponte | Contar quadros capturados/entregues/ignorados e idade usando timestamp do sensor numa medição Android específica. Native ImageProxy fechado não prova que o consumidor Dart só recebe o quadro mais novo. |

## Sessões longas: resultados executados

O teste principal usa **120 tentativas** para cada scheduler: 100 sugestões, 10 não resolvidas e 10 erros programados; miniaturas/isolate/SQLite são reais, OCR/API são simulados e rede de imagens fica bloqueada. As mesmas entradas e o mesmo resolvedor Equilibrado atual são usados nos dois schedulers. “Fila antiga” reconstrói apenas o cache 0.1.9: **não é uma comparação do aplicativo inteiro 0.1.9 contra 0.1.12**. O ensaio não passa pela câmera, UI ou QuickScanGate: repetição de fixtures não mede a proteção física contra duplicação. A revisão atribui/corrige selecionados e limpa needsPrintCheck programaticamente, sem consultar reimpressões nem medir uma pessoa. Portanto sua produtividade e o tempo de revisão não representam catalogação real.

Mediana convencional e p95 nearest-rank derivados das amostras brutas; valores em ms. RSS é do processo de teste Linux em MiB, não memória do Android.

| Scheduler | Trecho | Mediana | p95 | RSS mín–máx MiB |
|---|---|---:|---:|---:|
| Fila antiga reconstruída | início 1–24 | 25.55 | 38.84 | 166.1–186.8 |
| Fila antiga reconstruída | meio 49–72 | 24.88 | 29.95 | 174.4–186.4 |
| Fila antiga reconstruída | fim 97–120 | 23.29 | 28.32 | 174.9–187.3 |
| Fila atual | início 1–24 | 24.03 | 36.30 | 179.5–196.8 |
| Fila atual | meio 49–72 | 22.09 | 29.15 | 180.6–197.1 |
| Fila atual | fim 97–120 | 25.37 | 33.59 | 180.5–192.2 |

Fila antiga: pico **110 pendentes/105 esperando**. Fila atual: **3 pendentes/0 esperando**. O total de sugestões/erros é igual por construção do mock. Na fila atual, tentativas 15/16/17 demoraram 27.96/25.20/24.84 ms; não houve quebra nesse ponto neste ensaio. Os dados não demonstram uma redução geral de latência causada pelo cache nem uma garantia de ausência de vazamento.

A execução roda fila antiga antes da atual no mesmo processo: JIT, GC e alocações anteriores afetam RSS/latência. O início/fim do RSS atual foi 184.01→184.38 MiB, mas não se deve transformar esse delta em benefício físico. Os números de milhares de cartas/minuto que o teste calcula refletem mocks e revisão instantânea; **não os uso como produtividade do Vault**.

O teste auxiliar de 100 leituras também passou, recuperando as 100 pendências após reabrir SQLite. Ele omite `ScanProfile`, usa o caminho legado do resolvedor e calcula miniatura separadamente: cobre integridade/fila/persistência, não a preparação nem a cadência completa da 0.1.12. A auditoria deixou essa limitação explícita em vez de tratar o nome do teste como validação física.

Recursos: um OCR ativo por serviço e reconhecedor reutilizado/fechado na saída; timer cancelado; câmera descartada em saída/background; arquivos normais apagados em finally; plugin CameraX instalado fecha ImageProxy ao entregar e remove analyzer no cancelamento. O cache oficial é singleton do app, não uma nova instância por carta. `Future.timeout` não cancela automaticamente o trabalho native/compute; atraso real após timeout e fechamento esperando native são hipóteses a testar. Timeout de foto antes de obter o caminho também pode deixar arquivo nativo fora da limpeza conhecida. Não foi observada/provada fuga de recursos neste Linux.

## Estratégias sem escolha antecipada

| Critério | A — OCR otimizado + catálogo local indexado | B — candidatos visuais locais + OCR direcionado | C — decisão adaptativa por evidência |
|---|---|---|---|
| Primeira leitura | Inicialização de OCR/base; medir carga fria. Catálogo compacto evita JSON enorme em heap. | Preparação/abertura de referências e eventual modelo; pode ser maior, não “instantânea” garantida. | Inicializa componentes usados; lazy pode ajudar ou mover atraso para primeira carta difícil. |
| Leituras contínuas | Evita rede com set/número/nome indexados; foto/arquivo/OCR ainda podem dominar. | Pode identificar arte cedo; impressão só conclui com metadados discriminantes. | Usa caminho curto quando há evidência forte; não executar dois caminhos caros em toda carta. |
| Acerto do nome | Limitação de foco, script Latin, tipografia/idioma/layout; não depende de arte conhecida. | Recall/top-k em arte conhecida pode ajudar nomes estilizados; desconhecida deve ser rejeitada. | Fallback combina vantagens, mas thresholds precisam calibrar em lote separado. |
| Acerto da impressão | Set+número+idioma confiáveis são fortes; antigas/reimpressões/variantes exigem mais evidência. | Mesma arte pode gerar vários print IDs indistinguíveis; OCR de rodapé/símbolo e revisão continuam. | Nunca vencer set/número confiáveis usando preferência de edição ou preço. |
| Memória/armazenamento | Metadados normalizados e índices SQLite; maior cobertura offline custa distribuição/atualização. | Hashes pequenos; descritores/embeddings/índices podem ser muito maiores. Separar arte de mapa arte→prints. | Soma de bases/componentes se ambos residentes; exige orçamento, lazy e limite de trabalho. |
| Bateria/calor | JPEG, decode e OCR por tentativa; reduzir pixels/repetições pode ajudar, precisa medição. | Inferência contínua pode aumentar calor; processar só latest em cadência limitada. | Pode reduzir trabalho médio ou piorá-lo se fallbacks se acumularem; medir consumo e p95. |
| Offline/atualização | Completo só para impressões presentes no catálogo; cache por URL não garante todas as consultas necessárias. | Completo só com referências e metadados locais correspondentes; atualização deve ser atômica/versionada. | Explicitar disponibilidade; desconhecida fica pendente, não provável edição preparada. |
| Complexidade/manutenção | Menor desvio da base atual; importação/índices/atualização e layouts ainda são trabalho. | Maior: base visual, rejeição de desconhecidas, recuperação top-k e domínio câmera. | Maior lógica/testes/observabilidade; vale só se bater A/B em tempo total e qualidade. |

**Linhas de base visuais a testar antes de modelo maior:**

- Hash perceptual de arte alinhada (pHash/dHash): pequeno e barato para semelhança; sensível a recorte/perspectiva/reflexo e incapaz de separar a mesma arte em edições diferentes. A descrição oficial de [pHash](https://www.phash.org/docs/design.html) oferece hashes binários/edge-based; isso não valida nossa câmera.
- Descritores locais como ORB: pontos e descritores binários toleram melhor certas rotações/oclusões; podem falhar em arte lisa/reflexo e ainda não determinam edição de arte idêntica. [Documentação OpenCV ORB](https://docs.opencv.org/4.x/d1/d89/tutorial_py_orb.html).
- Embedding compacto: inferência + busca por similaridade, dependente de dados representativos e calibração de desconhecidas; não transforma distância em certeza de impressão. Comparar busca exata como baseline com aproximada, medindo recall e custo de índice. [Orientação do projeto Faiss](https://github.com/facebookresearch/faiss/wiki/Guidelines-to-choose-an-index). Não recomendo instalar Faiss nem um modelo agora.

O piloto atual usa cor média em 96 células (288 inteiros), limiar .65 e top 8; não é uma dessas linhas de base robustas. O ensaio histórico tem **3 imagens oficiais/15 transformações sintéticas**, OCR/API simulados: visual mediana 98.68 ms/p95 163.31 ms no Linux. OCR correto foi fornecido pelo teste; passar a asserção não comprova que o visual resolveu a impressão. Seu detector de contraste/maior componente e homografia não garantem bordas reais. A/B deve contar borda encontrada corretamente, recall top-k, erros de retificação e ganho em OCR/revisão; sleeves/fundo semelhante/reflexo podem causar erro. Se falhar, manter foto original e fallback; retificação não deve ser obrigatória sem benefício medido.

### Escala e distribuição

Metadados oficiais consultados em 14/10/2026; baixei **só a resposta do endpoint**, não o catálogo. Campo atual é `compressed_size`, para JSONL gzip; não confundir com heap ou banco instalado. [Endpoint oficial bulk](https://api.scryfall.com/bulk-data), resposta preservada em `scryfall_bulk_metadata.json`.

| Pacote oficial | Tamanho comprimido informado (MB decimais) | O que não entrega sozinho |
|---|---:|---|
| oracle_cards | 24.95 | Uma só carta por Oracle não é catálogo de impressões. |
| unique_artwork | 38.29 | Metadados não incluem pixels, descritores ou índices de câmera. |
| default_cards | 79.72 | Metadados não incluem pixels, descritores ou índices de câmera. |
| all_cards | 400.66 | Metadados não incluem pixels, descritores ou índices de câmera. |

Para ilustração de escala, **N=100 mil artes é uma hipótese de engenharia, não contagem do catálogo atual**: hash de 64 bits ocupa 0,8 MB; RGB de 288 componentes em bytes ocupa 28,8 MB; embedding de 128 dimensões int8 ocupa 12,8 MB, float32 51,2 MB; ORB com 100 descritores de 32 B por arte ocupa 320 MB, antes de keypoints. Somam-se IDs, mapa arte→impressões/face/idioma, índice, modelo e buffers. Listas Dart/JSON têm overhead e não equivalem a bytes empacotados. Uma busca linear RGB de 288 componentes exige 28,8 milhões de diferenças por consulta nesse exemplo; extrapolar piloto de 200 para catálogo inteiro sem índice é inadequado.

Hipótese adicional: 100 mil imagens a 15 KB somam 1,5 GB; a 50 KB, 5 GB, sem cache/overhead. Estes são cálculos com médias escolhidas, não download medido. Não distribuir o catálogo de pixels inteiro junto do APK por padrão. Extrair descritores uma vez, distribuição compacta/versionada, atualização incremental/atômica e mapeamento de arte a prints são possibilidades a orçar, com regras de uso da fonte. Cinco edições/200 referências provam apenas um protótipo restrito.

Scryfall pede tráfego **abaixo de 10 requests/s** e recomenda bulk para muitas buscas simples; 429 precisa ser respeitado. Isso permite avaliar um limitador menos conservador que 500 ms (por exemplo150ms, com folga), mas não aumentar paginação/retry irresponsavelmente. [FAQ oficial de limites e bulk](https://scryfall.com/docs/faqs/i-m-having-trouble-accessing-the-scryfall-api-or-i-m-blocked-17). Preparar índice local dá benefício offline mais estrutural do que simplesmente acelerar chamadas.

## Identificação correta: casos e lacunas

| Caso | Proteção atual e evidência | Lacuna/critério de teste |
|---|---|---|
| Mesma arte em edições/reimpressões | Testes e consulta de possíveis reimpressões, que pode ser adiada. Piloto inclui duas artes iguais. | Arte nunca escolhe edição sozinha; consultar nem sempre cobre todo tratamento/rodapé preservado. Medir ID físico correto e tempo da revisão. |
| Alternate art, borderless, showcase | Preserva print IDs, candidatos e campos de variante. | Sem métrica de símbolo/tratamento visual nem base de fotos real; empates não podem ser decididos por preço/comum. |
| Nomes estilizados/idiomas/MDFC | Matching inclui nome/printed name/faces e fallback de título. | OCR empacotado é Latin e parser exige letras latinas; nomes CJK/cirílicos não ficam cobertos só porque há lang JA/RU. Duas faces e layouts precisam ground truth próprio. |
| Antigas sem rodapé moderno | Nome/search/fuzzy + revisão; teste de collector clássico. | Segunda passagem não cria campos ausentes; arte/símbolo podem ser mais úteis. Não usar alto score de nome como impressão. |
| Sleeves/reflexo/inclinação | Gate de luminância; piloto sintético e fallback conservador. | Sem fotos físicas anotadas; cores/hash/detector contrastivo podem confundir sleeve com carta. |
| Fora da base | Busca remota/manual; piloto nunca estabelece impressão sozinho. | Base de edições é prior parcial: medir desconhecida explicitamente, não selecionar variante existente para esconder erro. |
| Foil/etched | Escolha humana e disponibilidade de finish verificadas antes de commit. | Não há classificador de acabamento e cor/brilho da arte não é prova. Relatar acabamento separadamente. |
| Baixa confiança/score | Estado inferred, avisos, botão de revisão e confirmação global. | Scores fixos não são acurácia; empate por preço e inferred sem bloqueio individual foram reproduzidos. |
| Repetidas/cancelamento/reset/saída | Gates, tokens generation/session/attempt e remoção de gravação atrasada; testes passaram. Commit transacional sem adicionar lote duas vezes. | Preservar todos esses testes em qualquer A/B; medir falso bloqueio de cópia e perda de carta de arte igual. |

O limite de largura menor pode baixar custo mas apagar rodapé: o ML Kit recomenda representação suficiente das letras (ideal 16×16 pixels), não uma largura universal. [Documentação oficial Android](https://developers.google.com/ml-kit/vision/text-recognition/v2/android). Foil/etched e idioma desconhecido não devem ser preenchidos como observação visual.

## Recomendações priorizadas

Impacto é potencial no objetivo correto, não percentual prometido. Confiança distingue comportamento observado de benefício ainda hipotético.

| Prioridade | Recomendação | Impacto / esforço / risco | Confiança |
|---|---|---|---|
| P0 | Impedir confirmação de impressão inferida por empate/preço sem escolha individual; preço pode servir ao inventário, nunca à prova visual. Corrigir sem enfraquecer set+número confiáveis. | Alto para correção/medição; pequeno; aumenta pendências/tempo de revisão antes de otimizar. | Alta: reprodução direta. |
| P1 | Medir os quatro marcos e a revisão no S22 contra a mesma base, primeira/leitura seguinte, novas/repetidas/rede/avião. | Alto para decidir esforço; pequeno/médio; overhead de instrumentação deve ser controlado. | Alta necessidade; tamanho do ganho desconhecido. |
| P1 | Separar hit local/cache da fila de rede; avaliar limitador com folga abaixo de 10/s e manutenção de429/backoff. | Potencial alto em buscas novas/sequenciais; pequeno; carga maior de API. | Alta sobre espera imposta, média sobre impacto total físico. |
| P1 | Avaliar A com catálogo compacto/indexado de cobertura ampla, sem obrigar seleção de edições para existir offline. | Potencial alto em resolução; médio; distribuição, armazenamento e atualização. | Média: Map local já funciona, escala precisa orçamento. |
| P2 | A/B foto versus quadro e OCR direcionado; ajustar gates a partir de duplicações/qualidade medidas. | Potencial alto em cadência; médio; rodapé, câmera e falsa aceitação. | Média/baixa até medição Android. |
| P2 | Compactar/compartilhar candidatos por ID se crescimento/jank se confirmar; preservar campos necessários para revisão/offline. | Médio em sessões grandes; médio; mudança de persistência/recuperação. | Alta sobre crescimento linear, baixa sobre causa das 16 cartas. |
| P3 | B simples primeiro, C depois apenas se A/B vencer A em produtividade total sem perda de impressão. | Incerto; médio/alto; catálogo/inferência/domínio/desconhecidas. | Baixa para benefício atual; piloto não valida escala. |

**Manter:** OCR reutilizado, trabalho de imagem fora da UI já existente, transações e confirmação, cancelamento/reset/saída, proteção de cópias, flags de dados vencidos/reimpressões, tela acordada somente no scanner ativo, filas limitadas e miniaturas menores.

**Simplificar depois de medir:** três perfis de esforço versus uma política adaptativa transparente; dois controles independentes (Na mão/Alta precisão e Rápido/Equilibrado/Rigoroso) hoje criam até 6 combinações e confundem “precisão”. `requireStrongEvidence` é campo de configuração não consumido pela lógica; checks reais usam enum. Cache por edição deve ser ferramenta de preparação, não exclusão das outras impressões nem requisito de uso comum.

**Remover da decisão de impressão:** preço, preferência por tratamento comum como desempate de evidência igual, score não calibrado apresentado como certeza, contador de sugestão usado como acerto físico. **Substituir só com prova:** foto obrigatória por quadro; piloto RGB por baseline visual robusta; OCR como principal por híbrido. Não reiniciar câmera periodicamente, ampliar filas ou substituir Flutter/nativo sem localizar o custo.

## Uma única próxima tarefa proposta — não executada

**Bloquear a confirmação de uma impressão inferida sem escolha explícita, retirando preço/tratamento comum como decisão em empate de evidência.** Tocar apenas decisão de sugestão + estado de revisão/commit e testes; sem câmera, OCR, catálogo, modos, schema ou chave novos. Sugestões podem continuar visíveis para ajudar a revisão, mas não contam como impressão resolvida.

Critério de sucesso: (1) trocar apenas preços não muda uma impressão considerada resolvida; (2) duas edições com evidência equivalente permanecem pendentes e não entram no lote sem escolha; (3) set+número confiáveis continuam prevalecendo; (4) escolha manual permite confirmar; (5) duplicação/reset/saída/gravação atrasada e recuperação de sessão continuam corretos. Medir a carga adicional de revisão, sem prometer ganho de velocidade dessa correção. Mudança pequena, reversível por diff, necessária para que próximas comparações contem cartas corretas.

Depois disso, a decisão entre otimização pontual e mudança de motor deve usar o protocolo S22. Esta auditoria termina aqui e aguarda sua aprovação para essa tarefa.
