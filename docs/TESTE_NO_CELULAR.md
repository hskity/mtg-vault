# Teste no Android — etapa 9C

O APK será entregue para instalação manual. Android 7.0+ e processador ARM64.
Atualização 0.1.1: instalar por cima de 0.1.0, sem desinstalar. Primeiro confirmar que a tela inicial e Minha coleção abrem sem MissingPluginException.
Baixe no celular, abra o arquivo e autorize a instalação dessa origem se o Android solicitar.
Abra MTG Vault e permita a câmera quando solicitado. Não é necessário login.
Este é um build de teste assinado para instalação local; não é publicação na Play Store.

## Primeiro retorno
Informe modelo do celular, versão do Android e se o aplicativo abriu.
Se houver erro, envie a mensagem ou captura de tela. Não desinstale se já cadastrou cartas: os dados são locais e não há backup/sincronização ainda.

## Sequência curta
1. Minha coleção -> Adicionar carta. Pesquise uma carta, selecione a edição/número/idioma exatos, escolha acabamento e salve uma cópia.
2. Repita a mesma impressão: deve aumentar a quantidade. Outra edição deve ficar separada.
3. Feche e reabra o app e confirme que os registros persistem. Modo avião: coleção e imagens já baixadas devem continuar acessíveis.
4. Escanear carta: use uma carta moderna, boa luz e toda a carta dentro do guia. Anote nome, set, collector e idioma exibidos e compare com a carta física. Se estiver errado, use Identificação incorreta.
5. Scanner Rápido com adicionar automaticamente DESLIGADO: confirme uma carta, deixe-a diante da câmera por 5–10 segundos e confira que o contador não aumenta novamente.
6. Outra impressão pode ser lida após estabilizar. Para outra cópia da mesma impressão, toque Próxima carta. Confirme também que cancelar uma leitura não gera inclusão.

Somente depois desses testes considere habilitar auto-adicionar, usando lote de acabamento homogêneo e conferindo os registros após cada tentativa.
Foil não é detectado pela câmera; o acabamento do lote é informado pelo usuário.
Score de confiança é heurístico; não representa precisão comprovada.
Para comparação, fotografe o rodapé e informe set/collector reais da carta em caso de erro.
Preços LigaMagic ficam para possível v2; não há preços nesta versão.

## Registro sugerido
Carta física (nome/set/número/idioma):
Resultado do scanner:
Tempo aproximado:
Acabamento escolhido:
Duplicou a leitura sem toque Próxima carta? sim/não
Iluminação/sleeve/inclinação:

## Reteste 0.1.2 no Galaxy S22
Instalar como atualização sem desinstalar. Abra Escanear carta, posicione uma carta e capture. Confirmar ausência de PlatformException e anotar nome/set/collector retornados. Se houver falha, enviar print. Precisão e latência continuam sem validação no aparelho.

## Reteste 0.1.3
1. Atualizar sem desinstalar. Na busca manual, conferir imagem de cada versão; Ampliar deve abrir sem selecionar. Depois de carregar, as miniaturas devem continuar disponíveis offline.
2. Scanner: carta em pé, quatro bordas no guia, nome e rodapé visíveis. Toque para focar. Movimento deve manter amarelo; luz insuficiente/reflexo forte/pouco detalhe devem indicar vermelho. Com boa luz e posição estável, deve ficar verde e liberar captura.
3. Habilitar captura automática: conferir que não consulta enquanto indicador não está verde. Ler cartas de layouts diferentes e informar erros ou espera excessiva no amarelo/vermelho.
4. Foil deve iniciar desmarcado. Salvar nonfoil e foil da mesma impressão: devem permanecer separados. Em impressão somente foil, marcação explícita deve ser necessária.
5. Scanner Rápido: lote sem foil por padrão, auto-adicionar desligado. Confirmar prevenção de duplicação; Próxima carta libera outra cópia igual.
O verde indica condições estimadas da imagem, sem comprovar carta ou impressão correta. A confirmação manual continua necessária em ambiguidades.

0.1.3: opções do scanner disponíveis no ícone Ajustes (controles deslizantes). Captura automática começa ligada no Scanner Rápido. Seleção de foil do lote e auto-adicionar ficam em Ajustes.

## Versão 0.1.4
Instale como atualização sem desinstalar. Abra Scanner Rápido: Na mão é padrão. Segure o S22 normalmente, alinhe nome/rodapé e observe se pequenas oscilações permitem verde/leitura. Compare Ajustes > Alta precisão com aparelho apoiado. Teste Capturar em amarelo/vermelho: deve tentar OCR; não promete reconhecer uma imagem ilegível. Confira a edição e teste a proteção contra duplicatas.

## 0.1.5 — sessão rápida
Instale como atualização sem desinstalar. Abra Scanner Rápido e espere beep antes de trocar a carta. Manter a mesma carta no guia não deve aumentar o contador. Para cópias iguais retire a anterior por aproximadamente meio segundo, deixando fundo liso visível. Finalize em Revisar sessão, confira edições e marque foil; então confirme o lote. Saia/reabra antes de confirmar para verificar recuperação das leituras. Teste som com volume de mídia audível.

## 0.1.6
1. Instalar por cima, sem desinstalar. Confirmar coleção atual em Minha coleção e sessão pendente preservada.
2. Início mostra Scanner rápido e Minhas coleções; scanner individual oculto.
3. Ler lote; revisar; confirmar; escolher Trocas (criar se preciso). Mesma carta em Minha coleção não deve aumentar quando destino é Trocas.
4. Cancelar escolha de coleção e retornar: nenhuma carta adicionada; lote preservado.
5. Abrir galeria, rolar, sair e reabrir, depois sem internet: miniaturas baixadas devem continuar disponíveis. Comparar primeira abertura e cache; sem meta de latência medida no S22.
6. Menu de três pontos > Exportar CSV. Selecionar LigaMagic, conferir siglas, Salvar CSV, escolher Downloads. Abrir arquivo e conferir inglês, quantidade, set, número e Foil. Cancelar seletor deve permitir tentar outra vez.
7. Testar importação como coleção na LigaMagic, Moxfield e Archidekt (mapear colunas manualmente no último). Conferir prévia com uma carta foil e outra nonfoil antes de importar grande lote. Importação nos serviços ainda não validada. Campos desconhecidos não devem virar idioma/condição inventados.

## Atualização 0.1.7
1. Instalar sobre a versão anterior, sem desinstalar. Confirmar coleção existente.
2. Escanear 20–30 cartas diferentes, especialmente passando da sexta. Cada leitura deve emitir um beep e mostrar PRÓXIMO verde. Carta parada não pode incrementar o contador novamente.
3. Manter mídia audível e notificações em zero: o beep deve continuar. Zerar mídia: o beep deve ficar mudo. Os botões de volume no app devem ajustar mídia.
4. Revisar uma carta com impressão normal e tratamento especial: edição deve vir preenchida quando a identidade é reconhecida, priorizando a normal se evidência empatar. Alterar edição continua disponível. Marcar Foil somente quando necessário.
5. Repetir uma cópia: retirar a anterior e deixar o guia vazio por um instante. Testar com sleeves e iluminação usual.
6. Confirmar lote, escolher coleção de destino e conferir quantidades/exportação.

## Atualização 0.1.8
1. Instalar sobre a versão anterior sem desinstalar.
2. Ler algumas cartas e tocar no ícone Resetar sessão no topo. Cancelar deve manter contador e leituras.
3. Confirmar Resetar sessão deve zerar contador e revisão, mantendo as coleções salvas. A mesma carta deve poder iniciar a nova sessão.
4. Fechar e reabrir após reset: leituras descartadas não podem voltar.
5. Comparar cartas com rodapé pequeno ou escuro: conferir collector e edição sugeridos. A segunda passagem local só ocorre quando faltam dados ou há correção de OCR. Anotar casos errados e tempo percebido.

## Atualização 0.1.9 — Galaxy S22
Instale sobre 0.1.8, sem desinstalar. Confirme que coleções e leituras pendentes permanecem. Mantenha uma carta no guia durante uma consulta demorada: Pausar, Pular tentativa, foco, lanterna e saída devem responder. Pausar não pode criar nova leitura; Pular deve esperar troca da cena; Capturar permite uma tentativa explícita. Saia e reabra para conferir pendências.

Escaneie pelo menos 20 cartas, inclusive duas cópias iguais com retirada entre elas, versões normais/especiais, layouts antigos, sleeves e uma carta difícil. Conte apenas as cartas **corretamente catalogadas** após a revisão. Confira a impressão e o Scryfall ID quando possível; a preferência pela versão comum não deve apagar uma alternativa que tenha set e collector compatíveis. O beep e PRÓXIMO devem vir depois de a leitura aparecer no contador. Teste cancelar reset, falha de conexão, reset e reabertura.

Para comparar com 0.1.8, use o mesmo conjunto, luz e distância. Anote tempo do posicionamento até o beep por carta, mediana e casos lentos, impressões corretas e cartas corretas por minuto incluindo revisão. `adb logcat | grep -E 'MTG_SCAN|MTG_OCR|MTG_API'` separa captura, OCR, consulta e gravação. Se errar, envie foto frontal e rodapé, set/collector e a edição correta; não assuma acerto de 1–2 segundos sem medição no aparelho.
