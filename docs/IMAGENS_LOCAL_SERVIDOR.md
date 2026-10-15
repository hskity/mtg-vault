# Imagens no celular e uso de servidor

É válido guardar imagens no celular com orçamento de armazenamento e carregamento sob demanda. O Vault já usa cache de imagens oficiais de até 256 MiB, caminhos quentes de até 512 arquivos e filas limitadas; esse cache atende prévias/revisão e não significa que o catálogo esteja preparado para reconhecimento offline. O caminho principal continua OCR da foto, então só baixar imagens não elimina o custo de OCR/consulta.

## Dimensionamento ilustrativo
100 mil imagens de 15 KB somam 1,5 GB; de 50 KB, 5 GB (unidades decimais, médias hipotéticas, não medidas do catálogo). Decodificar imagens também custa CPU e memória: tamanho do JPEG em disco não é tamanho do bitmap. Não é necessário manter todas abertas em memória.

Um índice visual compacto pode usar muito menos espaço: hipoteticamente 100 mil vetores de 128 valores int8 ocupam 12,8 MB só de vetores. IDs, mapas arte→impressões/idiomas/faces, índice, modelo e buffers acrescentam espaço. Isso ilustra tamanho; não comprova precisão ou tempo. Um hash pequeno pode reduzir mais, mas confunde artes/recortes e não distingue mesma arte em várias edições.

## O que o servidor pode fazer
Guardar todas as imagens num servidor próprio não acelera o scanner por si: as imagens oficiais já vêm de servidores e ainda haveria download/rede. Um servidor pode preparar referências, extrair descritores e montar índices versionados para distribuição ao celular, reduzindo o trabalho de preparação no aparelho.

Reconhecimento remoto é outra arquitetura: enviar foto/crop, buscar candidatos e receber resposta. Permite uma base grande e atualizada com menos armazenamento local, mas acrescenta upload/latência, dependência da conexão, custo e tratamento das fotos. Precisa competir com processamento local no mesmo S22/lote antes de ser adotado.

Recomendação a avaliar: metadados/indexação visual compacta no celular para consulta local; miniaturas das cartas usadas guardadas sob limite; servidor opcional para preparar/atualizar a base e atender desconhecidas. A impressão específica continua sendo resolvida por edição/número/variante confiáveis e escolha quando ambígua, não só por arte. O protótipo deve medir recall, impressão correta, desconhecidas, latência total e armazenamento real.

A orientação oficial do Scryfall recomenda bulk e processamento local para grandes volumes de consultas simples. Fonte: https://scryfall.com/docs/faqs/i-m-having-trouble-accessing-the-scryfall-api-or-i-m-blocked-17 . Metadados oficiais de tamanho do bulk já foram preservados na auditoria; não houve download do catálogo nem criação de servidor nesta tarefa.

## Atualização após scans reais no S22 — 14/10/2026

Na0.1.14diagnóstico: OCRtotal mediana4,612s (28tentativas), rodapéextra3,719s (22ocorrências), preparo inicial0,763s, primeira chamada nativa0,172s, resolução12,314ms mediana/p952046,459ms (27ocorrências, muitosdadosquecidos). Rodapé extra reúnepreparo+arquivo+OCRnativoextra e ainda requer separação. Não somar essasmedianas como se fossem medição de uma só carta. A evidência atual prioriza reduzir custo depreparo/rodapé, preservando legibilidade/edição, antes de esperar grande efeito de trocar onde asimagens ficam. Precisão completa não medida; doisacabamentos ainda bloqueiamsalvamento.

Espaço atual do S22 consultado comdf /data:23327052KiBdisponíveis, cerca23,9GBdecimais(22,25GiB). Portanto um orçamento local inicial de250–500MBpara índice+miniaturas éviável quantoao armazenamento atual; valor proposto, não base baixada ou garantia de desempenho. Reavaliar espaço antes dedownload, manter limite/remoçãodecache e evitar todas asimagens decodificadas emRAM.

Dimensionamento ilustrativo com20KBpor miniatura (média hipotética, não medida):5000imagens100MB;10000imagens200MB;50000imagens1GB. Catálogo completo deimagens pode ocuparváriosGB dependendo dequantidade/qualidade/faces/variantes. Um índice de128valoresint8porreferência ocupa12,8MBpara100000referências sóde vetores; modelo, IDs, metadados, grafo de busca e buffers somamà parte. Não usarhashpequeno como prova decerteza deimpressão.

Arquitetura proposta a validar: preparo dasreferências/índice no notebook ouservidor; distribuição empacotesversionados; busca visual local antes deOCRcomcandidatosindexados; minaturas necessárias sobcache; leitura título/rodapé quando necessária para diferenciar/validar, comfallback de carta inteira econsultaonline para casosforadabase. Arteigual emvárias edições continua ambígua eexige evidência deimpressão/revisão; armazenamento local nãoconfirma variante.

Estado atualdocódigo: cache oficial256MiBpara prévias/revisão; piloto visual até200referências, etapaexecutada depois deOCR, experimental e não demonstra recuperação dedescoberta semtítulo. Apenasbaixarimagens ou ativarpilotoassimnão torna omotorvisualprioritário. Énecessáriomudar/validar opipeline para obter benefício; não declarar essa arquitetura pronta noAPK014.

Oservidor ajuda principalmente preparandobase/descritores e atualizações. Apenas hospedarJPEGs continua requerendo download e não remove custo deOCRnesteapp. Reconhecimento remoto dafoto pode ser testado comoalternativa, mas incorpora rede/upload/latência e precisa competir com consulta local no mesmo aparelho/lote. Semimplantaçãodeservidor/downloadmassivo nesta consulta.

Fonteprimária: [Orientação oficialScryfall para grande volume e processamento local](https://scryfall.com/docs/faqs/i-m-having-trouble-accessing-the-scryfall-api-or-i-m-blocked-17), verificada14/10/2026. Recomenda bulkparaconsultassimples/imagens emvolume e processamento nos própriossistemas. Não valida precisão domodelovisual nem tamanhoshipotéticos acima.
