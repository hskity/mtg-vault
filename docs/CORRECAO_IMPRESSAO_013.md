# MTG Vault 0.1.13 — confirmação de impressão inferida

Tarefa aprovada após a auditoria independente: impedir que preço/preferência por tratamento comum decida impressão empatada e exigir escolha explícita antes de salvar impressão inferida na coleção.

## Comportamento
Impressões com evidência equivalente e IDs distintos ficam sem edição sugerida, independentemente de preço, raridade, acabamento ou ordem da resposta. Evidência mais forte continua prevalecendo. Candidatos não são descartados.

ScanDraft.ready só permite confirmação com edição selecionada, acabamento compatível, inferred=false e needs_print_check=false. A transação SQLite usa a mesma proteção por toCollection; não basta habilitar um botão por engano para salvar pendências. Campos existentes e schema v5 foram preservados. Leituras antigas já marcadas como inferidas ficam pendentes após atualizar. Coleções já confirmadas permanecem preservadas.

Em Revisar sessão, Escolher edição é a confirmação explícita que limpa inferred e needs_print_check após gravar a escolha. Alterar Foil/idioma/condição não confirma edição. Consultar reimpressões e receber lista vazia não limpa inferred. Se a gravação da escolha falha, a interface restaura o estado pendente.

+1 cópia igual continua copiando leituras com sugestão e acabamento compatível, preservando suas pendências. O novo finishValid separa a possibilidade de copiar da elegibilidade para confirmação. Resultado atrasado após pausa/reset/saída continua protegido pelos tokens existentes.

Contadores e mensagens agora falam em leituras guardadas e pendências, evitando chamar uma sugestão de impressão validada. Nenhuma mudança de câmera/OCR, perfil, limite de API, cache de imagens, tela acordada ou motor visual. Esta é uma correção de identificação/aceitação; não se promete ganho de velocidade.

## Validações
Testes de preço/empate/evidência forte, domínio, JSON/+1, lote SQLite bloqueado e recuperação após reabrir, escolha explícita, falha de gravação, verificação de reimpressões sem limpar inferência e acabamento válido. Suíte completa/build/checks finais registrados em APK_013_CHECKS.txt.

Na simulação de 120 tentativas, casos sem rodapé que antes tinham impressão escolhida por empate agora ficam sem edição selecionada:90 com sugestão,20 sem sugestão e 10 erros programados. Revisão simulada escolhe cada pendência explicitamente. Esses números são de fixtures, não acurácia física. Os benchmarks históricos da auditoria 0.1.12 continuam históricos e não devem ser comparados como velocidade do app atual.

## Entrega final

0.1.13+14, versionCode 2014, br.com.henrique.mtg_vault, ARM64 exclusivo, min24/target36.
117 testes completos aprovados; 24 testes específicos aprovados (incluídos na suíte); análise sem issues.
APK: 33167311 bytes; SHA256 f3bd13b5007dc2592033b2b0a2fdfcb75586ceefd4d3955bec8cdfe181fff28c.
Assinatura v2 válida, certificado SHA256 298b88ae2a5a8edf634ce19cffdf1656633ab60699ebae39f7261564d3642397; chave idêntica à base 0.1.12.
Schema SQLite v5 e pubspec.lock preservados. Sem migração de dados/alteração de coleção já confirmada.
Empate não é decidido por preço/tratamento; inferência exige escolha explícita antes de commit.
Falha de escolha gravada mantém bloqueio; lote bloqueado não salva parcialmente; reabertura SQLite preserva inferência.
+1 mantém flags, não confirma inferências. Reset/pausa/saída/duplicação/tela acordada passaram nos testes.
OCR/perfis/gates/cliente Scryfall/cache de imagens/ponte Android preservados byte a byte.
Plugins câmera/SQLite/OCR e registradores ML Kit presentes no DEX; canal screen_awake preservado.
Sem teste físico de câmera/latência/precisão no S22; dispositivos em devices_013.log.
Esta correção não comprova ganho de velocidade. Imagens local/servidor avaliadas em documento separado; arquitetura visual não modificada.
