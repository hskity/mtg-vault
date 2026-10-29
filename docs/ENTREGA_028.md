# MTG Vault 0.1.28 — Menu compacto e área de captura

## Correção solicitada

O painel fixo da0.1.27 reduziu excessivamente a câmera. A0.1.28 remove a reserva de até300pontos e mantém somente duas faixas de48pontos para controles rápidos. O botão **Menu** abre os detalhes como painel rolável e **Recolher menu** fecha. Modo, ajustes, pesquisa, revisão e reset ficam no menu; pausa, pular, captura e cópia permanecem acessíveis. O resumo compacto preserva o aviso de revisão da impressão e os detalhes completos permanecem no menu/revisão.

O menu pausa novas capturas enquanto aberto. Expandir/recolher não redimensiona o preview nem muda as coordenadas do guia. O aviso único de cópia/desfazer ocupa um espaço de status já reservado; não desloca a câmera. Foram preservados OCR japonês/chinês, preferência de idioma e salvamento anterior ao som.

Não foram alteradas as funções de câmera, transformação de recorte, escala de imagem, foco, amostragem de qualidade ou OCR. O método que calcula o guia continua igual à0.1.27; o espaço disponível cresce pela redução dos controles. Tocar em Rooms mantém o guia horizontal e os mesmos testes de geometria. A versão foi elevada para0.1.28+29/code2029.

## Comparação reproduzida

Medição de widgets Flutter com fonte real e escala de texto1,2. Câmera substituída por fundo preto e leitura fictícia. **As imagens abaixo não são capturas físicas do S22.** Unidades em pontos lógicos.

| Tela | Preview antes→depois | Guia antes→depois (L×A) | Painel antes→depois |
|---|---|---|---|
| 320×640 | 320×288 → 320×448 | 157,2×219,6 → 260,3×363,6 | 243,2 → 96 |
| 390×844 | 390×435,2 → 390×652 | 252,1×352,1 → 327,6×457,6 | 300 → 96 |

Em320×640, a área do preview cresce55,6% e a área do guia174,1%; em390×844, o preview cresce49,8% e o guia68,9%. Isso mede layout, não ganho de precisão/velocidade. O guia fica fora dos controles. O menu aberto cobre a imagem temporariamente com captura pausada, sem mudar a geometria por trás; ao fechar, reaparece integralmente.

Antes320×640:

![Simulação anterior](screenshots/028/027_320_compact.png)

Depois320×640:

![Simulação nova](screenshots/028/028_320_compact.png)

Menu aberto:

![Menu recolhível em simulação](screenshots/028/028_320_menu.png)

[Antes390×844](screenshots/028/027_390_compact.png) · [Depois390×844](screenshots/028/028_390_compact.png)

## Validação e entrega

Análise Flutter limpa. Suíte completa de282testes aprovada, dois opt-in ignorados. Depois do refinamento do rótulo Menu/aviso de revisão, dois testes de layout com fontes reais e19regressões de cópia, salvamento, foil e sessão passaram novamente. Os testes verificam menu aberto/fechado, retrato/Rooms, guia sem sobreposição, cópias rápidas com aviso único e desfazer, modos, tela acordada, pesquisa/ajustes, reset e OCR atrasado. Ferramentas Python e código Kotlin não foram alterados nesta correção.

APKs ARM64 normal e diagnóstico compilados a partir do código final:39.271.777bytes cada, versão0.1.28/code2029, mesma assinatura original, sem dados de usuário. Plugins/construtores ML Kit e catálogo024 conferidos. [Verificação e hashes](APK_028_CHECKS.txt).

O S22 não apareceu na lista USB nas verificações desta correção. **Instalação0.1.28 e conferência física de área útil/sobreposição pendentes.** A última instalação comprovada continua sendo0.1.27; não foi desinstalada nem teve dados limpos. Não afirmar que a0.1.28 foi validada no aparelho.

Teste físico mais útil: comparar o enquadramento com a mesma carta e distância, abrir/recolher o menu e conferir que a carta continua inteira no guia. Em seguida capturar três cartas, usar+1duas vezes e desfazer uma, alternar Rooms e voltar ao retrato. Exportar diagnóstico após um lote conhecido. Limites anteriores preservados: Lightning Bolt JP/ZHS foi reconhecido no replay0.1.27; Cindervines JP/ZHS/ZHT não resolveu por título. Esta versão não acrescenta nova promessa de OCR nem taxa de acerto.

Publicação privada concluída e conferida na interface: [v0.1.28](http://192.168.15.4:3000/skity/card-scan/releases/tag/v0.1.28), código/tag `42b3ec0fbc61f2856a188f1cf9255f7125e6252b`. Página marcada Privado e Pré-lançamento, com APKs normal e diagnóstico (38MiB cada), hashes198bytes e fontes automáticas ZIP/TAR sem chave. Main e tag enviadas sem force push. Instalação e prova física continuam pendentes por ausência do S22 no USB.
