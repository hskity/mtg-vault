# Cronograma de velocidade do MTG Vault

Iniciado14/10/2026, horário de São Paulo. Estimativas são esforço de trabalho, não promessa de ganho nem agenda de execução em segundo plano. Etapas1–2 nesta execução; etapas seguintes começam quando suas dependências estiverem disponíveis. Preservar dados, assinatura e proteção de impressão/duplicação/cancelamento. Salvar checkpoint antes de testes longos/build/importações.

| Etapa | Trabalho | Esforço estimado | Dependência / término |
|---|---|---|---|
| 1 | Consultas e cache | 45–90 min | base0.1.13 preservada; Cache atual não espera rede; requisições repetidas coalescidas; intervalo150ms;429/cancelamento/timeout/cachevencido preservados; benchmark comparável |
| 2 | Medição do caminho completo e APK | 1–2 h | etapa1 validada; Eventos distintos para captura/preparo/OCR/nome/candidatos/impressão/persistência/feedback/primeiro quadro/aptidão da próxima; perdas/cancelamentos não omitidos; APK assinado e coletor de logs pronto |
| 3 | Comparação física no S22 | 1–2 h com lote conhecido | S22 com atualização/depuração e100cartas com impressão conhecida; Linha de base0.1.13 vs versão instrumentada; início/meio/fim; novas/repetidas/rede/offline; mediana/p95 e corretas/min incluindo revisão; memória/temperatura |
| 4 | Consulta local indexada de maior cobertura | 0,5–2 dias de esforço | etapa3: rede/busca é custo relevante; orçamento de dados definido; Protótipo reversível, cobertura declarada, índices/atualização atômica, desconhecidas/reimpressões/idiomas não viram certeza; comparação real |
| 5 | Experimento quadro de vídeo e OCR direcionado | 1–3 dias de esforço | etapa3: captura/preparo/OCR é custo relevante; A/B com fallback à foto/carta inteira; rodapé legível; latestframe; sem fila velha; precisão e sessões100+ preservadas |
| 6 | Consolidar caminho vencedor | 0,5–1 dia após dados | A/B suficiente e todas as proteções aprovadas; Escolher pelo ganho em cartas corretas/min e p95, incluindo revisão; gerar APK/fontes/checkpoint; servidor/motor visual só com justificativa e decisão externa quando necessária |

Execução: concluir o que estiver autorizado e independente. Chamar o usuário apenas para acesso ao aparelho/lote, serviços/credenciais ou decisão material de escopo/custo. Ajustes internos reversíveis e correções de teste não exigem nova aprovação. Não iniciar servidor, API paga ou modelo grande automaticamente. Experimentos de vídeo/OCR/local devem seguir o maior custo medido; uma simulação não decide a arquitetura final.

As etapas4–5 podem trocar de ordem conforme os resultados do S22. A lista de estados atual está em cronograma_mtg.json e checkpoints. Até ter dados físicos, nenhum claim de precisão/cadência/aquecimento no S22.

## Estado após entrega014

Etapas1–2 concluídas: cache/consultas, testes, benchmark limitado, instrumentação, APK normal e diagnóstico, ferramentas de coleta/exportação. Etapa3 aguarda S22 autorizado e100apresentações conhecidas; nenhum conectado na verificação final. Etapas4–6 seguem pendentes/condicionais; avançar depois dos dados. Preparação concluída, sem pedido de aprovação genérica.
