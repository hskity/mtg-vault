# MTG Vault 0.1.19 — foco e fundo com pilhas

O usuário observou melhora com o catálogo018, mas dificuldade crescente quando cartas se acumulavam sob a carta atual; cobrir a câmera com a mão ajudava. O efeito pode envolver foco, troca visual ou ambos. O log018 não continha métricas para atribuir causalidade.

## Alterações
- No modo na mão, a diferença entre quadros ignora os12% periféricos do guia para avaliar estabilidade. O gatilho de troca por luminância usa a mesma margem. A comparação estrutural já usava arte/título centrais e foi preservada. A imagem completa continua no OCR/matching; isto não é detecção geométrica das bordas da carta.
- Recuperação de foco usa uma amostra central, luz válida, contraste mínimo e pouca variação por900ms. Solicita quando detalhe<7 ou cai abaixo45% da referência>=12. Esses limites são heurísticos, sem calibração óptica noS22.
- No máximo duas solicitações por episódio, intervalo mínimo4s, rearmamento após1s com detalhe suficiente. Sem solicitações em superfície uniforme, escuridão, brilho extremo ou movimento grande. Não há refoco a cada leitura.
- Comandos AF são serializados com captura e verificam ciclo devida entre chamadas. Após comando, captura automática espera450ms e estabilidade fresca; confirmação do comando não prova foco óptico. Toque manual permanece e ajusta exposição; recuperação automática não remede exposição.
- Diagnóstico local adiciona detalhe, contraste, luminância central, motivo do foco e estado de troca no máximo1vez/s, além de início/fim/falha de comando. Sem fotos/textoOCR nos eventos novos, sem upload.
- AppId, chave, coleções, SQLite, catálogos018 e regras de impressão/duplicatas preservados. Esta versão não inclui atualização automática do catálogo, discutida separadamente.

## Evidência coletada antes do ajuste
Histórico parcial recuperado viaUSB. 150tentativas com início disponível:55mantidas,68repetições rejeitadas,25semresultado,2canceladas. Há ainda um encerramento com carta mantida cujo início foi perdido pelo ringbuffer, total56eventosmantidos. Não significa150cartas físicas distintas,68erros de duplicação nem56acertos verificados.
Mediana captura→candidatos1335ms(n148),p953871ms; captura→carta mantida2434ms(n55),p955025ms. Não inclui todo o tempo humano/troca/revisão; não há groundtruth nem medição deAF/temperatura no trecho. Sem diagnóstico de vazamento ou limite16cartas.
Logs brutos ficam somente no notebook fora doGit. A validação física da019 e a comparação com pilhas controladas ainda estão pendentes.

## Validação e publicação
210 testes Flutter aprovados (7 novos de foco/bordas/ciclo de vida), um teste opt-in do corpus não executado nesta alteração. Analyze sem problemas; regressões de fluxo contínuo/foto, qualidade, duplicatas, sessões e catálogo incluídas. APKs ARM64 normal e diagnóstico validados com appId original, versão0.1.19/code2020 e certificado original. Diagnóstico instalado noS22 com install-r/Success; versão2020 confirmada semdesinstalar/limpardados. Base do código/tag:1d0aec790c8319b9a295c5adfd30dc92b6723d60. Main/tag enviados e conferidos no remoto. A instalação original permaneceu registrada em07/10/2026. A permanência de cada coleção e do catálogo deve ser confirmada no uso, não foi extraído o banco privado.

SHA256 normal: `482c98cf7ffed053ffd175e5e87876256644dd081e552313a9695f846c645ebc`. Diagnóstico: `b0a224206d6cbfff45b5412e75b70bb0f55878acb9b8d0569878a0f4902860fd`. Cada APK33606367bytes.

**Pendente: publicação da Release com anexos.** A verificação administrativa do navegador impediu acessarForgejo. Não houve contorno com API/SSHadministrativo. GitSSH de envio de código funcionou no fluxo autorizado. Arquivos locais e guiaPUBLICAR_NO_FORGEJO.txt preparados na entrega0.1.19. Não declarar Release publicada sem conferir página/anexos.

## Próximo teste físico
Comparar as mesmas cartas com superfície livre e com pilha, iluminação/distância constantes. Incluir cartas de mesma cor e repetições físicas intencionais. Observar intervalos e eventosAF, perdas e edições na revisão, sem inferir foco pela presença da mão. Não exigir100cartas antes dessa verificação curta.
