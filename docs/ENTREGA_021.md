# MTG Vault0.1.21 — nomes portugueses, cadastro inglês

O teste020 mostrou falhas repetidas com Acólito de Aclazotz e Lutador Malamet. Usuário confirmou que havia cartas em português e autorizou cadastrá-las como inglês. O catálogo de17pacotes estava ativo; dessas duas identidadesLCI2023 não havia cobertura no recorte visual recente, portanto dependiam da consulta por nome. O teste parcial também tinha15leituras marcadas como impressão única com edição selecionada; os outros relatos de edição pendente não foram reproduzidos individualmente sem exemplos adicionais.

## Correção
- Índice local25972entradas de nomesPT (2157172bytesJSON, comprimido noAPK), derivado do MTGJSON e cruzado com OracleID/nome oficial inglês do Scryfall. Não há detector de idioma nem fotos enviadas.
- Duas entradas corrigem metadados ausentes/divergentes usando títulos verificados nas imagens oficiaisPT: Acólito de AclazotzLCI89 e Lutador MalametLCI199. Origem/hash e procedimento emPRINTED_NAMES_021.md. Dados revisados ficam separados da lógica do resolvedor.
- O nome aponta uma identidade, nunca prova unicidade de impressão. Consulta-se o catálogo completo local verificado ou o histórico onlineEN doOracle; somente impressões físicasEN dessa identidade são elegíveis. Respostas inconsistentes, vencidas ou canceladas não viram singleton automático.
- Uma impressãoEN completa é atribuída como única; múltiplas impressões seguem a política básica nos perfisRápido/Equilibrado. Rigoroso preserva revisão de múltiplas variantes semrodapéexato. Nenhuma cartaPT é persistida como impressão selecionada.
- Aceita acentos ausentes e um dígito espúrio antes de um título longo somente quando o restante é um nome completo indexado. Colisões entre identidades não são resolvidas arbitrariamente. Não introduz tradução por palavras nem fuzzy amplo.
- OCR orientado pelas referências visuais também recebe os títulosPT dessas mesmas identidades, sem alterar a imagem/câmera ou a política de foco020.
- Aplicar impressão básica às pendentes usa o mesmo índice. Novas fotos guardadas sem identificação preservam o nome que foi lido, quando houver, no campo já existente; banco/esquema não alterados. Pendências antigas sem nome não são reconstruídas por adivinhação.

## Validação
219testesFlutter aprovados(11novos),3testesPython do gerador e analyze semproblemas. Regressões incluem os dois exemplos reais nos3perfis, cadastroEN/pendências, consultaúnicalocal semrede, múltiplasvariantes, perfilrigoroso, dadosvencidos/PT/misturados, colisões e cancelamento; suítes de captura/revisão/coleções preservadas. Um testeopt-indo corpus não executado nestaalteração.

## Limites
Nomes ausentes do índice, OCR semtítulo ou nomes muito corrompidos ainda podem exigir revisão. O trecho coletado continha7falhas sem nomelegível; esta correção de identidade não prova resolver essas imagens. Edição escolhida como básica continua uma preferência de inventário, não uma leitura física de rodapé. Reteste noS22 pendente; sem promessa de taxa de acerto/velocidade medida.

## Entrega
APKs e instalação em preparação; estado final no checkpoint. Assinatura/appId/coleções/catálogo018 preservados. Não requer copiar novos arquivos noCasaOS; o índice de nomes acompanha oAPK. A biblioteca visual não foi ampliada nesta alteração.

Publicação completa exige main/tag e Release com anexos. O acesso automatizado aoForgejo permanece bloqueado por verificação administrativa do navegador. Não usar outro acesso para contornar essa restrição.
