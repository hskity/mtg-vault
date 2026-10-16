# Precisão de edição/variante — investigação e propostas024

Escopo assumido: “coleções” significa edição/set e variante física, pelo contexto. Se a intenção for organizar coleções/pastas, esse é outro fluxo. Este documento propõe melhorias; não declara implementado um novo classificador de edições.

## Fatos disponíveis

- O usuário informou falhas em português e dificuldades na categorização. O trecho recuperado doS22 continha87linhas/82eventos, principalmente73confirmações de inclusão na coleção e uma escolha manual. Não continha as tentativasOCR correspondentes, nem referência física de cada impressão. Não é possível calcular acerto de nome, edição ou tempo desse lote, nem atribuir seus erros a um algoritmo específico.
- A023 já cadastra novas leituras em inglês; o índice de títulos, porém, era limitado aEN/PT/JP. Havia caminhos com título abaixo da faixa superior ou leitura fornecida sem nameHint que só tentavam converter mais tarde. A024 antecipa a normalização do nome e amplia os aliases oficiais. Isso não prova que todos os errosPT relatados vieram dessa limitação.
- O resolvedor aceita nome+set+número coerentes como evidência de impressão. Sem rodapé, uma identidade com histórico completo pode ter impressão única, ou receber uma básica assumida nos perfisRápido/Equilibrado. A básica sem set legível é escolhida pela primeira impressão ordinária disponível, conforme política atual; ela não prova a edição física.
- O índice visual atual é um descritor de luminância:90%arte/10%título, até8candidatos, limiares fixos. Não há classificador treinado de símbolo da edição. Os pesos/confianças fixos não são probabilidades calibradas de acerto. A biblioteca visual018 é um recorte recente com históricoEN de metadados, não imagens de todas as impressões antigas ou todos os idiomas.
- Reimpressões e tratamentos podem compartilhar arte. Um nomeEN correto ou uma arte parecida não identifica sozinho o set/collectorNumber. Carta física estrangeira pode ter uma impressão sem equivalenteEN exato; a identidade em inglês deve ser preservada sem inventar uma edição equivalente.

## Hipóteses a conferir com exemplos

1. Algumas “edições erradas” podem ser a básica assumida quando o rodapé não foi lido. Conferir printChoiceBasis antes de alterar a busca visual.
2. Letras pequenas/reflexo/recorte podem ocultar set e número. Foco não deve ser mudado por hipótese, após a regressão019/020.
3. Descritor baseado na arte pode confundir duas impressões com a mesma ilustração, sobretudo quando uma variante só muda moldura/rodapé.
4. Idioma pode afetar título e similaridade visual mesmo quando a arte é igual. Converter o nome não resolve automaticamente OCR ruim nem determina edição.

## Ordem recomendada

| Prioridade | Melhoria proposta | Motivo e limite | Como validar |
|---|---|---|---|
| P0 | Registrar uma trilha por leitura: títuloOCR, nomeEN, set/número extraídos, ID final e origem da escolha | Distingue nome errado, rodapé ausente e básica assumida. Exportação explícita/local; sem envio automático de fotos | Usar2–3casos ruins conhecidos e um lote de20 com nomes/edições reais, medindo acerto separadamente |
| P1 | Passagem seletiva dedicada ao rodapé após reconhecer a identidade | Usar recorte da MESMAimagem guardada, ampliar somente se necessário, conferir número com candidatos conhecidos. Evita misturar título da carta anterior com rodapé da seguinte | Comparar edição exata, variante errada, pendências e cartas corretas/min; prazo adicional limitado, sem fila atrasada |
| P1 | Mostrar com destaque “edição confirmada”, “única no catálogo” e “básica assumida” | Os estados já existem no domínio; tornar sua origem mais clara evita confundir conveniência de inventário com leitura física | Na revisão, cada leitura mostra sua origem e permite corrigir sem rever o lote inteiro |
| P2 | Reconhecer símbolo da edição e detalhes de moldura/rodapé dentro dos candidatos do nomeEN | Complementa arte repetida. Precisa de exemplos de símbolos, raridades, recortes, reflexos e cartas antigas sem padrão moderno | Matriz de confusão por set, versões normais/especiais e limites para manter revisão em vez de forçar um resultado |
| P2 | Opção “Lote da mesma edição” escolhida pelo usuário | Uma preferência temporária pode reduzir candidatos e consultas. Não restringir silenciosamente lotes mistos nem transformar preferência em prova | Misturar uma carta de outro set no lote e confirmar que ela não é forçada à edição preferida |
| P3 | Cache de correções e edições recentes | Guardar identidade+evidências da impressão corrigida. Não criar regra global nome→set, porque a próxima cópia pode ser de outra edição | Repetir a mesma impressão e depois outra impressão do mesmo nome, sem herdar edição incorreta |
| P3 | Refinar referências por família de arte e, depois, por impressão | Reconhecimento da identidade pode ignorar idioma; distinção de impressão precisa de moldura, símbolo e rodapé | Avaliar reimpressões com arte igual e variantes deAetherdrift, sem afirmar que só a arte confirma edição |

## Critério de decisão

Priorizar menos impressões erradas, mantendo a cadência de cartas corretas após revisão. Medir nome/OracleID, set, collectorNumber/variante e acabamento separadamente. “Nenhuma edição escolhida”, “básica assumida” e “edição errada confirmada” são resultados diferentes. Não usar número total salvo como taxa de acerto e não tomar um ensaio com imagens oficiais por um teste da câmera real.

Recomendação inicial: P0+rodapé dedicado e indicação de origem. Depois, símbolo de edição se os exemplos mostrarem que ainda há reimpressões/variantes confundidas. Isso preserva o caminho rápido para nomes já reconhecidos e evita aumentar tentativas em todas as cartas.

## Aplicação na025

Rodapé seletivo, diário exportável e origem visível implementados; comparação regional assistida, memória de correções e preferência de lote também disponíveis. Ver [ENTREGA_025.md](ENTREGA_025.md) para escopo e limites. O classificador treinado/calibrado de símbolos e confirmação visual automática continuam dependendo de exemplos e validação física; não confundir comparação por distância com esse treinamento.
