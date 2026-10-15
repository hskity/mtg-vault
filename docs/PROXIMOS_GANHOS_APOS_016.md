# Próximos ganhos após 0.1.16 — 15/10/2026

**Estado atual0.1.17:** implementação do detector estrutural, câmera/OCR em memória, catálogo compacto, índice visual e OCR dirigido concluída para validação. Pacote inicial20identidades/59impressões/70referências; importação verificada e kitCasaOS preparado. Validação física, expansão de cobertura e implantação do serviço no servidor permanecem abertas. Consulte [ENTREGA_017.md](ENTREGA_017.md). O texto abaixo preserva a sequência histórica; não usar estados anteriores como situação atual.


O usuário aprovou a melhora de velocidade e relatou demora para perceber a troca entre cartas da mesma cor. Solicita ideias para completar a identificação e acelerar. Este documento é investigação e plano; não declara outra versão implementada. Sem alterações no motor ou APK nesta revisão.

## Fatos e hipótese

Snapshot local da coleta 0.1.16:38 tentativas,20 leituras guardadas e20 prontas na captura,9 OCR vazios,5 sem candidato,3 rejeições de duplicação,1 cancelamento. Nenhum commit observado no snapshot; acerto das impressões físicas ainda não confirmado. Tentativas não equivalem a cartas físicas. Nove OCR vazios ocorreram antes da primeira leitura guardada; sem vídeo, não atribuir a ausência de carta, foco ou recorte.

Medianas: foto478ms(n38); preparo inicial522ms(n37); OCR nativo inicial129ms(n37); preparo adicional do rodapé491ms(n32); OCR nativo adicional80ms(n32); OCR total1183ms(n37); busca423ms(n28); persistência6ms(n20); captura até guardada2186ms(n20); captura até próxima elegível3799ms(n37). Amostras distintas: não somar medianas como uma carta típica nem subtrair para provar tempo exclusivamente perdido pelo gate. Próxima elegível inclui processamento, qualidade, controle, troca humana e agendamento; entrada física não é medida.

Código confirmado: amostra96 × 136 apenas luminância; handheldDifference calcula média de diferenças entre blocos4 × 4 do guia inteiro. shouldRead tem mínimo900 ms entre probes e, sem mudança suficiente, releitura após3 s. changedCard exige diferença>26 por320 ms; qualidade à mão exige estabilidade240 ms, amostrada a cada160 ms, com timer200 ms. A cor não é comparada diretamente. Molduras/brilho parecidos podem reduzir a diferença entre cartas; a dependência do fallback3 s é uma hipótese forte para o relato, não reprodução medida por par.

O scanner interrompe o stream para foto e não observa amostras enquanto busy. Parte da troca pode ocorrer durante processamento. O piloto visual existente tem limite200 referências e assinaturaRGB 12 × 8; é opcional e não constitui o motor escalável. A preparação de imagem e a captura custam mais que as chamadas nativas isoladas de OCR neste snapshot.

## Sequência recomendada

| Prioridade | Trabalho | Validação de saída |
|---|---|---|
| A | Detector de troca por estrutura da arte/título, normalizado para luz e pequenos deslocamentos; presença, movimento e nova estabilização | Troca A→B com mesma cor detectada; tremor/reflexo/A→A não cria nova leitura; cópia física igual exige evento de entrada ou ação +1 |
| B | Análise de quadros da câmera em memória e preparo nativo/por região; selecionar quadro nítido e manter caminho de foto | Comparar uma mudança por vez; cancelamento/rotação/recorte e texto pequeno corretos; uma análise ativa, somente quadro recente, sem fila antiga |
| C | Catálogo compacto local por pacotes e índice de referências visuais; identidade antes de OCR completo | Cobertura declarada e desconhecidas rejeitadas; recall de candidatos, tamanho, memória e aquecimento medidos; importação atômica |
| D | Combinar arte, título e, quando necessário, rodapé/símbolo/número para escolher impressão | Variantes com mesma arte continuam distintas; básica assumida visível; inglesa por pressuposto; acabamento separado |
| E | Teste completo das20 referências e depois sessão maior | Medir apresentação→resultado, escaneamento+revisão+salvamento, erros/omissões/duplicações e edições corretas; preservar denominador de falhas |

A pode ser entregue mantendo captura atual. B exige experimento isolado com fallback; não trocar câmera, OCR e reconhecimento simultaneamente. As estimativas históricas do plano são esforço, não prazo ou promessa de execução em segundo plano.

### A — perceber a troca

Comparar regiões de arte e título, reduzindo o peso da moldura comum. Usar descritor estrutural leve de bordas/gradientes ou hash normalizado e pequenas translações; comparar alternativas em amostras reais antes de escolher limiar. Detectar movimento/oclusão seguido de nova carta estável, com histerese. Cor serve como sinal auxiliar. Instrumentar motivo de aguardo, diferença estrutural, gate/qualidade, timestamps e evento de troca; limitar logs e não enviar fotos a servidor.

A identificação visual de duas cópias fisicamente idênticas precisa da trajetória/entrada ou de +1; mesmo padrão não demonstra se é outra unidade. A sequência é:aguardando→entrada/troca→estável→processando→guardada→aguardando próxima. Beep segue após persistência. Metainicial proposta:p95até 500 ms para detectar uma troca válida nos pares de teste, sem nova duplicação por tremor. Meta depende de medição com entrada física anotada, não do timestamp de luminância atual.

### B — processar menos dados

Testar imagem em memória, recorte dirigido de título/rodapé e reaproveitamento de buffers/transformações. Evitar JPEG/arquivo/redecodificação quando o caminho nativo puder receber a imagem da câmera. Preservar pixels suficientes para o texto, orientação, cancelamento e liberação de frames. Observar presença/troca de forma leve durante reconhecimento, sem executar OCR concorrente ou acumular capturas antigas. Foto permanece para baixa confiança/registro de revisão.

### C — reconhecer pela aparência localmente

Notebook/servidor prepara metadados, descritores e pacotes versionados; celular consulta localmente. Miniaturas carregadas sob demanda com cache limitado. O orçamento proposto total permanece500 MB, contando o cache256 MiB existente; medir pacote real antes de declarar tamanho. Começar com edições do lote e ampliar cobertura; não anunciar catálogo inteiro quando há apenas20 referências.

Comparar hashes/descritores locais e modelos compactos por custo, recall, reflexo e perspectiva. ORB pode ser um candidato de confirmação geométrica, não uma escolha já validada ou necessariamente o índice global. O piloto atual baseado emRGBnão deve ser promovido automaticamente ao novo motor. Servidor distribui/prepara; não há necessidade inicial de enviar cada foto para reconhecimento remoto.

### D — identificar tudo com a origem da decisão

Nome/identidade, edição, variante e acabamento são decisões distintas. Arte gera candidatos, título confirma identidade, detalhes discriminantes resolvem edição/variante quando disponíveis. Rodapé de alta resolução só quando muda a decisão. Quando o usuário aceita a básica por padrão, marcar assumida e permitir correção; essa preferência não vira acerto de edição medida. Acabamento pode exigir indicação do usuário conforme a carta física. Preços e tarefas de catálogo devem sair do caminho crítico da captura.

### E — referência e aceitação

Preparada planilha local referencia_20_para_conferir.csv com as20 leituras do teste016. Campos da impressão física/foil/conferência ficam vazios: a sugestão do scanner não é verdade de referência. Não usar logs pessoais ou esses rascunhos no Git. Validar as20 cartas em ordem original, agrupadas por cor e embaralhadas; incluir mesmo exemplar parado/tremendo, duas cópias iguais, variantes da mesma arte, reflexo e carta fora da base. Depois ampliar sessões semreset e verificar aquecimento/fila/memória.

Meta de produto proposta:20 apresentações emmenosde1min, incluindo pelo menos um teste separado até revisão/salvamento, com resultado físico conferido e nenhuma omissão escondida. É alvo de engenharia; o relato Delver<1min teveDown in the Valley ignorada e não comprova20/20 nem edições corretas.

## Fontes técnicas primárias consultadas

- [Android CameraX ImageAnalysis](https://developer.android.com/media/camera/camerax/analyze): análise de quadros, manter somente o mais recente e liberarImageProxy.
- [ML Kit Text Recognition Android](https://developers.google.com/ml-kit/vision/text-recognition/v2/android): entrada em memória, recortes/resolução com texto suficiente e controle de frames.
- [OpenCV ORB](https://docs.opencv.org/4.x/d1/d89/tutorial_py_orb.html): descritores estruturais e orientação; candidato a comparar, sem benchmark no MTGVault.
