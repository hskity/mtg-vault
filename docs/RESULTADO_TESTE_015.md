# Teste físico 0.1.15 — 15/10/2026

O usuário relatou velocidade muito melhor, mas muitas pendências de edição. A coleta USB foi encerrada após a confirmação do fim do teste. Dois segmentos sobrepostos foram preservados e os eventos estruturados foram deduplicados antes do resumo; logs brutos ficam no notebook, fora do repositório.

| Medida | Resultado |
|---|---|
| Tentativas registradas | 35 (não equivale a 35 cartas físicas) |
| Leituras guardadas | 18 |
| Rejeições como repetição | 6 |
| Sem candidato / OCR vazio / cancelamento | 7 / 3 / 1 |
| Leituras prontas na captura | 0 |
| Respostas de candidatos com revisão obrigatória | 23 de 31 |
| OCR total, mediana / p95 (n=35) | 1097 / 1204 ms |
| Rodapé adicional, mediana / p95 (n=33) | 535 / 579 ms |
| Preparação do rodapé, mediana (n=33) | 428 ms |
| OCR nativo do rodapé, mediana (n=33) | 95 ms |
| Busca de candidatos, mediana / p95 (n=31) | 683 / 1127 ms |
| Captura até leitura guardada, mediana / p95 (n=18) | 2392 / 3369 ms |
| Primeira captura até fim da última tentativa | 137,477 s |
| Salvamento final na coleção | Não observado |

Não há referência de impressão física validada por item. Não calcular acurácia com 18 leituras ou presumir que rejeições de repetição foram corretas. A distribuição de cartas/idiomas e as condições diferem do teste 0.1.14; não atribuir percentual causal à comparação. O ganho observado no OCR não resolve o trabalho humano de revisão.

Down in the Valley foi guardada, mas ficou inferida. Attercop e Roll-Roll-Roll-Roll retornaram um candidato cada e revisão obrigatória. O código 0.1.15 impede a prova de impressão única quando o rodapé conflita, foi corrigido ou diverge, mesmo com identidade por nome exato. Empates entre variantes não elegem uma básica. Os eventos antigos não guardam os campos individuais de evidência; não afirmar qual token específico causou cada conflito. A 0.1.16 acrescenta essa distinção à telemetria de diagnóstico.

Consulta oficial em 15/10/2026 confirmou uma impressão física em inglês para Attercop (HOB116), Roll-Roll-Roll-Roll (HOB54) e Down in the Valley (HOB124). Master of Lake-town tem básica HOB77 e extended art HOB297; Bilbo tem básica HOB33 e variantes HOB219/255. As referências mínimas públicas foram incorporadas às regressões; isso não substitui fotos ou reteste físico.

Comparação Delver Lens: usuário informou menos de um minuto e relatou Down in the Valley ignorada. Número exato reconhecido, edições/variantes corretas e inclusão da revisão/salvamento não foram confirmados. Não apresentar como 20/20 nem comparar precisão sem a referência completa. O resultado reforça a prioridade do índice visual local previsto no plano; o algoritmo interno do outro aplicativo não foi inspecionado.
