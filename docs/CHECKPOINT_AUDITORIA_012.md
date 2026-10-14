# Auditoria independente — 14/10/2026

Raiz real: retomada/mtg_vault; pubspec0.1.12+13, APK2013. CHECKPOINT_012 é a última entrega; CHECKPOINT_018 registra0.1.8, não versão0.1.18. Busca de pubspec em /home/skity encontrou somente essa raiz (excluídas ferramentas/caches). Git não está inicializado na raiz nem no espelho; histórico disponível em checkpoints, ZIPs0.1.9→0.1.12 e diffs. Não há commits ou status Git a relatar. Base e hashes arquivados antes dos testes.

Escopo: auditoria, medições Linux explicitamente simuladas, pesquisa em fontes primárias Delver e documentação técnica. Sem subagentes. Não refatorar, trocar motor, editar fontes synced, schema ou assinatura. Três perfis já existem; não criados neste pedido. Nenhuma decisão de adotar visual/híbrido sem medição. Próxima implementação somente após aprovação.

Achados preliminares: caminhos JPEG/arquivo/nativeOCR/consulta/persistência/retomada stream sequenciais; API impõe500ms entre inícios de requisição em cachemiss, inclusive clientes rápidos. Estabilidade240/800ms se soma a amostragem160ms e polling200ms com sobreposição parcial; cooldown900ms, idleprobe3s e backoff erro2s precisam distinguir. Beep representa draftguardado, não impressão validada. suggestedPrint usa tratamento/preço em empate; inferred não bloqueia commit global. Piloto visual200refs ocorre DEPOIS do OCR e não substitui busca de rede. Meta16 não consta no código; crescimento de drafts/candidatos esperado, vazamento/aquecimento não provados.

Pendentes: executar≥100tentativas controladas e probes estáticos/API atuais; confirmar aparelho; terminar mapa de funções/linhas, estratégia, escala, matriz de qualidade e roteiro S22.

## Auditoria concluída
30 testes selecionados aprovados;4probes isolados aprovados (3repetidos,1novo). Sessão120 atual Equilibrado vs schedulerantigo simulado: filas atuais3/0, antigas110/105; sem quebra no trecho16 ou degradação monotônica física demonstrada. Mediana/p95 dos trechos derivadas dos dados brutos em percentis_sessao_120.json. Ensaio100 adicional é legado, não fluxo completo0.1.12. Nenhum dispositivo conectado.

Probes confirmaram500ms de espaçamento API, hit esperando consulta fria, candidato mudando quando só o preço muda, inferred permitindo conversão para coleção sob confirmação global, e crescimento linear de JSON de candidatos. Medida de detector não é entrada física; não há métricas de acerto reais nem produtividade humana. Bulk metadata oficial consultada sem baixar catálogo. Não foram alterados lib/android/test/tools/pubspec/lock do app (hashes conferidos). Chave e schema preservados; não houve novo APK.

Entrega: AUDITORIA_MTG_VAULT_012.md, PROTOCOLO_S22.md, medicoes_s22_modelo.csv e EVIDENCIAS_AUDITORIA_012.zip. CSV está em branco, só índices de100apresentações. Próxima tarefa proposta, NÃO EXECUTADA: impedir impressão inferida sem escolha explícita e tirar preço/tratamento comum como decisão em empate. Aguardar aprovação; não refatorar motor/implementar novos modos/avançar autonomamente. Sem subagentes.
