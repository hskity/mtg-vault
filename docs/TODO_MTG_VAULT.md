# Próxima alteração do MTG Vault

Solicitação do usuário em14/10/2026 após20apresentações na0.1.12. Não alterar oAPK014 entregue durante a comparação física.

## Prioridade solicitada: assumir inglês no scanner

- Todas as cartas escaneadas devem ser tratadas como inglês (`en`), sem tentar inferir idioma pelo texto/rodapé.
- Aplicar o pressuposto às novas leituras, aos filtros da biblioteca local e às consultas de reconhecimento; não consultar ou sugerir impressão em outro idioma por detecção automática.
- Preservar idiomas/dados existentes nas coleções e sessões; não converter registros antigos em massa.
- Manter verificação de set, collector_number, arte/variante e pendências: assumir inglês não confirma impressão.
- Verificar título, rodapé e caminhos de fallback para impedir que tokens de idioma alterem a seleção. Incluir regressão de metadado ilegível/idioma ausente e candidatos locais nãoEN.
- Registrar medição do efeito; não prometer ganho de velocidade só por remover detecção de idioma.
- Estado: a implementar na próxima edição; nesta interação só foi incluído noTODO, conforme pedido.

## Investigar os erros relatados no S22

1. GumdropPoisoner duplicado: distinguir nova captura indevida, duplicação por controle+1 e dois registros gravados; conferir troca de cena/gate e IDs de rascunho. Ainda não há prova da causa.
2. Attercop→HarriedArtisan: nome/carta incorretos; recuperar textoOCR e evidências de rodapé/consulta, evitar transformar nome aproximado em impressão confirmada.
3. TheMasterofLake-town, BilboThiefintheNight eTheEaglesAreComing: variante alternativa/fullart sugerida em vez de padrão. Reproduzir com set/número/ID físicos; não selecionar padrão apenas por preferência nem preço. Proteções013/014 de empate e inferência devem ser avaliadas no aparelho; não declarar esses casos corrigidos antecipadamente.

4. “Most Decrept Old Bird” (nome informado): carta ignorada. Distinguir OCR vazio, resolução sem candidato, gate de duplicação e perda de persistência. Não equiparar contagem final20 a todas20corretas: uma duplicada pode mascarar uma perdida.

Comparação inicial:20cartas na0.1.12, mesmas20na0.1.14diagnóstico, mesmas condições/modoEquilibrado. Usuário estimou mais de5min sem cronômetro. Coletor contínuo falhou com0bytes; tentativa de recuperação não encontrou aparelhoUSB na verificação atual. Sem percentuais de precisão/cadência física, sem resultado de sessão100+. Preservar lote/coleção antes de atualizar; concluir revisão ou manter pendências persistidas. Faltam ordem do lote, referência completa de impressões e resultado final da revisão.

## Evidência recuperada após reconexãoUSB

403linhas de logs012 foram recuperadas, com38tentativas(IDs2–39, sessão1) e20gravações de rascunho. OCRtotal:mediana8274,5ms; fotografia586,5ms; resoluçãoScryfall403ms(36observadas), persistência12ms(20observadas). Rodapéextra foi usado32de38vezes, com mediana6821ms para a etapa combinada. A próxima otimização deve investigar preparo+OCRextra do rodapé, preservando set/número/variante, antes de atribuir ganho à rede. Inglês permaneceTODOpara próximaedição; logs também mostram consultasde/pt/it. Início/meio/fim OCRmedianas8326/8278/8238,5ms: não mostram crescimento progressivo claro nesse trecho; não cobrem100+.
