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
APKs ARM64 normal e diagnóstico validados com assinatura original, versão0.1.21/code2022, asset de nomes/hash idêntico à fonte e avisoMIT incluído. Diagnóstico instalado-r noS22 comSuccess; versão2022 confirmada, registro da instalação original07/10mantido, semdesinstalar/limpardados. Banco privado não extraído. Código/tagv0.1.21:396c26f8de6dcd6b2d5ecc76896d130fb15c3f09 enviados e conferidos no remoto. Assinatura/appId/coleções/catálogo018 preservados. Não requer copiar novos arquivos noCasaOS; o índice de nomes acompanha oAPK. A biblioteca visual não foi ampliada nesta alteração.

Publicação completa exige main/tag e Release com anexos. O acesso automatizado aoForgejo permanece bloqueado por verificação administrativa do navegador. Não usar outro acesso para contornar essa restrição.

SHA256 normal: `7f50420bc64f844c5368d7ba6d7adb521c4813a6cd06f852150e89d22842ab76`. Diagnóstico: `0117fc5ea0ee75fe8aab3609d9ff5fa7008a6260a6384a39a0cd0c052eeaed41`. Cada APK34631803bytes. ZIP de fontesgitarchive semchaves preparado na entrega local; documentação posterior tem commit separado sem alteração do código compilado. **Release com anexos pendente**: navegador negou acesso por verificação administrativa indisponível. Guia e arquivos prontos na entrega local0.1.21.
