# 0.1.15 — primeira entrega do plano de ação

## Resultado implementado

A revisão identifica cada leitura por posição/nome/foto, lista os motivos reais que impedem salvar, oferece filtro Somente pendentes e Ver pendências, verificação por item e correção explícita de acabamento. O contador usa a mesma fonte de motivos que o bloqueio de salvamento; uma carta com vários motivos continua contando uma vez. Acabamentos disponíveis aparecem ao lado do conflito. Impressões não escolhidas/inferidas não exibem imagem oficial de uma variante qualquer como resultado confirmado. O scanner mostra sugestão/edição não identificada e oferece guardar foto para revisão quando não encontra a carta.

Novas leituras automáticas assumem inglês(en); impressão exata/busca/candidatos locais seguem essa política. O detector de idioma não é usado para decidir idioma das novas leituras. Tokens de idioma ainda delimitam o código de set no parsing, sem virar idioma selecionado. Textos antigos e escolha manual explícita são preservados. Títulos em português podem levar a candidato inglês por identidade/alias catalogado; resultados aproximados continuam exigindo confirmação. Nenhuma coleção antiga foi convertida em massa.

Faces e nomes alternativos são indexados. Quando a carta foi identificada pelo nome exato e só há uma impressão candidata, uma consulta global de todas as impressões físicas em inglês valida a unicidade: mesmoOracle/ID, dados frescos, paginação completa, nenhuma evidência contraditória/corrigida. Apenas então assume a impressão. Um resultado local/parcial/vencido, alias fuzzy não exato, Oracle estranho ou paginação truncada não comprova impressão única. Várias impressões mantêm revisão; preço não desempata certeza. Acabamento permanece separado, inclusive em impressão única.

## Rodapé otimizado

A ampliação cúbica de uma imagem já em tons de cinza repetia cálculos idênticos paraRGB/alpha e criava objetos/pixels repetidamente. A implementação nova usa buffers e calcula a mesma interpolação uma vez por intensidade, com mesma saturação/bordas, resolução, geometria, normalização e qualidadeJPEG. Não diminui qualidade nem ignora set/número para acelerar. O caminho anterior permanece selecionável via --dart-define=MTG_LEGACY_FOOTER=true para A/B; padrão é otimizado. Telemetria agora separa preparo, arquivo e segunda chamada OCR do rodapé.

Prova automatizada: todos os pixels foram iguais em quatro dimensões/escala/bordas, inclusive632×221→1264×442 e caso de redução não integral. OJPEGgerado também foi idêntico para o mesmo input sintético632×883. Benchmark isolado em notebook:5amostras após aquecimento por caminho; mediana antigo1,008025s e novo0,286825s (aprox71,5%menos nessa preparação). Dados emfooter_bench_015.json. Esse número não é redução de tempo total no S22 nem mede acerto de cartas físicas. A comprovação de pixels/JPEG aplica-se aos inputs de regressão; a medição no aparelho ainda depende de reteste.

## Coleta e regressões

Coletor agora registra perda de USB, aguarda reconexão com espera limitada por tentativa e recupera até10000linhas do bufferAndroid, filtrando timestamps e deduplicando overlap com memória limitada. BufferAndroid é finito; reconexão não garante ausência de perda, e eventos de perda/reconexão constam no resumo. As linhas têm timestamp original quando disponível. Não limpa logcat nem envia fotos/dados a servidor. Teste deCLI simula queda/reconexão e prova uma captura contada uma vez após replay.

Suíte143testes completos aprovada, mais2testes adicionais de revisão/seleção (145 distintos).17testes focados de UI/domínio aprovados (incluídos nos145);16core/benchmark aprovados antes do último teste deviewport (incluídos).7testesPython de ferramentas aprovados. Análise sem issues. Testes de pausa/skip/reset, sessão longa simulada, duplicação, OCRfallback, memória/filas limitadas, SQLite/reabertura, tela acordada e falha de gravação seguem aprovados. Dois testes antigos de texto foram ajustados para o novo motivo e expectativas antigas de idioma automático foram atualizadas paraEN; bloqueios/rollback continuam testados.

## Limites e continuidade

Nenhum novo resultado físico ou percentual de acerto é declarado. Gumdrop/Attercop/variantes/MostBird/Bolha são casos do lote de referência; faces, políticas e pendências melhoraram, mas o acerto de cada caso precisa ser conferido nas fotos/aparelho. Bolha não foi reproduzida sem foto física, e a possível tentativa30 permanece hipótese. As imagens do novo motor visual/catálogo compacto ainda não foram implementadas nesta primeira entrega; seguem nas entregas2–3. Não há servidor implantado nem download do catálogo inteiro.

Chave, applicationId, schemaSQLitev5, lock, perfis, gates de troca/captura, cache de imagens e ponteAndroid preservados. Campo recognized_name foi acrescentado aoJSONdo rascunho com leitura compatível com versões anteriores; nenhuma migração de tabela. Coleções e rascunhos existentes não foram descartados. Para reversão, recompilar caminho anterior comversionCode superior, sem desinstalar ou forçar downgrade.

Próxima ação externa após validar APKs: reconectarS22 e repetir o lote conhecido com0.1.15diagnóstico, incluindo revisão/salvamento e conferência de impressão. Se disponibilidade for curta, começar pelos casos problemáticos, depois mesmas20; sessões100+depois dos ganhos iniciais. Usar mesma luz/mode/base/rede/temperatura, alternarA/Bsecomparar legado, registrar todos os erros e tempo completo. Fotos frente/rodapé daBolha são necessárias para validar esse caso. Não marcarfoil só para destravar; conferir a carta física.


A seleção em lote é limpa ao mudar o filtro; leituras corrigidas e ocultadas deixam a seleção. Teste de transição preserva gravações e impede editar itens ocultos por seleção antiga.

## Validação e artefatos

0.1.15+16, versionCode2016, br.com.henrique.mtg_vault, ARM64 exclusivo, min24/target36.
143 testes completos mais2casosUI adicionais (145distintos);7 ferramentasPython aprovadas; análise sem issues.
17 testes focados UI/domínio e16core/benchmark aprovados, incluídos nos145.
APK normal: 15f1aeee977c0daae25d9cf871790c1338ff8beddd58dcbdbeb8e544065ea124.
APK diagnóstico: b94de463cfa6532e5a149e9fa4075f364ea737ba0a0c8f37bcf6bd49de1bbb99.
Ambos assinadosv2, certificadoSHA256 298b88ae2a5a8edf634ce19cffdf1656633ab60699ebae39f7261564d3642397, chave idêntica à base014.
Plugins câmera/SQLite/OCR e registradores MLKit preservados; canal screen_awake presente.
SchemaSQLitev5, lock, perfis, gates, imagemcache e ponteAndroid preservados; nenhuma coleção/rascunho apagado.
Pendências centralizadas: filtro/posição/nome/foto/motivo/ações; previewsem imagem arbitrária de impressão inferida.
Inglês em novasleituras automáticas; dadosantigos e escolha manualpreservados; aliases/faces indexados.
Impressãoúnica assumida apenas comnomeexato, queryglobalEnglishcompleta/fresca/mesmoOracle e evidência semconflito.
Footercúbicogray preserva pixels4casos eJPEGdo input632x883; benchmarknotebook med1.008025s→.286825s; não élatência/acertoS22medidos.
Diagnóstico separa footerprepare/arquivo/native; MTG_LEGACY_FOOTER=true permitecaminho antigo paraA/B.
Coletor registra quedadeUSB/reconecta/replaydeduplicado; Androidbuffer limitado podeperderlinhas.
Semnova validaçãofísicado015/Bolha; catálogo/motorvisualantesOCR/distribuição permanecementregas seguintes.
