# MTG Vault 0.1.11 — execução das seis etapas

Base preservada: aplicativo local 0.1.10+11, snapshot anterior às alterações. Usuário autorizou todas as etapas e dispensou as pausas intermediárias. Sem subagentes. APK consolidado contém as mudanças das etapas que alteram o aplicativo. Código de assinatura, identificador e schema SQLite v5 preservados; novos atributos usam JSON retrocompatível nas pendências.

## Etapa 1 — sessões longas

Limites: pré-busca opcional até três tarefas, sem fila de espera; demanda de imagens até 32 pendências; cache de imagem em memória 512 entradas/disco 256 MB; cache API em memória 128 entradas e orçamento conservador de payload de 8 MB; API persistente 512 respostas/32 MB. Metadados de edições e piloto têm limites próprios. Índices incrementais evitam varrer o histórico da sessão e o diretório de fotos em cada captura. O cache não remove fotos das pendências nem dados das coleções. Logs de descartes são amostrados; nenhum arquivo de log ou foto completa é acumulado automaticamente.

Captura única, OCR reutilizado e stream/timer únicos foram preservados. Temporários são removidos. Timeouts agora sinalizam aborto HTTP e cobrem envio e corpo da resposta; pausa/pulo/saída invalidam consultas subsequentes e salvamentos. OCR nativo em curso não é declarado cancelado. Pausa também descarta a foto transitória. Recuperação da câmera continua ligada a falhas de stream, nunca a um contador de 16 cartas.

Comparação controlada com o mesmo lote em ambos os schedulers: 120 tentativas, 100 identificações simuladas, 10 fotos não resolvidas e 10 erros; cartas fáceis, nome sem rodapé, repetição e rede de imagens bloqueada. SQLite, miniaturas em isolate e revisão transacional reais; entradas OCR/API e decisões da revisão são dublês. Filas medidas: original pico de 110 pendências/105 esperando; atual 3/0. Quantidade de 110 pendências foi recuperada após reabrir SQLite; confirmação ficou bloqueada até a revisão explícita das fotos. Nenhuma carta entrou na coleção antes disso.

| Cenário/trecho | Mediana (ms) | p95 (ms) |
|---|---:|---:|
| Fila original · inicio | 60.49 | 124.59 |
| Fila original · meio | 63.10 | 76.73 |
| Fila original · fim | 62.07 | 78.95 |
| Fila limitada · inicio | 63.54 | 82.62 |
| Fila limitada · meio | 59.09 | 74.60 |
| Fila limitada · fim | 61.30 | 82.84 |

RSS foi medido no processo Flutter/Linux: aquecimento do runtime, outras fixtures e GC influenciam os resultados. Não é memória do S22 nem prova de vazamento/ausência de vazamento. O relatório JSON contém cada amostra. A taxa simulada incluindo gravação de revisão é uma medida do executor; não representa cartas físicas por minuto, porque câmera, OCR e interação humana não estão incluídos. Não há evidência de limite de 16 cartas nem causalidade física comprovada para a degradação original.

## Etapa 2 — caminho normal

Uma leitura inicial; rodapé extra somente quando necessário e permitido pelo modo. Trabalho pesado em isolate; miniatura calculada uma vez e reutilizada. Nenhuma espera por imagem oficial antes de persistir. Cache de memória/disco, consultas serializadas, intervalo mínimo de 500 ms para rede e resposta 429 preservados. Informações ausentes podem virar foto pendente; contradições sempre exigem revisão. Controles de pausa, retomada, pulo, foco, lanterna e saída continuam disponíveis; retorno atrasado não gera beep de sucesso nem cartas antigas após invalidação.

## Etapa 3 — edições e dados locais

Ajustes → Edições e dados locais. Até cinco edições selecionadas. Download só por ação explícita e confirmação de tamanho estimado, com contagem/tamanho real/progresso e cancelar. Usa páginas da pesquisa Scryfall, incluindo idiomas e variantes, sem uma consulta por carta. Orçamento 20 MB por edição/64 páginas; não instala dados truncados. Atualização após sete dias é indicada e feita explicitamente. Dados antigos são preservados quando download falha ou é cancelado. Remover a edição libera seus metadados.

Índices por nome e set/número consultam somente os dados relevantes. Evidência de outra edição escapa da preferência e usa busca global; nenhuma classificação forçada. Imagens não são baixadas junto dos metadados. Downloads de escala global não foram adicionados. Bibliotecas e preferências usam o cache SQLite existente, sem nova migração de coleções.

## Etapa 4 — fluxo e revisão

Última leitura mostra miniatura, nome, set/número e abre correção. +1 cópia igual é explícito, preserva impressão/idioma/condição/acabamento, grava antes do feedback e oferece desfazer. Proteção automática da carta parada continua ativa. Pausa durante gravação da cópia invalida e remove retorno atrasado.

Na revisão, selecione leituras pelos checkboxes e use Editar selecionadas para idioma/condição/acabamento. A gravação é atômica. Acabamento incompatível ou idioma diferente da impressão selecionada rejeita o lote sem alterações; escolha a impressão correta nesse idioma primeiro. Não identificado pode ser mantido. JSON antigo assume condição não informada. Prints/idiomas/acabamentos/condições continuam separados na coleção.

Impressões inferidas recebem aviso. Identificadas e não resolvidas são distintas; ambas permanecem recuperáveis. Guardar foto para revisão não inventa candidato nem emite sucesso de identificação. A foto pode ser pesquisada/vinculada ou removida. Confirmação só ocorre quando todas as leituras têm uma impressão e acabamento compatíveis. Reset e exportações permanecem disponíveis.

## Etapa 5 — experimento visual limitado

Piloto opcional e desligado por padrão. Até 200 referências das primeiras três edições locais, distribuídas entre edições; até 20 MB de imagens para preparação, cancelável. Assinaturas locais persistem por sete dias. Detecção conservadora de quatro cantos e transformação projetiva em isolate; contorno rejeitado mantém alternativa OCR. Sem servidor novo nem API paga. A arte só seleciona até oito candidatos: nome/set/número decidem impressão; acabamento nunca é inferido pela arte.

Experimento realizado: três referências oficiais de Lightning Bolt, M11 #149 e CLU #141 com mesma arte, SLZ #63 alternativa. Fonte: [consulta Scryfall](https://api.scryfall.com/cards/search?q=%21%22Lightning%20Bolt%22%20game%3Apaper&unique=prints&include_variations=true). 45,550 bytes de referências, 864 inteiros de assinatura, preparação 177.7 ms. Quinze variações sintéticas: original, inclinação, sleeve, reflexo e baixo contraste. Visual mediana 98.7 ms/p95 163.3 ms. O resolvedor com OCR/API simulados teve mediana 1.04 ms.

Isso mede custo adicional, não comprova que visual seja mais rápido que OCR nativo. O conjunto de três referências é pequeno e não fornece uma taxa de precisão representativa. OCR simulado preservou a impressão correta mesmo quando duas referências compartilham arte. Layout alternativo teve referência própria; casos reais com sleeves/reflexos/quadros inclinados ainda dependem do S22. Não foi expandida a base nem incorporado definitivamente o piloto ao padrão.

## Etapa 6 — três modos

Ajustes → Modo de leitura; Equilibrado é o padrão. Rápido dispensa rodapé extra e investigação fuzzy/reimpressões opcionais; dúvidas ficam para revisão. Equilibrado aprofunda informação ausente. Rigoroso exige evidência forte e mantém ambiguidades pendentes. Todos retornam cedo com dados suficientes; contradições nunca vencem por prazo. Na mão/Alta precisão continuam sendo ajustes separados de estabilidade da captura.

Comparação com o mesmo lote de 30 entradas por modo, API com atraso controlado de 4 ms por chamada. São tempos do resolvedor, não da carta entrando no guia até beep:

| Modo | Consultas | Revisão necessária | Mediana (ms) | p95 (ms) |
|---|---:|---:|---:|---:|
| fast | 30 | 20 | 6.01 | 9.46 |
| balanced | 40 | 10 | 6.28 | 11.83 |
| rigorous | 40 | 20 | 6.12 | 10.73 |

Limites defensivos de resolução: 12/20/25 s para rede/OCR difíceis, sem atrasos programados. As metas exploratórias 0,5–1 / 1–2 / 2–4 s não foram declaradas atingidas. Log de entrada no guia usa heurística de textura; deve ser comparado com cronômetro físico. Não é detecção garantida de entrada de carta.

## Validação física pendente e roteiro

Nenhum S22 disponível no ambiente de desenvolvimento. Ainda faltam memória nativa/GPU, aquecimento, latência real desde entrada até persistência/feedback, acerto de impressão e cartas corretas/minuto incluindo revisão humana. Fatos acima são testes Linux, referências oficiais e transformações/entradas simuladas, conforme indicado.

1. Instalar o APK como atualização, sem desinstalar. Conferir coleção, CSV, pendências antigas e beep/vibração pelo volume de mídia.
2. Ler o mesmo lote de pelo menos 100 cartas na 0.1.10 e na 0.1.11, incluindo duplicadas, impressões diferentes, difíceis e sleeves. Anotar mediana/p95 nos blocos início/meio/fim, acertos, não resolvidas e cartas corretas/minuto incluindo revisão. Não instalar uma versão antiga sobre banco alterado sem backup; a comparação física pode ser feita em sessões de teste preservando os dados atuais.
3. Testar +1/desfazer, correção da última leitura, edição em lote compatível/incompatível, foto pendente, reset cancelado/concluído, sair/reabrir e pausa/pulo durante rede lenta.
4. Selecionar pequenas edições, conferir tamanho, cancelar download e atualizar; desligar internet para testar dados locais. Mostrar evidência de outra edição e conferir busca ampliada/aviso.
5. Preparar o piloto visual explicitamente e comparar ligado/desligado nos mesmos casos. Comparar custo total e acerto; não ampliar além do piloto sem novo resultado/revisão.
6. Usar os três modos com mesmas cartas/luz/rede. Coletar MTG_SCAN/MTG_OCR/MTG_API/MTG_IMAGES/MTG_VISUAL e dumpsys meminfo/temperatura no início/meio/fim. O app não grava esses logs automaticamente sem limite.

Nenhuma integração de preços LigaMagic nem outra função fora dessas seis etapas foi adicionada.

## Artefatos e checks finais

0.1.11+12, versionCode2012, br.com.henrique.mtg_vault, ARM64 exclusivo, min24/target36.
105 testes aprovados; análise sem issues. Todas as seis etapas implementadas, com piloto visual opcional/limitado e validações Linux descritas em RELATORIO_ETAPAS_1_A_6_011.md.
Assinatura v2 válida, certificado SHA256 298b88ae2a5a8edf634ce19cffdf1656633ab60699ebae39f7261564d3642397, idêntico à chave preservada e APK anterior.
Plugins SQLite/câmera/OCR/registrador Flutter e construtores públicos ML Kit presentes no DEX, mapping da compilação atual conferido.
APK 33167091 bytes; SHA256 5441abc55c4bbd7eb138d98ddde20ce45b034c203a761ba018555d8f274da6fa.
Schema SQLite v5 e pubspec.lock preservados. Novos atributos de pendências em JSON retrocompatível.
Sem S22 conectado. Não comprovadas metas de tempo/precisão/memória/aquecimento físicos. Nenhum servidor novo, API paga ou integração LigaMagic.
