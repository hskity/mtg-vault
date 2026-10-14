# 0.1.8 — validação e entrega

Pedido: aproveitar guia anexado sobre identificação e adicionar reset da sessão.
- Botão Resetar sessão no topo do scanner; confirmação; exclusão SQLite única somente scan_drafts; zera contador/gate/feedback após sucesso. Cancelamento/falha preservam leituras.
- OCR mantém primeira leitura; se collector/set ausentes ou collector corrigido, tenta uma única leitura adicional do rodapé (25% inferiores), cinza/normalização de contraste/2x limitado a 2048px. Coordenadas voltam ao espaço da foto; conflitos entre leituras não são escondidos. Preparação pesada fora da UI.
- Correções O/Q→0, I/L/|→1, S→5, B→8 só em campos contextuais de collector com ao menos um dígito. Sufixos já válidos preservados; nomes/set não são reescritos. Evidência corrigida não recebe confiança exata.
- Nenhuma integração GPT, YOLO, CLAHE, retificação de perspectiva ou detecção de falsificação implementada. Documento consultado como referência, sem adotar promessas de acurácia.
- Testes novos: reset persistente sem afetar coleção, cancelamento/falha/sucesso e nova leitura após reset; correções e pré-processamento.

Análise limpa. 63 testes passaram: 59 na suíte e 4 de integração OCR com canal ML Kit simulado. APK ARM64 0.1.8+9 (versionCode 2009) compilado; assinatura válida e mesma chave preservada; plugins nativos e construtores ML Kit verificados no DEX. Não foi realizado teste físico no S22. Chave Android preservada; pacote br.com.henrique.mtg_vault.
