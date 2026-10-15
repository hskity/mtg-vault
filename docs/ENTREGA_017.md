# MTG Vault0.1.17+18 — validação do novo caminho de leitura

Pré-lançamento para comparar com0.1.16 no S22. Usuário autorizou implementar o plano completo. Assinatura, identificação do app, coleções, rascunhos, schema5 e escolhas manuais preservados. Sem subagentes.

## Mudanças e finalidade

- Troca de carta: estrutura da arte/título normalizada por luz, alinhada em pequenos deslocamentos, complementa o detector anterior de luminância. Mudança estrutural sustentada160ms permite nova tentativa com mínimo240ms; estabilidade/qualidade ainda são exigidas. Esses tempos são parâmetros de implementação, não latência física medida. Cor não é usada para decidir identidade. Duplicação pelo mesmo print continua bloqueada; duas cópias fisicamente iguais exigem retirada/entrada ou+1.
- Leitura automática: último quadroYUV de até400ms, recorte e conversãoRGB nativos, OCR sem JPEG/arquivo. Apenas um OCR ativo; câmera continua observando qualidade/troca. ThumbnailJPEG é produzida para revisão. Falha no caminho novo desativa-o na sessão e recorre à foto; texto vazio recorre à foto e nome não resolvido agenda foto na tentativa seguinte. Captura manual preserva foto.
- Catálogo:20identidades,59impressõesENpaper,70referências,195759bytes (~191KiB). Preparado com consultas completas porOracle e imagens públicas Scryfall. Inclui identidades observadas no teste; isso não confirma as20cartas físicas nem as edições. Não é a base inteira deMagic. Pacotes por edição podem ser preparados pela ferramenta.
- Índice visual: descritor512valores de arte/título;16valores para pré-seleção, refinamento de64referências, no máximo8prints sugeridos. Candidato visual precisa de OCR do título. A arte isolada não determina edição/variante. Plano de título dirigido seguido de carta inteira se discordar; rodapé quando necessário, dispensado para identidade com impressão única oficialmente completa e título de acordo.
- Resolução: identidade completa/fresca coberta pode usar catálogo local antes da rede nos modosRápido/Equilibrado. Impressão exata do rodapé vence básica assumida; Rigoroso mantém validação estrita. Aliases públicos/faces são separados de idioma: novas leituras continuamassumindoEN.
- Atualizações: arquivoJSON de até32MiB/10000prints/10000referências, SHA256, correspondência oficial deIDs/metadados/aliases e prova de cobertura, escrita temporária+rename; cancelamento/falha preservam base anterior e coleção. A confiança de completude expira após7dias da criação. Catálogo vencido ainda ajuda com candidatos; decisão de impressão volta ao caminho online. Um pacote ativo por vez; não há sincronização automática com servidor nesta versão.
- Distribuição: kitCasaOS comNginx oficial, conteúdo somente leitura, porta8088 vinculada aoIPLAN192.168.15.4.70imagens públicas+catálogo6782819bytes;ZIP6565804bytes. SHA256 de cada arquivo no manifesto. Não foi instalado no servidor; implantação/porta livre/HTTP precisam ser conferidos no host. Não requer modificar o Forgejo nem abrir portas no roteador.

## Validação emLinux e limites

AnáliseFlutter sem problemas;188testesFlutter,5testesnativosYUV e7testesdasferramentas passaram. Casos cobrem rotação/stride/recorte, foto alternativa, câmera ativa duranteOCR, persistir antes de beep, pausa, descartes, metadados adulterados, importação/cancelamento, completa/incompleta/vencida, aliases, variantes e offline para cobertura completa. Compilações normal/diagnóstico ARM64, versão e assinatura conferidas antes de anexar à Release.

Benchmark do notebook:70referências públicas ×3condições (original,brilho+18,deslocamento2px),210/210identidades corretas na primeira sugestão e no conjunto de8. Em9variações de3imagens fora da base,1recebeu sugestão visual. Isso é um limite observado do filtro; títuloOCR/consulta continua obrigatório e não aceita essa sugestão por si só. Medianaíndice0,254ms/p950,730ms no ensaio inicial; tabela ampliada artificialmente para10000referências mediana1,804ms/p954,867ms. Replicação de referências mede custo, não qualidade de um catálogo de10000cartas. Sem perspectiva severa, reflexo real, câmera/MLKit real ou aquecimento nesse benchmark. Não chamar210/210de acurácia física.

O pipeline é reversível nos ajustes: **Leitura contínua da câmera** e **Reconhecimento local** podem ser desligados independentemente. O piloto visual anterior continua identificado como piloto, sem promoção ao novo índice. Nenhum modelo treinado ou confirmação geométricaORB foi validado/incluído. A escolha do caminho definitivo depende de comparação física com as opções.

## Próxima ação externa

S22 ausente na última verificaçãoUSB. Reconectar/desbloquear/autorizar depuração para instalar sem desinstalar. Conferir captura em memória, OCR real, tela acordada e preservação dos dados antes de iniciar lote. Testar mesmas20cartas em ordem original, agrupadas por cor e embaralhadas; identidade/print/foil de referência precisam ser conferidos pelo usuário. Medir20até captura e20até revisão/salvamento; depois sessão100+semreset, memória/temperatura e omissões. Não ocultar falhas pelo total de rascunhos. Meta20emmenosde1min e detecção p95≤500ms ainda não comprovadas.

Para servidor: seguir [kit CasaOS](../deploy/references/README.md), copiar pasta e importarCompose. Catálogo inicial funciona embarcado mesmo sem esse serviço; hospedarJPEG não acelera o OCR sozinho. Escolher cobertura adicional após o reteste, usando resultados físicos para ampliar referências/calibrar limiares.

## Artefatos ARM64

Versão0.1.17,versionCode2018; ambos33474451bytes. CertificadoSHA256298b88ae2a5a8edf634ce19cffdf1656633ab60699ebae39f7261564d3642397, igual ao anterior. BibliotecasARM64, canal nativo, modeloLatin embarcado e catálogo conferidos nosAPKs.

| Arquivo | SHA256 |
|---|---|
| MTG_Vault_0.1.17_arm64.apk | ab0232c7bdf39fe275631864ae5b4b7d111a6ac5392d909b68d4c717209591a9 |
| MTG_Vault_0.1.17_diagnostico_arm64.apk | 0a52989a6703d5034d1db18980cb88fdb5bb9a07f82456ee0d617faae02ae108 |
| MTG_Referencias_CasaOS_017.zip | 715d20d108f8e94328da8ec180a14489dff1858a38db81af3404583cae2261ab |
| starter_017.json | 4c18e222d2993e8eee68c83ff8f8ac31f1130bf9c88384fbe6e7d67a16287a01 |

[Release0.1.17](http://192.168.15.4:3000/skity/card-scan/releases/tag/v0.1.17): APKnormal,diagnóstico,kitCasaOS,JSONeSHA256. Fontes automáticas da tag não incluem a chave. Telefone não atualizado nesta entrega porque estava ausente noUSB.
