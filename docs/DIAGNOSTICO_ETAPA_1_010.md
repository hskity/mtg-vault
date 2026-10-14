# Etapa 1 — Scanner Rápido — 0.1.10

## O que foi confirmado

A base local era 0.1.9+10. Foi mantida, com snapshot anterior às alterações. As funcionalidades de pausa/pulo/reset, descarte de resultados antigos, OCR reutilizado, revisão persistente, coleções e isolamento por impressão já existiam. Não foram reaplicadas como novidades. Nenhum subagente foi usado. Nenhuma etapa seguinte foi iniciada.

O ambiente foi instalado neste Linux pelo setup atualizado, apontando para a raiz local que contém pubspec.yaml e android/. Flutter 3.44.9, Dart 3.12.2, JDK 17 completo, Android SDK/build-tools 36 e NDK 28.2. Os caminhos /workspace não foram usados. Chave e pubspec.lock preservados.

## Medições e correções

- **Fila de imagens, fato reproduzido:** na base, 100 URLs distintas contra um cliente HTTP bloqueado deixaram quatro downloads ativos e 96 esperando. A pré-busca era opcional, mas admitia trabalho sem orçamento global. O teste manteve o HTTP suspenso, observou os estados e depois liberou a rede; não foi uma medição no S22.
- **Correção:** pré-busca admite até três pendências no padrão de quatro vagas e dispensa o restante sem guardar tarefas esperando. Reserva uma vaga para demanda da interface. Demandas têm limite global de 32 pendências; pedidos iguais se unem. Uma imagem dispensada pode ser solicitada novamente na revisão. Cache em disco e memória continua disponível. Timeout de imagem sinaliza aborto pelo HTTP AbortableRequest; teste confirma sinalização/liberação/retry, não mede sockets do Android.
- **Tentativas antigas:** a base descartava o resultado final, mas uma resolução já iniciada podia continuar com consultas subsequentes. Agora o resolvedor verifica validade depois das consultas; pausa/pulo/reset/saída ou prazo de 25 segundos interrompem os próximos passos. Dois testes confirmam que respostas atrasadas não iniciam reimpressões ou fuzzy. Isso não cancela retroativamente uma consulta API ou OCR nativo em curso. Elas mantêm os limites existentes; a fila API agora informa profundidade e tempo de espera.
- **Banco/fotos:** 100 leituras geraram e recuperaram 100 IDs distintos usando SQLite real em arquivo. Nada entrou na coleção antes de revisão. Miniaturas usam isolate real. 313.100 bytes JPEG foram retidos e 100 candidatos guardados: é armazenamento esperado da sessão, não prova de vazamento nem medida de heap total.

## Simulação de 100 leituras

Entrada OCR e respostas de reconhecimento simuladas; JPEG sintético, miniatura e SQLite reais. HTTP de imagens ficou bloqueado durante todo o lote. Sem câmera Android, OCR nativo, rede Scryfall ou aquecimento do aparelho. Cada fase foi cronometrada no notebook. A simulação percorre reconhecimento/miniatura/persistência/pré-busca; controles e fluxo automático são exercitados separadamente pelos testes de widget existentes.

| Trecho | Mediana total | p90 total | Mediana miniatura | Mediana persistência |
|---|---:|---:|---:|---:|
| 1–20 | 43,162 ms | 47,454 ms | 33,610 ms | 7,860 ms |
| 41–60 | 41,424 ms | 47,886 ms | 33,376 ms | 7,384 ms |
| 81–100 | 41,289 ms | 50,601 ms | 33,461 ms | 7,314 ms |

Pico de três imagens pendentes, zero esperando; 97 pré-buscas dispensadas. Não houve aumento da mediana total nessa execução; o p90 final foi maior. Uma execução controlada não estabelece um limite de latência nem desempenho universal. Amostras completas: long_session.json no pacote de evidências. Os valores são da regressão isolada; a suíte completa também executa a simulação, sob carga diferente.

## Hipóteses ainda abertas e metas

A relação causal entre a fila reproduzida e a lentidão observada no S22 ainda precisa de logs do aparelho. Não há evidência de um limite de 16 cartas. Não foi diagnosticado vazamento de memória. Calor, câmera/frames, OCR nativo, rede lenta e custo de renderização podem contribuir; não foram medidos fisicamente.

A câmera continua com amostragem a cada 160 ms, um monitor periódico e captura única. OCR continua serializado/reutilizado, com fechamento aguardando a operação nativa. A coleção e o schema SQLite v5 não mudaram. Logs novos registram miniatura/persistência separadas, bytes/candidatos retidos e profundidade das filas sem recalcular toda a sessão a cada leitura. Bytes JPEG não incluem objetos, buffers nativos ou GPU; use dumpsys meminfo para acompanhar memória no S22.

Metas para o teste físico: controles responsivos durante rede/OCR lentos; ausência de trabalho crescente na pré-busca; tempos de início/meio/fim comparáveis sob condições equivalentes; nenhuma perda/duplicação/confusão entre impressões. A meta histórica de 1–2 segundos não foi declarada atingida.

## Roteiro curto no S22

1. Instalar 0.1.10 como atualização, sem desinstalar. Conferir coleções e recuperar uma sessão anterior. Guardar exportação CSV antes do teste, sabendo que CSV não restaura sessões completas.
2. Ler 100 cartas nas mesmas condições. Incluir cópias iguais após guia vazio, duas impressões do mesmo nome, sleeves e reflexos. Anotar acertos e corrigir impressões na revisão.
3. Medir blocos 1–20, 41–60 e 81–100, incluindo tempo até PRÓXIMO, mediana/p90 e cartas corretas por minuto com revisão. Registrar temperatura e qualidade da rede.
4. Testar rede lenta/offline, Pausar, Pular tentativa, Resetar (cancelar e confirmar), sair/reabrir e revisar imagens. Leituras puladas não devem apitar nem gerar consultas subsequentes; pendências anteriores devem sobreviver a cancelamento/erro de reset.
5. Coletar logs `MTG_SCAN`, `MTG_OCR`, `MTG_API`, `MTG_IMAGES`, e memória no começo/meio/fim. Com ferramentas ativadas: `adb logcat -v time` e `adb shell dumpsys meminfo br.com.henrique.mtg_vault`. Compartilhar os trechos do teste para confirmar ou revisar as hipóteses.

A etapa seguinte depende de aprovação do usuário.
