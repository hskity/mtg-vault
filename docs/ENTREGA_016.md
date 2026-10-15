# 0.1.16 — impressão única e preferência pela básica

O teste 0.1.15 guardou 18 leituras e nenhuma estava pronta para salvar: rodapé incerto bloqueava até casos com um candidato, e variantes empatadas não tinham uma impressão básica atribuída. A correção aplica a preferência solicitada pelo usuário nos perfis Rápido e Equilibrado.

## Comportamento

1. Nome, edição e número lidos com segurança mantêm a impressão exata, inclusive uma variante especial. Não há consulta obrigatória de reimpressões antes de salvar nesses dois perfis.
2. Identidade confirmada e uma única impressão no catálogo completo: seleciona automaticamente, mesmo que o OCR do rodapé esteja ausente ou conflite. Uma edição local isolada não comprova unicidade; consulta global preserva paginação completa, atualização e Oracle ID.
3. Identidade confirmada com várias impressões: prioriza a básica. Exclui promo, variation, full art, borderless, showcase, extended art e tratamentos especiais. Universes Beyond e molduras de mecânica/legendária não tornam uma carta especial. A informação veio dos dados oficiais reais, não de uma suposição sobre todos os frame_effects.
4. Entre básicas, prefere a edição legível quando disponível; sem edição, usa uma impressão comum sem foil e a primeira edição ordinária por data, com desempate determinístico por set/número/ID. Preço não participa. Essa é uma preferência de inventário, não prova da edição física.
5. Preview e revisão mostram “Impressão básica assumida · edição física não lida”. Todas as variantes continuam disponíveis em Alterar edição. Foil/etched permanecem uma escolha separada; acabamento incompatível não é corrigido silenciosamente.

O modo Rigoroso conserva revisão estrita. Nome aproximado distante, múltiplas identidades, dados vencidos, paginação incompleta ou falta de impressão básica mantêm pendência. Uma resposta fuzzy só pode fornecer identidade automática se o nome/alias catalogado concordar ou houver pequena correção de OCR limitada (até dois caracteres, no máximo10%, nomes com8+caracteres); uma identidade sem acordo permanece pendente. Título português catalogado pode ser associado ao registro inglês sem detectar idioma no scanner.

## Pendências já guardadas

A revisão oferece **Aplicar impressão básica às pendentes**, além da ação por carta. Essa atualização exige uma ação explícita do usuário; abrir o app não migra os rascunhos. Processamento agrupado por nome, cancelável, com gravação atômica antes de trocar a lista. Mantém fotos, quantidade, acabamento e escolhas manuais. Falha ou cancelamento preserva a sessão. Cancelamento/timeout invalida consultas subsequentes; o banco não é apagado e não há migração de tabela.

## Evidência e limites

Dados do teste físico anterior estão em RESULTADO_TESTE_015.md. A 0.1.16 não altera a câmera, o OCR, as dimensões, os perfis de captura, o cache de imagens ou a proteção de tela. A consulta de identidade continua local/cache/rede conforme disponibilidade; não foi criado servidor ou índice visual novo. O ganho adicional e a precisão desta política precisam de reteste físico, sobretudo para títulos com erros e variantes especiais que não tiveram rodapé lido.

Regressões usam dados oficiais de Attercop, Roll-Roll-Roll-Roll, Down in the Valley, Master e Bilbo, com rodapés conflitantes simulados. Incluem prioridade de variante com rodapé exato, catálogo parcial, stale/offline/Oracle inconsistente, identidade errada, tradução, correção mínima de OCR, preservação de acabamento, cancelamento e rollback de gravação. Proteções de revisão legada foram mantidas. Expectativas antigas de dois perfis e do lote simulado foram atualizadas à preferência explicitamente solicitada; isso não equivale a medir velocidade física.

APKs ARM64 normal/diagnóstico devem manter applicationId e certificado existentes. Atualizar sobre a instalação anterior sem desinstalar ou limpar dados. Publicação obrigatória inclui código, README, tag, ambos os APKs e hashes no repositório privado.
