# Medição física014: próxima ação externa

Antes de atualizar, medir a versão instalada e anotar sua versão. Linha de base planejada é013; não desinstalar, limpar dados ou tentar downgrade forçado para obtê-la. Se estiver outra versão, registrar e ajustar a comparação. APK014 normal e de diagnóstico têm mesma assinatura, applicationId e versão; atualizar entre eles preserva coleção. Confirmar backup/export e coleções de teste antes do lote. Instrumentar014 não torna013 instrumentado: comparar produtividade/vídeo entre as versões; decomposição MTG_TRACE só existe no014. Logs antigos MTG_SCAN/MTG_OCR/MTG_API podem complementar a base. Não comparar o custo de logging diferente como efeito exclusivo de arquitetura.

Ação externa: conectar S22 por USB a este notebook, habilitar depuração USB, autorizar o notebook na tela e disponibilizar100 apresentações com impressão conhecida. Sem acesso ao aparelho/lote esta etapa não pode ser validada. Manter o lote numerado e identificar set, collector_number, idioma/variante e ID de impressão Scryfall por inspeção. Nome sozinho ou uma resposta do scanner não define ground truth. Modelo ground_truth_100.csv tem100linhas vazias de impressão/draft: preencher, nunca usar como medição.

Usar o mesmo modo Equilibrado, câmera à mão, piloto visual desligado, edições locais e rede nas comparações. Manter fundo/luz/distância/bateria/temperatura comparáveis.100apresentações sem reset/reabertura periódica, alternar ordem entre retestes; medir primeira captura separadamente e início/meio/fim. Repetir cartas já vistas, incluir prints com arte igual, variantes/idiomas, reflexo, fora da base e cópias. Offline depois de preparar a mesma base; faltas de cobertura ficam pendentes. Os três perfis do app e modo Precisão são comparações separadas; não trocar perfil no meio do mesmo lote.

O operador começa cronômetro ao apresentar a primeira carta e só encerra ao revisar e salvar todo o lote; tempo humano/rede/falhas entra na produtividade. Filmar externamente para entrada física, beep audível e legibilidade/print correto. Gravação da tela acrescenta carga e não substitui a filmagem da carta. Todas as apresentações, tentativas extras, erros, cancelamentos, duplicações e correções devem ser anotadas. Pare o coletor depois da revisão. Não instalar o APK novo antes da medição inicial, se houver013 instalado e a comparação for viável.

## Coleta no notebook

Ativar retomada/toolchains/ativar_ambiente.sh e executar na raiz mtg_vault:

```bash
python3 tools/collect_scan_session.py --output /tmp/mtg-s22-lote01.jsonl
```

Se houver vários aparelhos, acrescentar --serial com o ID escolhido. Ctrl+C encerra. Não há instalação, mensagem externa, limpeza de logs ou alteração de dados nesse comando. O coletor salva eventos e a cada10capturas amostras Android meminfo/thermal; dados ausentes ficam indisponíveis, não zero. USB/leitura de logs podem afetar consumo; registrar carregamento e usar configuração equivalente entre repetições.

```bash
python3 tools/summarize_scan_trace.py /tmp/mtg-s22-lote01.jsonl --output-prefix /tmp/mtg-s22-lote01-resumo
```

Produz CSV por tentativa e JSON com mediana/p95, denominador e eventos ausentes; início/meio/fim em terços das tentativas de cada sessão/ciclo. Nenhum percentual de acerto é calculado sem ground truth. O número de tentativas pode exceder100 por retries. Vários perfis/sessões não devem ser tratados como lote único; filtrar --session se necessário. A impressão pronta no motor é sugestão verificável, nunca resultado de precisão medido.

Após conferir físicamente as100cartas, associar cada uma ao draft_id correspondente (pendente/perdida deixa draft_id vazio), registrar expected_print_id e duração total real. O mesmo draft_id não pode representar duas cartas físicas. +1 exige draft distinto para cada cópia. Rodar:

```bash
python3 tools/summarize_scan_trace.py /tmp/mtg-s22-lote01.jsonl --ground-truth docs/ground_truth_100.csv --duration-seconds 600 --output-prefix /tmp/mtg-s22-lote01-conferido
```

600 é exemplo, substituir pelo tempo efetivo de escaneamento mais revisão. Imprimir a identificação correta não basta se ainda exige revisão; só se conta impressão final pronta e coincidente com referência independente. Guardar arquivo da coleção exportada e conferência manual de perdas/duplicações. O exportador não interpreta fotos nem deduz ground truth. Reset/desinstalação/lacuna de coleta invalidam uma comparação contínua e precisam ser anotados.

Decisão: rede relevante→catálogo local compacto; foto/stop/start dominante→experimento com quadro e fallback; OCR dominante→regiões/resolução com rodapé preservado; revisão dominante→distinção de prints. Só consolidar depois de medição comparável com impressão correta e p95 incluindo perdas. Servidor/modelo/custo novo exige decisão material.

O coletor também preserva linhas MTG_SCAN/MTG_OCR/MTG_API/MTG_IMAGES existentes (sem extrair acerto delas), úteis para fila/cache/rede e versões anteriores. Linhas MTG_TRACE truncadas ou ilegíveis são contadas como trace_parse_error; o resumo declara esse número, sem inventar eventos perdidos. O recebimento no notebook tem relógio próprio e não substitui t_us do app nem vídeo externo. Uma linha antiga isolada não fornece marcos inexistentes no013.
