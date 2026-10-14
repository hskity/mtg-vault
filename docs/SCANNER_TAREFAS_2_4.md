# Scanner Rápido — versão 0.1.9 sobre a base 0.1.8

Esta cópia foi analisada, testada e compilada para ARM64. A validação física no Galaxy S22 e a comparação de tempo/acerto com 0.1.8 ainda dependem do aparelho. Versão do aplicativo: 0.1.9+10.

## Mudanças

- Pausar e pular ficam disponíveis durante OCR e consultas. Pular segura o automático até a cena mudar de forma sustentada; `Capturar` permite uma nova tentativa explícita. Sair, foco e lanterna continuam acessíveis.
- IDs de sessão, câmera e tentativa rejeitam resultados atrasados. Se uma gravação de pendência terminar depois de pausa, pulo ou reset, o fluxo tenta removê-la antes de qualquer feedback; caso a exclusão falhe, a pendência continua recuperável e não há beep de sucesso. Reset aguarda a tentativa em andamento antes de apagar pendências; cancelar ou falhar preserva as existentes.
- Um OCR por vez, com reconhecedor ML Kit reutilizado, cálculo de luminância da foto em paralelo ao OCR nativo, timeout de câmera (8 s), OCR (10 s) e resolução (25 s). Consultas repetidas reaproveitam um cache de memória de até 128 respostas, além do cache SQLite e da deduplicação por fila já existentes. Depois de três falhas na mesma cena, o automático aguarda mudança ou captura explícita; falhas temporárias não desligam o modo automático.
- O reconhecimento mantém candidatos de Scryfall ID diferentes, e preço/tratamento comum só desempata pontuações equivalentes. A revisão sinaliza impressão sugerida com pouca evidência. OCR tenta localizar título em layout alternativo quando não aparece no topo habitual. O filtro antecipado de duplicação usa nome, set e número, sem bloquear outra impressão só pelo nome.

## Validação no aparelho

Executar `flutter test` e `flutter analyze` antes da compilação. Em modo de diagnóstico, filtrar no log Android as linhas `MTG_SCAN`, `MTG_OCR` e `MTG_API`; elas informam captura, OCR, rodapé extra, consulta, gravação e tempo total. Usar as mesmas cartas e condições na versão 0.1.8 original e neste código, anotar mediana, percentil 90, impressão correta e cartas corretas por minuto incluindo revisão.

Testar: controles durante OCR e rede lentos; resposta tardia depois de pausa, pulo, reset e saída; carta parada sem duplicação; duas cópias idênticas após retirar a primeira; duas impressões da mesma carta em sequência; falhas temporárias; sleeves e reflexos. Para variantes que falharem, guardar fotos frontal e do rodapé e anotar set, número e Scryfall ID correto.

## Pendência proposta

Para uma carta não resolvida, oferecer depois `Guardar foto para revisão`, em uma fila separada de fotos pendentes, com ação de descartar ou pesquisar e vincular uma impressão. Essa foto não deve entrar na coleção nem contar como identificação até a revisão. A fila de fotos não foi implementada neste pacote.
