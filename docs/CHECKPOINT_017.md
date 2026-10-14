# 0.1.7 — ajustes do Scanner Rápido

Solicitação: escolher impressão provável sem exigir edição na revisão, priorizar versão comum/mais barata quando indistinguível, beep no volume de mídia, PRÓXIMO verde e investigar dificuldade após sexta carta.

Implementado:
- Recognition.suggestedPrint: evidência primeiro; candidatos até 0,051 abaixo do melhor, mesma identidade Oracle/nome; tratamento comum antes de especial; preços positivos na mesma moeda como desempate. Ausência de preço não vira zero. Evidência de collector (+0,12) ou set (+0,17) não é anulada por preço. Identidade ambígua permanece editável/pendente.
- Scanner grava sugestão no rascunho. A coleção de destino continua sendo escolhida ao confirmar o lote. Foil desmarcado por padrão; correção de edição permanece disponível.
- Antirrepetição usa identidade da carta escolhida, não união dos candidatos alternativos.
- Falha temporária de captura/OCR/API/gravação mantém automático e espera 2s. Sem gravação, sem beep. Watchdog reabre stream sem frames por 4s; duas tentativas até receber novos frames válidos.
- PRÓXIMO verde e negrito abaixo do guia após gravar/retomar câmera. Guia encurtado 2% da tela para acomodar aviso em telas pequenas.
- Beep PCM AudioTrack com USAGE_MEDIA/CONTENT_TYPE_MUSIC; volumeControlStream MUSIC. CSV nativo preservado.

Validação: análise limpa e 54 testes aprovados (53 na suíte e fluxo de 20 cartas reexecutado após corrigir fixture). APK ARM64 0.1.7+8 (versionCode 2008) compilado. Assinatura e plugins nativos/ML Kit validados; mesma chave preservada. Ver APK_017_CHECKS.txt. Sem teste físico nesta sessão. Não se afirma causa única do problema relatado na sexta carta; teste simula erro de OCR nessa posição e stream interrompido.
