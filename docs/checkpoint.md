# Checkpoint — 9A e9B concluídas

21 testes passaram, Flutter analyze limpo. APK ARM64 0.1.0 falhou no Galaxy S22: plugins nativos ausentes.
Correção 0.1.1: flutter pub get executado após scaffold Android, registros SQLite/câmera/OCR regenerados e verificação preventiva adicionada.
9C depende de Henrique instalar o APK e testar câmera/reconhecimento/duplicações.
Usuário autorizou9A,9B,9C conjuntamente; avisar quando precisar dele.
Não há controle remoto de celular nem webcam acessada.
Preços válidos somente LigaMagic BRL; integração possívelv2, não iniciada.
Código, logs, scaffold Android, pubspec.lock e chave de assinatura de desenvolvimento preservados.
Nunca afirmar precisão/latência testadas no celular antes do retorno da etapa9C.

APK 0.1.1 compilado; classes nativas no DEX conferidas; assinatura igual à versão anterior. Próximo retorno necessário: instalar atualização e confirmar abertura no Galaxy S22.

Retorno 9C: 0.1.1 chegou à leitura, mas ML Kit falhou. Stack trace remapeado até InputImage.fromFilePath -> LazyInstanceMap -> mlkit_vision_common.zzmj. usage.txt e DEX confirmaram construtores ML Kit removidos. 0.1.2 preserva construtores; aguarda build, verificação e reteste do usuário.

0.1.2 compilado e verificado: plugins e construtores públicos ML Kit presentes no DEX; assinatura igual. Próximo passo do usuário: atualizar e testar captura de carta no S22.

0.1.2 funcionou no S22. Usuário autorizou todos os ajustes 0.1.3: previews, orientação e estabilidade, foil checkbox. Implementados no código. Análise limpa e suíte completa de 28 testes aprovada. Build Android em andamento com JDK completo; validar plugins, construtores ML Kit e assinatura antes de entregar APK. Nenhum teste físico do novo indicador de estabilidade ainda.

0.1.3 final: 29 testes e análise limpa. APK gerado, plugins e construtores ML Kit conferidos no DEX, assinatura comparada à chave preservada. Entregar atualização sem desinstalar; próximo passo é reteste físico no S22. Todos os três ajustes autorizados concluídos.

## 0.1.4 — 2026-10-07
Usuário relatou que 0.1.3 nunca liberava captura segurando o celular. Novo padrão Na mão com comparação suavizada e tolerância maior; Alta precisão opcional preservada. Manual ignora os dois bloqueios de qualidade. Nenhuma alteração nas regras de impressão/auto-add/duplicação. Validação real no S22 pendente.
