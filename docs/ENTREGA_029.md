# MTG Vault 0.1.29 — Reconhecer, guardar, seguir

## O que mudou no uso

Os prints fornecidos orientaram a leitura contínua e a hierarquia da tela. A câmera permanece dominante; um cartão fixo abaixo do guia apresenta miniatura, identidade em inglês, título lido quando corresponde a um alias oficial exato, edição/número com origem da sugestão e quantidade. O lote tem acesso separado pelo botão de lista no cabeçalho. Menu continua recolhível.

Após o OCR, uma identidade oficial não ambígua já aparece enquanto a edição é consultada. O cartão distingue **buscando edição**, **salvando** e leitura guardada. Só a persistência concluída aumenta a quantidade e permite copiar esse resultado. Durante um OCR ainda sem nova identidade, +1 continua copiando a última leitura salva. Desfazer permanece em um único espaço, sem fila de notificações. O beep/háptica não retém a próxima captura. O sucesso sonoro continua posterior ao salvamento.

Idioma, acabamento e edição/variante são acessíveis junto do resultado. Edições são revistas sob demanda; idioma/acabamento afetam somente a última leitura. Alterar idioma consulta a mesma edição/número nesse idioma e confere identidade, dados recentes e acabamento. Falha preserva o registro anterior; não há atualização parcial. O idioma automático de cadastro continua EN. **EN* cadastro** indica padrão, não idioma físico confirmado. Escolhas manuais e registros antigos têm origem distinta. O título Macular pode acompanhar a identidade Defile sem converter automaticamente a carta para PT nem afirmar que a impressão EN foi lida. O aviso **Conferir** permanece quando a impressão é assumida ou tem revisão pendente.

Os campos adicionais de título/origem do idioma são opcionais no corpo JSON já persistido; registros antigos continuam legíveis, sem conversão em massa. Coleções, rascunhos, applicationId e assinatura preservados.

## Comparação visual reproduzida

Mesmos dados de demonstração, referência pública oficial Macular/Defile, câmera simulada, fonte real e texto120%. **Não são capturas do S22 nem prova de reconhecimento dessa foto.** Os prints pessoais não foram copiados ao repositório. [Origem pública e hash](performance/029/visual_reference.json).

| 0.1.28 | 0.1.29 |
|---|---|
| ![Antes](screenshots/029/028_390_capture.png) | ![Depois](screenshots/029/029_390_capture.png) |

| Tela lógica | Preview 028→029 | Guia 028→029 (L×A) |
|---|---|---|
| 320×640 | 320×448 → 320×480 | 260,3×363,6 → 268,8×375,5 |
| 390×844 | 390×652 → 390×684 | 327,6×457,6 → 327,6×457,6 |

A linha permanente de qualidade passou para a margem superior do preview; ações de captura ficam na margem inferior, fora do guia. O cartão de resultado ocupa64pontos e seus controles48. Não foram alteradas a transformação de recorte, escala, foco ou amostragem para acomodar o menu. Expandir/recolher o menu mantém a geometria. Retrato e Rooms foram verificados em320e390pontos. [Tela menor](screenshots/029/029_320_capture.png) · [Cópia/desfazer](screenshots/029/029_390_copy.png) · [Idioma](screenshots/029/029_390_language.png).

## Evidência de desempenho

A percepção de maior velocidade dos concorrentes é o relato do usuário. O tempo0,23s mostrado em um dos prints é um caso isolado, sem as mesmas cartas, condições e origem de cronômetro; não é benchmark equivalente nem meta garantida do MTG Vault.

Reprocessamento dos logs físicos já recuperados da **0.1.26**, não da028/029:38tentativas completas no trecho retido, sendo17salvas,10duplicatas,10sem resultado e1cancelada. É só parte da sessão exportada de162tentativas. Para as17salvas:

| Medida registrada | n | p50 | p95 |
|---|---:|---:|---:|
| Pré-processamento |17|140ms|197ms|
| Chamadas nativas de OCR, incluindo canal/recortes |17|722ms|927ms|
| Consulta/resolução de candidatos |17|1176ms|2109ms|
| Persistência |17|6,9ms|34,8ms|
| Captura iniciada → candidatos disponíveis |17|2089ms|3120ms|
| Captura iniciada → leitura guardada |17|2098ms|3156ms|
| Captura iniciada → fim da tentativa |17|2233ms|3267ms|

p50 é mediana; p95 usa nearest rank. Não somar percentis nem fases sobrepostas. Esse trecho aponta a resolução como prioridade de investigação; não prova que o tempo seja todo rede, que haja vazamento de memória ou que todos os lotes tenham o mesmo gargalo. O quadro já estava disponível no fluxo de câmera: captura iniciada não é o instante físico de apresentar a carta. Os registros antigos não têm primeiro quadro de resultado nem cobertura completa de cada retentativa de foto. [Resumo agregado, sem cartas/logs brutos](performance/029/baseline_physical_summary.json).

A029 registra por tentativa aquisição/foto, preparo, chamadas OCR, preparação/consulta dos candidatos, cache, fila, intervalo da API, transporte, persistência, primeiro resultado solicitado, primeiro quadro do framework e quadro após salvar. Fases incompletas são sinalizadas; dados ausentes continuam ausentes. Quadro do framework não equivale a medição de pixels no display nem GPU. Exportação local mantém até200registros recentes e480KiB; não inclui fotos nem envio automático. Falhas, duplicatas e cancelamentos são resumidos separadamente das leituras úteis.

No ensaio controlado de interface, com OCR/API substituídos e espera deliberada na consulta e no salvamento, a identidade foi solicitada em4,4ms, apareceu no quadro em54,7ms e foi guardada em428,9ms. Isso demonstra a separação dos estados; **não mede latência do telefone ou velocidade do OCR**. Uma amostra não permite inferir cadência ou acurácia. [Caso controlado](performance/029/controlled_decisions.json).

O resolvedor passa a usar diretamente o Oracle ID quando o índice oficial identifica um nome sem ambiguidade e falta rodapé confiável. Replay do mesmo caso com catálogo simulado de uma impressão:028fez duas consultas lógicas (nome e Oracle),029uma (Oracle), mantendo sugestão e prova de unicidade. Não significa que todo scan reduza consultas pela metade; múltiplas impressões ou rodapé confiável podiam usar uma consulta. [Comparação executada](performance/029/query_comparison.json). Limite de requisições, cache vencido, provas de edição e revisão estrita preservados.

Miniaturas são decodificadas no tamanho de exibição. O contexto das métricas referencia somente o relógio, evitando reter a tela por uma consulta concluída. Sem promessa de ganho de memória no aparelho sem medição.

## Validação e entrega

289testes Flutter na suíte completa aprovados, dois opt-in ignorados, análise limpa. Após refinamentos de retenção e invalidação do quadro,16e20regressões focadas passaram. Dezenove testes Python aprovados. Quatro cenários visuais adicionais com fontes reais e um replay comparativo do resolvedor também passaram. Os testes verificam identidade antes de concluir consulta, quantidade somente depois de salvar, captura liberada com áudio pendente, idioma/acabamento atômicos, cópia/desfazer, OCR/Rooms e leitura de registros antigos. Código Kotlin/modelos nativos não foram alterados; não se repetiu benchmark físico de OCR nesta entrega.

APKs normal e diagnóstico ARM64:0.1.29/code2030,39.271.841bytes cada, assinatura original, plugins/construtores ML Kit, catálogo024 e integridade conferidos. [Hashes e verificações](APK_029_CHECKS.txt). [Release privada029](http://192.168.15.4:3000/skity/card-scan/releases/tag/v0.1.29) publicada e conferida na interface: tag/código `f754a1b836beba1f7d85fd137da3d2aa52b071b9`, APKs normal/diagnóstico (38MiB exibidos cada), hashes198bytes e fontes automáticas ZIP/TAR sem chave. Main e tag remotas conferidas. A página foi conferida por título, commit e anexos; o ambiente de navegador somente leitura impediu gravar sua captura em arquivo. As imagens de comparação do app estão salvas e versionadas.

S22 reconectado e autorizado em 29/10/2026: **0.1.29 diagnóstico/code2030 instalada às 08h14 BRT**, por atualização da027/code2028. SHA256 do APK recuperado da instalação confere com o artefato diagnóstico publicado (`b87b3440144c6f5b1bfb0a4fb56c702c7c74098511e587d23fd9c7885b336e17`). A data original da instalação permaneceu 07/10/2026 às 08h10; processo do app confirmado após abrir. Experiência de captura, precisão e comparação de lote físico continuam pendentes. Nenhuma desinstalação, limpeza de dados ou publicação em loja foi realizada. Limites CJK anteriores preservados: Lightning Bolt JP/ZHS foi identificado no replay027; Cindervines JP/ZHS/ZHT continuou com título corrompido. Esta entrega não declara esses casos corrigidos.

## Próximo teste físico

Antes de atualizar, usar um lote conhecido com ordem e identidade/impressão anotadas na versão instalada. Repetir o mesmo lote na029, com igual perfil, iluminação, suporte/distância e estado de cache/rede anotado. Separar uma primeira passagem fria de uma repetição aquecida. Conferir cartas e edição/acabamento na revisão; número de rascunhos não é taxa de acerto. Exportar diagnóstico em cada versão. Incluir Macular/PT, as cartas CJK conhecidas, uma Room, uma variante e duas cópias explícitas se disponíveis.

Comparar p50/p95 de primeiro resultado, quadro, salvar e retomada somente nos casos com amostras e métricas disponíveis em ambas as versões; os registros antigos não permitem reconstruir renderização. Não misturar falhas e duplicatas nas leituras úteis. Para tempo desde a apresentação física, usar vídeo/cronômetro com regra de início comum; o relógio interno parte de capture_start.

```bash
python3 tools/summarize_scan_performance.py diagnostico.json --label '029 lote conhecido, quente' --environment 'S22; modo/condições anotados'
```
