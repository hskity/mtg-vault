#0.1.14 — cronograma e primeira melhoria de velocidade

## O que mudou
Cache válido, em memória ou SQLite, é consultado antes da fila HTTP. Consultas ordinárias simultâneas da mesma URI compartilham o trabalho; downloads com cancelamento conservam seu controle separado. Só consultas que precisam de rede entram na fila serial. O intervalo mínimo entre inícios de requisições novas passa de500para150ms.429/Retry-After, cache vencido explícito, timeout que aborta transporte e limite de8MiB/128 respostas do cache em memória continuam. Nenhuma mudança de seleção por preço, certeza inferida, câmera, resolução, gates de troca/duplicação, perfis ou banco de coleções foi pretendida.

## Fatos medidos nesta máquina
Teste controlado de100 consultas exatas novas, HTTP imediato simulado e cache em memória. Só o intervalo configurado difere nessa comparação:500ms e150ms, ambos com o cliente014. Total49,560081s→14,923203s; mediana500,6075ms→150,814ms; p95501,581ms→151,645ms. Redução de69,9% nesse cenário de espera artificial.100consultas aquecidas depois de cada lote: mediana0,200ms e0,1455ms, p950,356ms e0,256ms. Um teste adicional com SQLite real em arquivo, reaberto entre preparo e leitura, também passou: cache e gravação na coleção completaram enquanto um miss HTTP permanecia bloqueado, sem perda de quantidade. Os testes de fila separadamente comprovam que uma consulta em cache termina mesmo com outra consulta remota bloqueada, tanto para memória quanto cache persistente simulado.

Este benchmark não compara integralmente o cliente013, não inclui HTTP real, câmera, OCR, rodapé, revisão, aquecimento ou Android. Não significa70% de ganho no app. Um timeout do executor de testes em30s interrompeu a primeira medição; o teste foi ajustado para120s e repetido integralmente. Dados brutos: api_bench_014.json e api_benchmark_014.log. Testes de API anteriores e biblioteca de edições cobrem erros/cachevencido/paginação/timeout; os novos cobrem fila/cache, falha de consulta compartilhada,429 e cancelamento durante o intervalo.

## Hipóteses e metas
Se a espera interna da API for relevante no S22, remover a fila de hits e encurtar esse intervalo deve reduzir parte da latência. Ainda não está medido. Se foto/OCR/revisão dominarem, o benefício final poderá ser pequeno. Não foi identificado vazamento nem limiar de16cartas. Meta: aumentar cartas com impressão correta por minuto, incluindo revisão, mantendo precisão e estabilidade durante100+ apresentações. Sem meta numérica apresentada como fato.

## Instrumentação
MTG_DIAGNOSTICS habilita eventos locais MTG_TRACE JSON. A versão normal mantém os novos eventos desligados; o APK de diagnóstico os habilita. Registra tentativas por sessão/ciclo/ID, captura, parada de stream, foto/leitura, preparo, arquivo OCR, OCR nativo, repetição do rodapé (ou falha), nome sugerido, consulta visual opcional, resolução de candidatos, persistência, impressão apta pelo motor, feedback solicitado/comando concluído, retorno do stream, primeiro quadro amostrado e próximo disparo elegível. Cancelamentos/erros/pendências são eventos próprios. +1/manual/foto pendente são separados de tentativas de captura. Escolha e gravação na revisão/coleção podem ser associadas pelo draft_id.

Entrada no guia é heurística amostrada de luminância, não entrada física; sem origem confiável a duração fica nula. Nome/candidato/impressão apta pelo motor não são prova de acerto. Beep confirma leitura guardada; conclusão do comando não mede som audível. Primeiro quadro amostrado não equivale à próxima carta apta. Captura→elegibilidade inclui troca humana/gates; não é latência pura do motor. Instrumentação acrescenta custo e deve ser equivalente nas comparações.

Logs não incluem fotos, texto OCR completo, dados pessoais da coleção nem upload. Nomes de cartas e IDs são sugestões para correlacionar a revisão. Sem vetor acumulado de eventos no app; saída síncrona evita criar uma nova fila de debugPrint. Apenas poucos rastros da tentativa atual/próximo quadro são retidos. Callbacks de telemetria ficam na UI e são retirados dos dados enviados ao isolate de preparo; teste usa ReceivePort não transferível para verificar essa separação. Erro de logger não deve abortar captura. O coletor grava incrementalmente no notebook e não limpa logcat; memória/thermal são amostrados fora da thread de leitura com prazo limitado.

## Continuidade
Siga CRONOGRAMA_MTG.md. Etapas1–2 independentes concluem com testes, análise, APKs assinados e fontes. Etapa3 precisa do S22 autorizado e lote real conhecido. Etapas4–5 seguem o maior custo medido; catálogo, vídeo e OCR direcionado não foram implementados nem declarados concluídos por simulação. Não há operação programada em segundo plano nem início automático de servidor.

O coletor também preserva linhas MTG_SCAN/MTG_OCR/MTG_API/MTG_IMAGES existentes (sem extrair acerto delas), úteis para fila/cache/rede e versões anteriores. Linhas MTG_TRACE truncadas ou ilegíveis são contadas como trace_parse_error; o resumo declara esse número, sem inventar eventos perdidos. O recebimento no notebook tem relógio próprio e não substitui t_us do app nem vídeo externo. Uma linha antiga isolada não fornece marcos inexistentes no013.

## Validação e artefatos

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
