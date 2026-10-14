# 0.1.13 — confirmação explícita de impressão inferida

Usuário aprovou a única tarefa proposta na auditoria: impedir confirmação de impressão inferida sem escolha individual e retirar preço/tratamento comum como decisão de empate. Pergunta sobre imagens locais/servidor será respondida como avaliação; não autoriza novo motor/servidor ou download de catálogo. Sem subagentes.

Base local0.1.12+13 preservada em base_012_antes_guard_013.zip. Raiz retomada/mtg_vault, sem Git; histórico em checkpoints/diffs/ZIPs. sources readonly. Preservar banco v5, chave, applicationId, OCR/câmera, tela acordada e modos.

Plano: sugerir somente máximo único por evidência; empate de printIDs fica sem edição escolhida, independente de preço/raridade. Centralizar elegibilidade para commit em ScanDraft.ready (acabamento válido, não inferred, sem needsPrintCheck). Distinguir acabamento válido da confirmação para manter +1 com flags pendentes. Revisão exige escolha explícita, consulta de reimpressão não limpa inferred. Corrigir textos/contagens para não equiparar sugestão a impressão validada. Testes de domínio/SQLite/revisão, cancelamento/duplicação/estado persistido; analyze; build0.1.13+14 ARM64, assinatura/plugins; fontes/checkpoint/relatório. Nenhuma promessa de ganho de velocidade nesta correção de precisão.

## Antes da suíte completa
24 testes específicos aprovados; análise limpa. Empates entre printIDs distintos agora retornam sem sugestão; guarda de commit centralizada em ready, finishValid separado para manter+1 com flags. Consulta de reimpressões não limpa inferred. Falha ao gravar escolha explícita restaura bloqueio; transação de lote bloqueado mantém coleção intacta após reabrir SQLite. Counters/textos distinguem leitura guardada de edição confirmada. Próximos:117testes completos previstos, buildARM64, validação assinatura/manifest/plugins/arquivos.

## Antes de build ARM64
Suíte completa:117testes aprovados; análise sem issues. Conferência de reimpressão não confirma inferência, falha de gravação bloqueia, recuperação SQLite e atomicidade verificados; +1/reset/pausa/saída/tela acordada passaram. Versão0.1.13+14. Compilar ARM64 e verificar cert/plugin/manifest/hash; fontes e APK de atualização pendentes. Nota sobre imagens local/servidor criada como avaliação, sem mudar cache ou adotar arquitetura nova.

## Entrega concluída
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

Artefatos em retomada/entrega_0.1.13: APK, fontes, evidências, relatório e avaliação de imagens. Atualizar sem desinstalar. Não avançar para alteração de motor/servidor/catálogo sem nova autorização. Sem subagentes.
