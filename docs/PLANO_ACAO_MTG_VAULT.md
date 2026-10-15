# Plano de ação do MTG Vault — velocidade e correção das leituras

Data: 14/10/2026, horário de São Paulo. Base de trabalho: aplicativo local 0.1.14+15, não o ZIP antigo 0.1.9. Trabalho individual, sem subagentes. Plano solicitado pelo usuário; este documento organiza a próxima implementação, não declara novas funcionalidades entregues.

## Resultado que vamos perseguir

Aumentar cartas com **impressão correta e revisão concluída por minuto**, permitindo descobrir e corrigir qualquer pendência. Reconhecer o nome rapidamente é um marco intermediário; edição, variante, acabamento, persistência e salvamento precisam estar corretos. Beep, contador e imagem de preview não são prova de acerto.

Proposta de arquitetura: preparar metadados e referências no notebook ou servidor; consultar um índice visual compacto no celular; usar OCR dirigido para confirmar título/rodapé e distinguir impressões; recorrer ao caminho completo e à rede quando necessário. Uma correspondência visual identifica candidatos, não confirma sozinha variantes com a mesma arte.

## Base medida, hipóteses e metas

**Medido no S22 com 0.1.14:** perfil Equilibrado, modo à mão; 28 tentativas registradas, 19 leituras guardadas. OCR total mediana 4,612 s; rodapé extra 3,719 s nas 22 ocorrências; preparo inicial 0,763 s; primeira chamada OCR nativa 0,172 s; resolução de candidatos 12,314 ms de mediana e 2,046 s de p95. Esses tempos têm amostras diferentes e não devem ser somados como uma carta representativa. Rodapé extra combina preparo, arquivo e OCR adicional; ainda não sabemos quanto cada parte custa.

Primeira captura até última tentativa: 182,307 s. Até última edição persistida na revisão: 293,469 s; duas pendências impediram o commit. Os 3 minutos informados correspondem aproximadamente ao escaneamento, não à produtividade final. A execução 0.1.12 foi estimada em mais de 5 minutos, sem cronômetro; caches, condições e referências não foram controlados. Não publicar percentual causal de ganho nem 95% de acerto.

**Hipóteses a testar:** redecodificação, normalização e ampliação cúbica do rodapé podem explicar parte do custo; títulos/rodapés mal lidos provocam consultas ou retries; falta de informação na revisão aumenta tempo humano. Não foi demonstrado vazamento nem limite de 16 cartas. O aparelho chegou a 42,4 °C no sensor de bateria e thermal status 3; isso precisa ser controlado nos retestes, sem atribuir automaticamente a causa à memória ou ao OCR.

**Metas iniciais, propostas:** reduzir em pelo menos 30% a mediana e o p95 do trecho caro de rodapé em A/B equivalente, mantendo leitura correta de set/número; aumentar produtividade final do lote de referência; nenhuma nova impressão errada confirmada automaticamente no conjunto de regressão. São metas de engenharia a validar, não ganho prometido. O motor visual só entra por padrão se aumentar produtividade incluindo revisão e preservar precisão/recall de candidatos e rejeição de desconhecidas.

## Entregas e sequência

Esforços abaixo são estimativas de trabalho; acesso ao aparelho e referências físicas afetam a duração. Não há agendamento de execução em segundo plano.

| Ordem | Trabalho | Esforço estimado | Saída / condição de avanço |
|---|---|---|---|
| 0 | Preservar base e fechar referências | 1–2 h | Snapshot 014, checklist de dados/assinatura e conjunto de casos; medições confiáveis |
| 1 | Pendências, preview e regras de impressão | 0,5–1,5 dia | UI identifica cada bloqueio; inglês e impressão única com prova; regressões aprovadas |
| 2 | Separar e otimizar OCR do rodapé | 1–2 dias | A/B com fallback e flags; primeiro APK de correções após ordens 1–2 |
| 3 | Catálogo local compacto e preparação de pacotes | 0,5–1,5 dia | Cobertura declarada, índices, atualização atômica e orçamento medido |
| 4 | Busca visual local antes do OCR | 2–4 dias | Piloto com candidatos, desconhecidas e variantes; APK experimental separado |
| 5 | Distribuição da base preparada | 0,5–1 dia | Pacotes versionados; servidor opcional, consulta local sem upload por carta |
| 6 | Validação física e consolidação | 0,5–1 dia + operação do lote | Caminho vencedor comprovado; APK normal/diagnóstico, fontes e checkpoint |

Ordens 1–2 geram a primeira entrega útil sem depender de completar todo o motor visual. Ordem 3 pode preparar dados para o piloto durante a mesma sequência de trabalho; não adiar correção de pendências para esperar servidor. Experimento de vídeo fica condicionado a medições posteriores: foto hoje é aproximadamente 0,52 s, enquanto o rodapé é maior. Não mudar captura e OCR simultaneamente na mesma comparação.

### 0. Preservação, referência e medição

- Salvar checkpoint e snapshot do código atual antes de editar, testar em lote, importar base ou compilar. Preservar applicationId, chave/certificado, coleções e rascunhos. `sources/` continua somente leitura; nada de substituir pela retomada antiga.
- Conservar os APKs 014 normal/diagnóstico e evidências 012/014 como referências. Manter ferramentas Flutter 3.44.9, Dart 3.12.2, JDK 17 e Android SDK 36; usar os caminhos Linux reais já configurados.
- Separar no rastreamento: preparo do rodapé, escrita temporária, segundo OCR, parsing e resolução. Logs limitados, sem fotos/texto OCR completo ou fila crescente; cobrir timeout, cancelamento e repetição sem omitir falhas.
- Coletor deve indicar perda de USB/coleta e preservar timestamps. Validar reconexão e início efetivo de eventos; não tratar recuperação parcial como coleta contínua. Incluir perfil, modo e versão da base visual nas medições.
- Montar uma referência das 20 cartas com título físico, set, número, variante, acabamento e resultado esperado. Conferir principalmente os casos problemáticos; guardar fotos de referência para testes de legibilidade. Não usar a sugestão do scanner como referência verdadeira.

### 1. Correção de fluxo e toda a lista de pendências

**1A — pendências acionáveis.** Centralizar os motivos no domínio da leitura, derivados da mesma regra que bloqueia salvar. Lista/contador/botão devem concordar. Mostrar posição da leitura, nome ou “Carta não identificada”, miniatura/foto e todos os motivos aplicáveis. Uma carta com dois motivos conta como uma carta pendente. Oferecer “Ver pendências”, filtro “Somente pendentes” e navegação direta à correção. Após alteração persistida, atualizar estado; após falha, manter motivo e leitura recuperáveis.

Motivos incluem: falta de identificação, impressão não escolhida, impressão inferida, verificação de reimpressão pendente e acabamento incompatível. Não desbloquear ambiguidades apenas para permitir salvar. No caso real de Subterranean Schooner/plci 80s e Waterbender Ascension/ptla 79s, a impressão escolhida aceita apenas foil. A UI deve mostrar o conflito e permitir corrigir impressão ou acabamento conforme a carta física; não alterar para foil silenciosamente.

**1B — inglês por pressuposto.** Novas leituras e consultas de impressão assumem `en`; remover a escolha automática de idioma por OCR. Preservar idiomas existentes no banco. Tokens de rodapé não devem virar falsos códigos de set ao retirar o detector de idioma. O título lido continua sendo texto de evidência: os scans trouxeram nomes em português, então prever aliases catalogados que levem à identidade correta e às impressões inglesas, sem detectar idioma ou inventar tradução. Se não houver correspondência comprovada, manter pendência. Essa preferência não deve converter em massa coleções antigas.

**1C — impressão única comprovada.** Quando a identidade estiver confirmada e existir uma única impressão física em inglês em uma consulta/catálogo completos, usar essa impressão como padrão sem escolha redundante. A prova de unicidade precisa declarar universo, completude e versão; resultados locais parciais, páginas truncadas, cache incompleto/vencido e fuzzy isolado não bastam. Um número corrigido ou título aproximado errado não cria certeza. A regra deve coexistir explicitamente com `inferred`/`needsPrintCheck`, evitando uma exceção global que confirme todas as sugestões. Acabamento continua separado.

**1D — preview honesto.** Quando há várias impressões e falta evidência, mostrar foto capturada e “Edição não identificada”; sugestões podem ser exibidas com esse rótulo. Não apresentar full art/alternativa qualquer como impressão resolvida nem escolher padrão por preço/popularidade. Manter possibilidade de escolher corretamente após revisão.

**1E — erros e cartas ignoradas.** Reproduzir Gumdrop Poisoner duplicado, Attercop→Harried Artisan, variantes de The Master of Lake-town/Bilbo/The Eagles Are Coming, Most Decrepit Old Bird e Bolha Consumidora. Diferenciar título errado, nome parcial, faces, aliases, rodapé, base sem cobertura, gate, timeout e persistência. Reconhecer frente/faces quando o nome oficial contém `//`; revisar também `printed_name`/nomes alternativos quando aplicáveis. Foi conferido que o ID escolhido de Attercop é carta própria em hob/116; não presumir que toda divergência de nome é apenas alias.

Uma tentativa falha deve deixar indicação acionável de tentar de novo ou guardar foto para revisão, sem declarar leitura aceita. Guardar foto deve respeitar a política de duplicação/cancelamento; não enfileirar automaticamente cada retry vazio ou cada quadro da câmera. `+1` só representa cópia solicitada pelo usuário, sem confirmar inferências. Carta repetida física após guia vazio e duplicação indevida são casos separados.

### 2. Ganho imediato no rodapé

- Instrumentar antes de escolher algoritmo; estabelecer microbenchmark com imagens do tamanho real observado (632×883) e fotos de referência, mais casos antigos/reflexo/layout alternativo.
- Investigar reaproveitar decodificação/recorte e reduzir conversões JPEG→imagem→JPEG. Se houver worker persistente, limitar imagem ativa a uma tentativa, com ID, liberação em todos os caminhos e rejeição de respostas antigas; não introduzir retenção crescente.
- Comparar ampliação atual com alternativas menos caras, normalização e escala adaptativa. Avaliar resolução suficiente para números/símbolos, respeitando coordenadas das caixas OCR. CPU menor em imagem sintética não comprova legibilidade no telefone.
- Acionar passagem extra só quando necessária à decisão: rodapé já confiável pode dispensá-la; impressão única só quando comprovada; variantes com arte igual e evidência faltante continuam exigindo leitura/revisão.
- Manter caminho antigo como fallback e opção de compilação para A/B. Preservar OCR serial, deadlines, controles, tela acordada, cancelamento, pausa/skip/reset e exclusão de arquivos temporários.
- Comparar uma mudança por vez em modo Equilibrado. Não eliminar a leitura de set/número para aparentar mais velocidade. Rodapé que continua ilegível vira pendência informativa.

### 3. Catálogo local e pacote de referências

Preparar inicialmente no notebook, usando dados oficiais em lote e filtros de impressão física/inglês. Extrair só campos necessários: print ID, Oracle ID, aliases/faces, set/número, variante, arte, acabamentos, datas e disponibilidade. IDs de impressão distintos continuam distintos, mesmo com arte igual. Índices para nome/alias, set+número e arte→impressões; carga/busca com orçamento e leitura sob demanda, evitando JSON completo de todo catálogo durante a câmera.

Pacote deve declarar cobertura, formato, versão, data, contagem e integridade. Importar em staging, validar e substituir atomicamente; cancelamento/arquivo ruim/espaço insuficiente preservam base anterior. Completude por edição não é completude de todas as impressões de uma carta. Registro de catálogo não substitui automaticamente preços atualizados.

Orçamento inicial proposto: **até 500 MB para o conjunto novo de índice/modelo/metadados/miniaturas**, começando com lote menor. O cache existente de imagens de 256 MiB deve ser contado dentro do orçamento total, não somado sem controle. Medir tamanho real e memória de execução; aproximadamente 23,9 GB livres foram verificados no S22, mas espaço precisa ser revisto antes de baixar. Aritmética com miniaturas de 20 KB é ilustrativa, não média medida.

### 4. Busca visual antes de OCR

O piloto atual de até 200 referências roda depois do OCR e usa uma assinatura RGB simples; ele não é o novo motor nem prova escala/precisão. Construir interface de motor para trocar descritor/índice sem reescrever scanner ou regras de impressão.

Fluxo proposto:

```mermaid
flowchart TD
  A[Captura válida] --> B[Recorte e consulta visual local]
  B --> C[Candidatos com cobertura e confiança]
  C --> D[Confirmação de identidade e impressão]
  D --> E[Leitura dirigida de título ou rodapé quando necessária]
  C --> F[Sem candidato confiável: OCR completo e busca]
  E --> G[Leitura guardada e revisão necessária indicada]
  F --> G
  G --> H[Salvar só após resolver os bloqueios]
```

Descritores calculados previamente no notebook/servidor; referências binárias e metadados locais. Modelos/descritores candidatos serão comparados por recall, custo de inferência, tamanho e robustez a sleeve/reflexo/perspectiva. Não escolher modelo grande ou GPU por expectativa abstrata. Usar shortlist limitada e limiar calibrado em cartas fora da base, nunca escolher obrigatoriamente o vizinho mais próximo.

Agrupar arte comum para busca, mas devolver todos os print IDs plausíveis. Normal, full art, alternativa e reimpressão não são fundidas. Usar OCR/revisão quando evidência não discrimina. Falta de título pode ser recuperada pela aparência somente com identidade/print confiáveis ou com candidatos claramente pendentes. Uma referência visual isolada não comprova impressão única no universo.

Rodar numa sequência reversível: modo de avaliação que registra candidatos sem afetar decisão; experimento opt-in; só depois considerar padrão. Sem filas velhas de quadros: uma tentativa ativa; processamento cancelável/invalidável. Teste de quadro de vídeo será módulo posterior se captura passar a ser custo relevante, mantendo foto de fallback.

### 5. Servidor e atualização

Servidor/notebook faz preparação pesada, compactação, integridade e versionamento. Celular baixa pacotes quando necessário e reconhece localmente; não precisa subir cada foto. Miniaturas ficam sob cache limitado e carregamento sob demanda. Servidor de reconhecimento remoto só será considerado se local não atingir cobertura/desempenho e houver dados comparativos. Hospedar imagens sem mudar o motor não remove o custo de OCR.

Não contratar serviço, publicar endpoint ou iniciar arquitetura de reconhecimento remoto com custo/credenciais sem decisão material do usuário. Preparar arquivos e ferramentas locais é trabalho independente autorizado. Pacotes de distribuição podem ser entregues como artefatos antes de existir hosting.

### 6. Validação e entrega

**Automática:** regressões de domínio/UI/SQLite para pendências, IDs/variantes/idiomas, faces/aliases, unicidade parcial/completa, acabamentos e falha de persistência; câmera/OCR/API lentos, duplicados intencionais/involuntários, cancelamento/reset/reabertura e tela acordada. Coletor deve provar perda/reconexão. Análise estática e testes relevantes; repetir suíte completa apenas quando mudanças/falhas justificarem.

**Física:** começar com as mesmas 20 apresentações com referência conhecida; alternar ordem A/B, temperatura/bateria/luz/distância/rede/base semelhantes. Separar primeira leitura, cache frio e aquecido. Repetir primeiro sem índice visual e depois com índice; não misturar experimentos. Medir escaneamento até revisão e salvamento, incluindo erros, retries, pendências e duplicações. Coletar mediana/p95 com número de amostras e ausentes; rejeições/fracassos não desaparecem do denominador.

Depois dos ganhos iniciais, validar sessão maior sem resets; objetivo final de 100+ apresentações, com início/meio/fim, memória/filas/thermal e precisão. Os testes de 20 são triagem. Lote maior requer disponibilidade do usuário, não é exigido agora na versão lenta. Contar cartas finalmente corretas, não beep/rascunhos. Confirmar que ganhos não vieram de descartar variantes ou de deixar trabalho invisível para revisão.

**Entrega incremental:** candidato de correções (ordens 1–2), piloto visual (ordens 3–4), consolidado (ordens 5–6). A numeração será incrementada a partir de 0.1.14; nenhuma nova versão é declarada pronta por este plano. Cada entrega inclui APK ARM64 normal/diagnóstico quando pertinente, fontes, hashes, relatório, checkpoint e proteção da chave/applicationId. Validar assinatura, versão, arquitetura, plugins nativos e atualização sobre a instalação existente sem limpar dados.

**Reversão:** guardar base/diff antes da mudança. Desativar recurso experimental ou recompilar caminho anterior com versionCode superior; não depender de downgrade forçado nem reinstalação que apague dados. Bases de referência ficam separadas do banco de coleção; se migração for inevitável, documentar e provar compatibilidade antes do build. Não sobrescrever a coleção por backup antigo para reverter algoritmo.

## Matriz de cobertura do TODO

| Solicitação / caso | Trabalho responsável | Aceitação |
|---|---|---|
| Assumir inglês, sem detectar idioma | 1B, 3 | Novas leituras/en; tokens não alteram set; dados antigos intactos |
| Impressão única vira padrão | 1C | Identidade confirmada e unicidade completa/fresca; parcial não confirma |
| Preview não mostra variante arbitrária como certa | 1D | Pendência visível; sugestão separada da impressão resolvida |
| Mostrar quais pendentes e por quê | 1A | Lista/contador/bloqueio consistentes; ação por motivo |
| Duas promoções só foil impedem salvar | 1A | Identificar conflito; corrigir conforme carta física, sem foil automático |
| Gumdrop Poisoner duplicado | 1E | Uma gravação por apresentação aceita; cópia intencional preservada |
| Attercop identificado como outra carta | 1E, 4 | Identidade correta ou pendência; não certificar nome aproximado errado |
| Master/Bilbo/Eagles com variante errada | 1C–1E, 4 | Mesmo nome/arte não confirma print; evidência ou escolha correta |
| Most Decrepit Old Bird ignorado | 1E, 4 | Faces/título parcial e recuperação/revisão explícitas |
| Bolha Consumidora não identificada | 1E, 2, 4 | Caso de referência fotografado; sucesso correto ou pendência acionável |
| Rodapé caro e imagens locais | 2–5 | Ganho medido com precisão; armazenamento/RAM controlados |

## Próximas dependências externas

A implementação de domínio/UI, rastreamento e benchmarks pode avançar com os dados existentes. Para validar legibilidade e a Bolha, falta foto frontal nítida com título/rodapé e referência da impressão física. Para medir ganhos, falta repetir o lote conhecido após cada candidato. Confirmar acabamento/impressão das duas pendentes para encerrar a referência de revisão. Credenciais/hosting ou mudança material de custo serão solicitados somente quando houver proposta concreta.

Não solicitar nova aprovação genérica para correções e experimentos locais já autorizados. O usuário pediu ser chamado apenas para ação externa ou decisão; manter checkpoints e apontar fatos, hipóteses e metas. Preservar a sessão atual e chamar o usuário para as dependências acima quando elas forem necessárias à validação.

## Evidências e arquivos de implementação

Fatos do S22: `medicoes_s22/s22_012_20_20261014T211413Z` e `medicoes_s22/s22_014_diag_20_20261014T214932Z`; TODO completo em `TODO_MTG_VAULT.md`. API pública dos dois acabamentos está arquivada no segundo diretório. IDs de Attercop/hob116 e Most Decrepit Old Bird//Speak Secrets/hob49 escolhidos na revisão foram consultados e arquivados em `planejamento_proxima_versao`; referência de nome não substitui comprovação da variante física.

Pontos de trabalho: `lib/domain/scan_draft.dart`; `lib/domain/card_print.dart`; `lib/features/scanner/session_review_screen.dart`; `lib/features/scanner/scanner_screen.dart`; `lib/recognition/evidence.dart`, `print_resolver.dart`, `ocr_service.dart`, `ocr_preprocessing.dart`, `scan_telemetry.dart`, `visual_experiment.dart`; `lib/data/edition_library.dart`, `scryfall_client.dart`, `official_images.dart`; ferramentas de coleta/exportação e testes existentes. A assinatura e o banco são protegidos em todas as etapas.

## Execução da primeira entrega —0.1.15

Ordens1–2implementadas:pendências/preview/EN/unicidade/faces/rodapé. Coletorresiliente e145testesapp+7toolsaprovados; APKnormal/diagnóstico efontesvalidados. Benchmarkprepnotebook~71,5%menorcommesmoJPEG;S22/precisão físicapendente. Ordens3–6continuamabertas; não afirmar conclusão do projeto inteiro.

## Ajuste após teste0.1.15 —15/10/2026
Usuário reforçou preferência por básica e impressão única. Correção0.1.16 descrita emENTREGA_016.md, comorigemassumidavisível e açãoexplícitapara pendentes antigos. Rigoroso eacabamento mantidos; catálogo/visual continuamabertos. Resultados0.1.15 emRESULTADO_TESTE_015.md; Delver<1min comDownignorada, precisão/ediçõesnãoconfirmadas.

## Prioridade após feedback0.1.16 —15/10/2026
Usuário relata demora entre cartas da mesma cor. Investigar detector de troca por estrutura/entrada antes de baixar limiares. Próxima sequência:troca→processamento/câmera emmemória→catálogoíndicevisual→OCRdirigido→validaçãodeimpressões. Fatos,hipóteses ecritérios emPROXIMOS_GANHOS_APOS_016.md. Snapshot016mostra20guardadas/prontas,masnãohá conferênciafísica oucommitconfirmados. Este ajuste édocumental, semnovaversão/APK.
