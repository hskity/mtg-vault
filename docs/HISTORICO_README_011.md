# MTG Vault — MVP Android 0.1.11

APK de teste para Android7.0+ (API24) / ARM64. Nenhum login necessário.

## Etapas 1 a 6 — 0.1.11+12

Sessões longas com filas/caches limitados; caminho seletivo; dados locais por edição com download explícito/cancelável; última leitura/+1/desfazer e revisão em lote; fotos não resolvidas recuperáveis; piloto visual opcional desligado; modos Rápido, Equilibrado (padrão) e Rigoroso.

Relatório, medições, limites e roteiro: docs/RELATORIO_ETAPAS_1_A_6_011.md. Resultados Linux não comprovam latência/acerto/memória/aquecimento no S22. Metas de tempo não são atrasos nem promessas.

Ambiente Linux: tools/setup_mtg_linux.py --project apontando para esta raiz. Preserve a chave para atualizar sem desinstalar. Não usar /workspace de outro ambiente. SDKs e caches não estão no ZIP.

## Funcionalidades
Início escuro com Scanner Rápido e Minhas coleções. Scanner individual oculto nesta versão.
Câmera com guia/lanterna e OCR ML Kit Latin; cruza rodapé/nome com Scryfall.
Consulta de impressão por set/collector/idioma, nome+set e busca aproximada para Oracle seguido de impressões.
Revisão do lote antes de adicionar, com impressão sugerida automaticamente e correção opcional com imagens.
Busca manual por nome/set/idioma e escolha da edição correta.
Coleções nomeadas SQLite offline; quantidade por coleção, ScryfallID, idioma, acabamento e condição.
Lista/grid, busca, filtros edição/cor/raridade/tipo/acabamento/idioma e ordenação nome/quantidade/edição/data.
Ajuste +/- quantidade; última cópia exige confirmação para remover.
Cache Scryfall/JSON e imagens oficiais já baixadas disponíveis offline.

## Scanner Rápido — 0.1.7
Captura automática inicia em Na mão. Uma leitura é guardada como pendência no SQLite; câmera retoma, emite beep e vibração. O contador mostra leituras da sessão, ainda não adicionadas à coleção.
Trocar a carta permite continuar sem tocar em botão. A mesma carta mantida no guia não repete. Para cópias iguais (ou outra edição do mesmo nome), retire a anterior por um instante, deixando fundo liso e iluminado visível: o detector exige 320ms de guia vazio. Tremor, escuridão e OCR vazio isolados não liberam repetição. Detecção é heurística e precisa de teste físico no S22.
Revisar sessão mostra a foto capturada (JPEG 252px) e a imagem oficial, permite escolher/corrigir edição, marcar Foil/Etched e remover leituras. Foil inicia desmarcado. Entre impressões compatíveis da mesma carta, prioriza tratamento comum e, como desempate, menor preço Scryfall disponível na mesma moeda. Evidência mais forte de set/número prevalece; identidades de cartas diferentes ainda exigem escolha. Preço é aproximação de disponibilidade, não comprovação. Acabamento incompatível bloqueia a confirmação final.
Confirmar e adicionar grava o lote em uma transação e remove pendências; repetir não duplica. Sair e reabrir recupera a sessão. Nenhuma carta entra na coleção durante captura rápida.
Idioma não exige confirmação nem bloqueia evidência exata por nome/set/número. Ausência no OCR fica como não identificado (und), mesmo com referência visual em inglês. Registros anteriores permanecem com os idiomas já cadastrados.
Comparação visual de referências é adiada no scanner rápido; candidatos permanecem disponíveis em Alterar edição. Alta precisão continua opcional. O beep usa AudioTrack com USAGE_MEDIA; botões de volume controlam mídia. PRÓXIMO aparece em verde e negrito abaixo do guia depois de salvar a leitura e retomar a câmera. Erros temporários não desligam o automático; pausa de 2s antes de tentar novamente. Falta de frames por 4s tenta reabrir a câmera (até duas tentativas sem frames válidos).

## Validado
Flutter3.44.9 / Dart3.12.2. Validação desta versão em docs/VALIDATION.md.
SQL/migrações/cache/concorrrência e bloqueio de leituras cobertos por testes.
Tela inicial renderizada e conferida. Consulta Scryfall ao vivo conferida.
APK compilado ARM64, assinatura verificada e permissões inspecionadas.
Detalhes/logs em docs/VALIDATION.md.

## Ainda precisa de teste no Android (9C)
Instalação, câmera, OCR, edição correta, latência, imagens offline e prevenção de duplicações reais.
Confiança é score heurístico; 97% NÃO significa taxa de acerto comprovada.
Meta1–2s não comprovada; verificação de reimpressões pode exigir consultas adicionais.
Comparação RGB da arte só ordena candidatos; não há reconhecimento de símbolos, correção de perspectiva ou busca global por foto.
OCR Latin inicialmente; outros scripts não habilitados. Layouts antigos/fullart/sleeves/glare precisam de avaliação.
Webcam não foi acessada; scanner usa a câmera do Android. Não há acesso remoto ao celular pelo app.
Sem login, backup na nuvem ou deckbuilder. Coleções persistentes no aparelho; exportação CSV disponível.
Instale como atualização sem desinstalar, preservando a coleção e as leituras pendentes. CSV não é backup completo com restauração de sessões.
Roteiro em docs/TESTE_NO_CELULAR.md.

## Preços
Somente LigaMagic em BRL será fonte válida brasileira; integração adiada para possívelv2 após app pronto.
Não há preços ou ordenação por valor habilitados. Nenhum preço Scryfall usado na interface. Metadados de preço são usados somente para desempatar sugestões de impressão.
Nenhum acesso/scraping LigaMagic iniciado.

## Reproduzir
Flutter>=3.44, Dart>=3.12, JDK17, AndroidSDK36.
flutter pub get
python3 tools/check_android_plugins.py
flutter analyze
flutter test
python3 tools/configure_android.py
flutter build apk --release --target-platform android-arm64 --split-per-abi

Android scaffold incluído. Assinatura de desenvolvimento preservada em android/app/development.keystore, para APKs locais de teste; não é assinatura de publicação PlayStore.
Não mudar essa chave para atualizar instalações de teste existentes.
Ferramentas/SDKs/caches não incluídos no pacote. pubspec.lock preserva dependências resolvidas.

## Correção 0.1.1
O APK 0.1.0 foi gerado sem registro dos plugins nativos e falhou no Galaxy S22 ao abrir SQLite (MissingPluginException).
Registros regenerados após criar android/. Sempre executar flutter pub get depois de criar ou copiar o scaffold Android; a verificação tools/check_android_plugins.py impede repetir a omissão.
Instalar 0.1.1 como atualização, sem desinstalar. A validação no aparelho continua pendente.

Depois de compilar, conferir o APK: python3 tools/check_android_plugins.py --apk build/app/outputs/flutter-apk/app-arm64-v8a-release.apk (usa mapping R8 da mesma compilação).

## Correção 0.1.2
No S22, leitura falhou em ML Kit InputImage.fromFilePath com NullPointerException. R8 removeu os construtores públicos sem argumentos de CommonComponentRegistrar, VisionCommonRegistrar e TextRegistrar. Regras explícitas preservam registradores e construtores chamados por reflexão, mantendo otimização do restante do APK. check_android_plugins.py agora confere as definições dos construtores públicos no DEX; a verificação falha no APK 0.1.1.
Referência Android: https://developer.android.com/build/releases/agp-9-0-0-release-notes (strictFullModeForKeepRules).

## Ajustes 0.1.3
- Escolha de impressão e busca manual: previews de 100px com URI small e cache privado. Toque em Ampliar para abrir a imagem normal, baixada somente quando solicitada na interface (o resolvedor visual também pode usar normal).
- Scanner: guia com vermelho (luz/reflexo/pouco detalhe), amarelo (movimento/estabilizando) e verde (qualidade estimada e estabilidade). Plano Y amostrado no guia a cada 160ms. Aproximadamente 800ms de comparações estáveis antes de liberar leitura; frame deve ter no máximo 600ms. Não há consulta à API durante espera de estabilidade.
- Foco e exposição no centro do guia; toque na prévia repete o foco. Stream pausado antes da foto e retomado depois da leitura. Foto capturada também é checada por iluminação/detalhe antes da consulta Scryfall.
- Se o monitor de stream falhar, captura automática é desabilitada e há alternativa manual com aviso. O monitor é heurístico: não mede a distância de foco real, não detecta os quatro cantos, nem verifica automaticamente o enquadramento da carta. Usuário deve alinhar as bordas ao guia; limiares precisam ser avaliados no S22.
- Checkbox Foil desmarcado por padrão. Desmarcado grava nonfoil quando disponível; impressões somente foil exigem marcação explícita. Variante etched tem confirmação adicional. Uma seleção explícita do lote é mantida na confirmação do scanner rápido.
- Erros de leitura apresentam mensagem curta; stack técnico fica em debugPrint.

A versão 0.1.2 abriu e escaneou no S22 conforme retorno do usuário. Nova experiência 0.1.3 ainda requer validação física, especialmente foco, estabilidade, sleeves e latência.

O guia ocupa até 48% da altura da tela, com painel inferior compacto. Captura automática, acabamento do lote e auto-adicionar ficam em Ajustes, sem cobrir a carta. A leitura é pausada enquanto Ajustes está aberto e exige nova estabilização ao fechar.

## Ajustes 0.1.4 — captura na mão
- Na mão é o padrão ao abrir o scanner. Pequenos movimentos são suavizados em blocos de luminância; tolerância 14/255 e janela de 240ms de comparações aceitáveis (amostras a cada 160ms). Apenas luz muito baixa ou excessiva bloqueia automaticamente; detalhe/contraste não bloqueiam este modo.
- Ajustes > Alta precisão mantém os critérios da 0.1.3 para aparelho apoiado/scanner fixo: diferença 4,5/255, 800ms, contraste/detalhe e checagem da foto.
- Capturar funciona em qualquer cor nos dois modos. Captura manual não exige estabilidade nem passa pelo bloqueio de qualidade da foto. OCR legível e regras de identificação continuam necessários.
- Modo na mão automático também não rejeita a foto pelo antigo limiar de detalhe. Leituras ambíguas continuam exigindo escolha; duas observações e bloqueio de duplicações do scanner rápido preservados.
- Trocar o modo reinicia avaliação de movimento, preservando o bloqueio da impressão já lida. Modo selecionado vale nesta sessão; reabrir inicia Na mão.
- Limiares são heurísticos; validação física desta versão no S22 está pendente.

## 0.1.6 — galeria, coleções e exportação
O cache anterior retornava a própria Future no whenComplete; isso bloqueava a conclusão do download. Correção com callback void e teste de regressão. Galeria usa imagens small, memória de caminhos, cache em disco, cliente HTTP reutilizado e até quatro downloads simultâneos. Primeiras 12 miniaturas antecipadas; leitura já confirmada antecipa a própria miniatura sem bloquear beep. Detalhes maiores continuam usando normal.
Ao confirmar o scanner rápido, escolher uma coleção existente ou criar uma nova. Cancelar preserva o lote. Migração SQLite v4 para v5 preserva IDs, quantidades, metadados, cache e pendências em Minha coleção. Mesma impressão soma apenas dentro de cada coleção.
Minhas coleções permite trocar coleção, visualizar todas e criar coleção. Menu de três pontos > Exportar CSV > formato > Salvar CSV abre o seletor Android; escolher Downloads ou outro destino. Nenhuma permissão de armazenamento ampla necessária.
Exporta a coleção selecionada inteira sem filtros de busca, com quantidade, nome canônico inglês, edição, set code, número e acabamento. Metadata Scryfall fornece inglês sem depender do idioma físico; registros antigos sem metadata consultam ID com cache, e erro impede nome traduzido silencioso.
LigaMagic usa exatamente as 13 colunas do modelo anexado, em UTF-8 BOM e RFC4180 (vírgulas/aspas/quebras). Extras contém Foil/Etched. Siglas observadas no anexo são sugeridas; Conferir siglas permite corrigir qualquer edição/variante antes de salvar. Não há catálogo completo de siglas próprias da LigaMagic. Não adivinha idioma ou condição desconhecidos: campos vazios; idioma opcional pode ser definido só na exportação.
Moxfield: perfil CSV com Count, Name, Edition, Collector Number, Condition, Language e Foil (vazio/foil/etched), demais colunas opcionais. Exportação testada localmente; importação real no serviço não validada, pois documentação pública carregada não fornece esquema completo acessível.
Archidekt/CSV completo: colunas em inglês e Scryfall ID para identificar impressão exata. No Archidekt, usar mapeamento manual, conforme documentação oficial de importação: https://archidekt.com/news/5891613?page=1. Conferir prévia de impressão/acabamento, principalmente etched. Não envia arquivos ou modifica contas externas.
Preços LigaMagic continuam adiados para v2.

## Atualização 0.1.8
Resetar sessão (ícone no topo do Scanner Rápido) descarta somente leituras pendentes após confirmação. Coleções já salvas permanecem intactas. Cancelar ou falhar a exclusão mantém a sessão; o reset bem-sucedido também libera a detecção para a primeira carta da nova sessão.

Rodapé incompleto recebe uma única segunda leitura local, com recorte, escala de cinza, normalização de contraste e ampliação limitada. A transformação das imagens roda fora da interface. Correções de caracteres são restritas ao número de colecionador e recebem confiança reduzida. Set, nome e sufixos válidos são preservados.

O guia enviado foi usado como referência para estas melhorias incrementais. Não há GPT/API paga para reconhecimento, detecção de falsificação, promessa de acurácia, CLAHE ou correção de perspectiva nesta versão. O ganho e a latência adicionais precisam ser medidos em fotos reais do S22.

## Atualização 0.1.9
Pausa e pulo permanecem disponíveis durante OCR e consulta. Tentativas antigas são descartadas após pausa, pulo, reset ou saída. O scanner faz uma leitura por vez, reutiliza o reconhecedor e limita esperas; consulta e OCR registram tempos em `MTG_SCAN`, `MTG_OCR` e `MTG_API`.

O desempate por versão comum/preço só ocorre entre impressões com evidência equivalente. A revisão sinaliza quando a impressão foi inferida com pouca evidência. Após três falhas na mesma cena, troque a carta ou toque em Capturar para tentar novamente. A fila proposta para guardar fotos não identificadas ainda não existe. Consulte docs/SCANNER_TAREFAS_2_4.md e docs/VALIDATION.md.
