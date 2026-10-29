# Próxima alteração do MTG Vault

Atualização0.1.29: implementado fluxo progressivo inspirado nas referências fornecidas, com câmera ampla, resultado legível e ações rápidas, origem explícita do idioma e métricas exportáveis. [Evidências e protocolo físico](ENTREGA_029.md). S22 atualizado para029 diagnóstico/code2030 em29/10; integridade e abertura confirmadas, data original preservada. Repetir lote conhecido nas mesmas condições; medir p50/p95 sem inferir velocidade/precisão do relato concorrente.

Atualização0.1.28: corrigida a redução excessiva da área de captura por menu compacto/recolhível. Medidas reproduzidas e imagens em [ENTREGA_028.md](ENTREGA_028.md). S22 ausente do USB: instalar028 e comparar fisicamente área útil, enquadramento e controles quando reconectado.

Atualização 0.1.27: diagnóstico de sessão longa recuperado, controles separados do preview, aviso único de cópia/desfazer e OCR chinês com preferência de idioma. Evidências, limites e reteste em [ENTREGA_027.md](ENTREGA_027.md). Comparação física de lote conhecido e desempenho sustentado permanecem pendentes.

Atualização 0.1.26: revisão técnica com listas sob demanda, metadados reutilizados, limites de download durante recepção, cache tolerante a falhas, encerramento da API, proteção de troca de coleção e limpeza de legado. Detalhes e próximos passos em [REVISAO_CODIGO_026.md](REVISAO_CODIGO_026.md). Reteste físico pendente; seções anteriores preservam histórico.

Atualização025: implementados rodapé seletivo do Rápido, conferência de número isolado, diário exportável, origem de escolha, comparação assistida de detalhes, memória limitada de correções e preferência temporária do lote. Ver [ENTREGA_025.md](ENTREGA_025.md). Ganho/precisão físicos e calibração de símbolo/moldura ainda exigem reteste conhecido; comparação visual não confirma automaticamente edição.

Estado vigente024: normalizaçãoENantecipada ealiases oficiais multilíngues implementados; origem/limites emENTREGA_024.md. Precisão de edição é planoemPLANO_PRECISAO_EDICOES_024.md, não classificador já entregue. Registros do último lotePTnão incluemOCR dasfalhas. Seções seguintes preservam histórico.

Estado vigente0.1.23: corrigido+1duranteOCR; açãofoilparaasleituras selecionadas e selecionar todasvisíveis na revisão. Transaçãoatômica, impressão incompatível listada, cancelamentodeOCRconcorrente e proteçãodepausa/falha/desfazer. ConsulteENTREGA_023.md; retestefísicopendente. Seções seguintes sãohistórico.

Estado vigente 0.1.22: correção de Rooms/títulos em duas linhas e OCR japonês implementada. Cadastro EN, impressão única comprovada, básica assumida e pendências continuam preservados. Reteste físico necessário com Defiled Crypt, Cindervines japonesa e Webstrike Elite alternativa; guia horizontal disponível. Ver ENTREGA_022.md. As seções seguintes preservam o histórico.

**Estado atual0.1.17:** implementação do detector estrutural, câmera/OCR em memória, catálogo compacto, índice visual e OCR dirigido concluída para validação. Pacote inicial20identidades/59impressões/70referências; importação verificada e kitCasaOS preparado. Validação física, expansão de cobertura e implantação do serviço no servidor permanecem abertas. Consulte [ENTREGA_017.md](ENTREGA_017.md). O texto abaixo preserva a sequência histórica; não usar estados anteriores como situação atual.


**Estado atual após0.1.15:** pendências/motivos/ações/filtro, preview, ENautomático, faces/aliases, prova deunicidade eotimização do rodapé implementados e testados emLinux. Casos físicos e desempenhoS22aguardam reteste. Catálogo compacto/busca visual antesOCR/distribuição continuam pendentes. Histórico das solicitações abaixo preservado.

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

## Nova regra solicitada: edição não identificada e impressão única

Solicitação de 14/10/2026: o usuário observou que, quando a edição não foi identificada, o preview exibiu uma variante qualquer. Também relatou cartas com apenas uma impressão existente que continuaram sem edição. Registrar a explicação como observação do usuário; ainda não correlacionada individualmente com OCR/IDs do teste.

Comportamento para a próxima alteração:

- Nome/carta identificados, edição ainda desconhecida e **uma única impressão existente e confirmada**: assumir essa impressão padrão e usá-la no preview e na leitura, sem exigir escolha entre alternativas inexistentes.
- Havendo várias impressões/variantes possíveis: manter a edição pendente, com indicação clara de “Edição não identificada”. O preview deve distinguir a carta reconhecida de uma edição confirmada; usar a foto capturada ou sugestões explicitamente rotuladas, sem apresentar uma variante arbitrária como resultado.
- “Única impressão” precisa ser comprovada por catálogo/consulta completos de impressões físicas em inglês, incluindo variantes/reimpressões pertinentes. Um só resultado na base local, em uma página parcial, em cache incompleto/vencido ou em uma busca aproximada não comprova unicidade.
- Confirmar a identidade da carta antes desse atalho: a troca Attercop→Harried Artisan não deve ser legitimada só porque o candidato errado teria uma impressão única.
- Criar uma regra explícita para o caso único na próxima implementação, conciliando-a com os estados de inferência/revisão. Manter bloqueio de confirmação nos casos ambíguos; acabamento (foil/etched) continua uma questão separada.
- Validar os casos de impressão única comprovada, base parcial com um candidato, várias artes da mesma carta, nome aproximado incorreto e preview de edição pendente. Não escolher a versão padrão por preço ou popularidade quando existem alternativas.

Estado: incluído no TODO; código e APKs atuais não alterados nesta interação. A regra de inglês da seção anterior permanece solicitada para a próxima edição.

## Nova prioridade: identificar cada carta pendente e o motivo

Solicitação de 14/10/2026: no lote da0.1.12, o usuário não consegue salvar; o app informa2cartas pendentes, mas ele não consegue identificar quais são nem a pendência. Registrar como relato do usuário, sem inventar os motivos dessas duas cartas.

Comportamento para a próxima alteração:

- O aviso de bloqueio ao salvar deve oferecer acesso direto a “Ver pendências”, mostrando exatamente as leituras que impedem o salvamento.
- Mostrar número/posição da leitura na sessão, nome quando identificado e foto/miniatura; se não houver nome, usar “Carta não identificada” com a referência da leitura e a foto disponível.
- Exibir o motivo específico de cada pendência, incluindo todos os motivos aplicáveis: carta sem identificação, impressão/edição não escolhida, impressão apenas inferida que exige confirmação, verificação de reimpressão ainda pendente ou acabamento incompatível. Derivar os motivos dos estados reais que bloqueiam salvar, mantendo lista/contador/bloqueio consistentes.
- Oferecer ação correspondente ao lado do motivo: identificar carta, escolher/confirmar impressão, verificar reimpressões ou ajustar acabamento. Não usar apenas rótulo genérico “Pendente”.
- Na revisão, permitir filtrar “Somente pendentes” e navegar diretamente da mensagem de bloqueio para a leitura que precisa de ação. Atualizar lista, motivo e contador após correção persistida; se a gravação falhar, manter a pendência visível.
- Contar cartas pendentes distintas; uma carta com dois motivos não deve contar como duas cartas. Exibir ambos os motivos na mesma leitura.
- Não liberar o salvamento de impressões ambíguas só para remover o bloqueio. Conciliar com a regra de impressão única comprovada e com a confirmação exigida para as demais inferências.
- Validar pendências múltiplas no mesmo item, itens sem nome, impressão única/ambígua, falha ao gravar correção e sessão reaberta. O aviso “2 pendentes” deve levar a2leituras identificáveis, cada uma com motivo e ação.

Estado: incluído no TODO para a próxima alteração; nenhuma alteração de código/APK nem remoção de leituras nesta interação. O lote atual continua sem salvamento confirmado.

## Atualização após teste014 noS22

Usuário informou20cartas em3min, comBolhaConsumidora não identificada. Registro de28tentativas,19rascunhos e19escolhas revisadas. Os2bloqueios de salvamento identificáveis agora sãoSubterraneanSchooner(plci80s) eWaterbenderAscension(ptla79s): promoções sófoil escolhidas comacabamento incompatível; inferência/verificaçãojá foramlimpas. A próximaUIdeve mostrar claramente acabamento exigido/opçõesválidas e convidar a conferir a impressãofísica, sem mudarfoil automaticamentepara destravar. AdicionarBolha à regressão: tentativa30semname_hint éhipótese de correlação, precisa dereferência física/foto. MedianaOCR4,612s e rodapé3,719s(22/28); foco continua etapaextra derodapé, splitpreparo/arquivo/native.3minnoslogs cobre aproximadamente captura; revisão leva primeirocapture→última edição4min53s e salvamentoaindabloqueado. Não publicarpercentual de ganho/95%acerto.

## Caminho de velocidade e imagem local após os scans

Prioridade: separar/otimizar preparo+OCRextra de rodapé (maiorcustoobservado). Depois protótipo deíndicevisualcompacto local antesdeOCR, miniaturas sob orçamento inicialproposto250–500MB, referênciaspreparadasnonotebook/servidor. EspaçoS22medido~23,9GBlivres. Não baixarcatálogoJPEGcompleto nemsupor ganho porcachedepreview/pilotopósOCR. Mesmaarte emedições diferentes permanecempendentes semevidênciadeimpressão. Compararprecisão/p95/cartascorretas+revisãoantes deconsolidar. Detalhes atualizados emdocs/IMAGENS_LOCAL_SERVIDOR.md. Nenhumcódigo/servidor alterado nesta consulta.

## Plano integrado de execução

Solicitado14/10/2026: PLANO_ACAO_MTG_VAULT.md cobre todaesta lista, com matriz de aceitação, entregas incrementais, métricas, preservação/rollback e dependências externas. Prioridade: correção daspendências/regras e rodapé; depoiscatálogo/visual local. Documentação do plano não marca os itens como implementados.

## Ajuste após teste0.1.15 —15/10/2026
Usuário reforçou preferência por básica e impressão única. Correção0.1.16 descrita emENTREGA_016.md, comorigemassumidavisível e açãoexplícitapara pendentes antigos. Rigoroso eacabamento mantidos; catálogo/visual continuamabertos. Resultados0.1.15 emRESULTADO_TESTE_015.md; Delver<1min comDownignorada, precisão/ediçõesnãoconfirmadas.

## Prioridade após feedback0.1.16 —15/10/2026
Usuário relata demora entre cartas da mesma cor. Investigar detector de troca por estrutura/entrada antes de baixar limiares. Próxima sequência:troca→processamento/câmera emmemória→catálogoíndicevisual→OCRdirigido→validaçãodeimpressões. Fatos,hipóteses ecritérios emPROXIMOS_GANHOS_APOS_016.md. Snapshot016mostra20guardadas/prontas,masnãohá conferênciafísica oucommitconfirmados. Este ajuste édocumental, semnovaversão/APK.
