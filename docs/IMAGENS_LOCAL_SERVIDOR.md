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
