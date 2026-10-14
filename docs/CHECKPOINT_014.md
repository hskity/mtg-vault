#0.1.14 — cronograma de velocidade, etapas1–2
Usuário autorizou montar e seguir cronograma e só chamar para ação externa/decisão. Isso substitui a espera de autorização genérica do checkpoint013: consultas/cache e instrumentação/APK autorizados; catálogo/quadro/OCR seguirão os dados físicos/gates do cronograma. Sem subagentes. Base013 preservada; sources read-only; raizretomada/mtg_vault; Git ausente.
Plano etapa1: lookupcache fora da filaHTTP, coalescência de mesmas consultas, intervalo150ms configurável; preservação429/stale/timeout/cancelamento. Medir benchmark100chamadas antes/depois em HTTPsimulado, não S22. Etapa2: telemetria estruturada opt-in sem mudar câmera/OCR/decisão e sem salvar imagens nos logs; coletor/exportador para a medição externa. Build014 assinadoARM64 e fontes. Etapa3 exige aparelho/lote; preparar antes de chamar usuário.

## Antes da validação longa
Base013 ZIP preservada. Cliente API cachefora da fila/150ms/consulta compartilhada implementado. Benchmark6 testes passou em65s; cenário100misses49,560→14,923s, HTTPmock, não celular. Análise inicial sem issues. Telemetria opt-in +coletor/exportador/testes prontos;6testes Python aprovados. Testes instrumentados OCR/fluxo/guard em execução. PrepararAPK normal e diagnóstico separados; preservar assinatura e schema. S22 continua necessário antes de catálogo/quadro/OCR direcionado.

## Antes do build longo
Suíte completa comMTG_DIAGNOSTICS=true:126 testes aprovados; teste adicional SQLite reaberto/cache+coleção concorrente:1 aprovado.6 ferramentasPython aprovadas. Análise final sem issues; versõesFlutter3.44.9/Dart3.12.2/JDK17/SDK36 confirmadas, Androidtoolchain aprovado. Nenhumadb conectado. Benchmark isolado preservado. Resolvedor/flagsguard/perfis/gates/cacheimagens/ponteAndroid/schema/lock/chave idênticos à base013. Construir APK diagnóstico primeiro, copiar com logs/mapping assinados; depois APK normal com diagnóstico desligado. Preservar os dois; não reinstalar aparelho sem acesso e baseline.

## Antes do segundo build
Build diagnóstico014 concluído. Validação deplugins/assinatura/manifest e cópia separada em andamento; preservar mapping da mesma compilação. Próximo build normal desliga novos eventos MTG_TRACE. Nenhuma alteração de lógica depois da suíte/análise; testeSQLite adicional passou. Checkpoint salvo antes de operação longa.

## Entrega concluída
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

Artefatos em entrega_0.1.14. Cronograma autorizado segue por dependências. Próxima ação: aparelhoUSB autorizado e100apresentações conhecidas; medir baseline instalado antes de atualizar quando viável. Sem subagentes/servidor/APIs pagas. Não substituir local por ZIP antigo.
