# Cronograma de velocidade do MTG Vault

Atualização 0.1.26: revisão técnica com listas sob demanda, metadados reutilizados, limites de download durante recepção, cache tolerante a falhas, encerramento da API, proteção de troca de coleção e limpeza de legado. Detalhes e próximos passos em [REVISAO_CODIGO_026.md](REVISAO_CODIGO_026.md). Reteste físico pendente; seções anteriores preservam histórico.

Atualização025: implementados rodapé seletivo do Rápido, conferência de número isolado, diário exportável, origem de escolha, comparação assistida de detalhes, memória limitada de correções e preferência temporária do lote. Ver [ENTREGA_025.md](ENTREGA_025.md). Ganho/precisão físicos e calibração de símbolo/moldura ainda exigem reteste conhecido; comparação visual não confirma automaticamente edição.

Estado vigente024: normalizaçãoENantecipada ealiases oficiais multilíngues implementados; origem/limites emENTREGA_024.md. Precisão de edição é planoemPLANO_PRECISAO_EDICOES_024.md, não classificador já entregue. Registros do último lotePTnão incluemOCR dasfalhas. Seções seguintes preservam histórico.

Estado vigente0.1.23: corrigido+1duranteOCR; açãofoilparaasleituras selecionadas e selecionar todasvisíveis na revisão. Transaçãoatômica, impressão incompatível listada, cancelamentodeOCRconcorrente e proteçãodepausa/falha/desfazer. ConsulteENTREGA_023.md; retestefísicopendente. Seções seguintes sãohistórico.

Estado vigente 0.1.22: correção de Rooms/títulos em duas linhas e OCR japonês implementada. Cadastro EN, impressão única comprovada, básica assumida e pendências continuam preservados. Reteste físico necessário com Defiled Crypt, Cindervines japonesa e Webstrike Elite alternativa; guia horizontal disponível. Ver ENTREGA_022.md. As seções seguintes preservam o histórico.

**Estado atual0.1.17:** implementação do detector estrutural, câmera/OCR em memória, catálogo compacto, índice visual e OCR dirigido concluída para validação. Pacote inicial20identidades/59impressões/70referências; importação verificada e kitCasaOS preparado. Validação física, expansão de cobertura e implantação do serviço no servidor permanecem abertas. Consulte [ENTREGA_017.md](ENTREGA_017.md). O texto abaixo preserva a sequência histórica; não usar estados anteriores como situação atual.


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

## Teste inicial real012 — atualização

Usuário concluiu20cartas, estimou mais de5min sem cronômetro e relatou duplicação, uma troca de nome/carta e três trocas de variante. Coletor falhou (0bytes); aparelho desapareceu da listaUSB, snapshots finais indisponíveis. Não concluir precisão/cadência nem causas a partir desse teste. Etapa3 continua aberta: reconectar, recuperar se viável, depois testar mesmas20na014diagnóstico com cronômetro e coleta acompanhada. Próxima edição: assumir inglês no scanner sem detectar idioma, conformeTODO_MTG_VAULT.md; APK014 intacto.

## Recuperação após reconexão — substitui indisponibilidade dos logs

403linhas012recuperadas,38tentativas2–39;20rascunhosguardados. OCRmediana8,275s; etapaextra de rodapémediana6,821s, usada32/38. Prioridade técnica passa a investigar preparo/OCRdo rodapé, com precisão preservada. Comparação014pendente, revisão física não cronometrada. Relato adicional:MostDecreptOldBird ignorado. AtualizaçãoTODOassumirEN continua reservada à próxima edição.

## Plano de ação ativo após os testes012/014

A sequência futura foi reorganizada emPLANO_ACAO_MTG_VAULT.md (14/10/2026): preservar/medir, pendências e regras de reconhecimento, rodapé, catálogo compacto, busca visual antesOCR, distribuição e validação/consolidação. O documento cobre todos os itens doTODO e critérios de aceite. Este cronograma mantém histórico014; usar o plano ativo para a próxima implementação. Prazos são esforço estimado e testes físicos dependem do aparelho/lote. Nenhuma funcionalidade futura está entregue por essa atualização.

## Primeira entrega015concluída

Pendências/preview/inglês/unicidade/rodapé/coletor implementados e validados emLinux.144testesapp+7tools, APKnormal+diagnóstico/fontes/chavepreservada. Retstefísico pendente; entregas2–3 catálogo/visual/distribuição continuamplanejadas.

## Primeira entrega015concluída

Pendências/preview/inglês/unicidade/rodapé/coletor implementados e validados emLinux.145testesapp+7tools, APKnormal+diagnóstico/fontes/chavepreservada. Retstefísico pendente; entregas2–3 catálogo/visual/distribuição continuamplanejadas.

## Ajuste após teste0.1.15 —15/10/2026
Usuário reforçou preferência por básica e impressão única. Correção0.1.16 descrita emENTREGA_016.md, comorigemassumidavisível e açãoexplícitapara pendentes antigos. Rigoroso eacabamento mantidos; catálogo/visual continuamabertos. Resultados0.1.15 emRESULTADO_TESTE_015.md; Delver<1min comDownignorada, precisão/ediçõesnãoconfirmadas.

## Prioridade após feedback0.1.16 —15/10/2026
Usuário relata demora entre cartas da mesma cor. Investigar detector de troca por estrutura/entrada antes de baixar limiares. Próxima sequência:troca→processamento/câmera emmemória→catálogoíndicevisual→OCRdirigido→validaçãodeimpressões. Fatos,hipóteses ecritérios emPROXIMOS_GANHOS_APOS_016.md. Snapshot016mostra20guardadas/prontas,masnãohá conferênciafísica oucommitconfirmados. Este ajuste édocumental, semnovaversão/APK.
