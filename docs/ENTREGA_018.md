# MTG Vault0.1.18+19 — vários pacotes e atualização pelo servidor

Usuário autorizou ampliar a cobertura dos últimos dois anos e retirar o limite prático de um pacote ativo. O app recebe nova versão para suportar isso. ApplicationId, assinatura, esquemaSQLite5, coleções, rascunhos e escolhas manuais preservados; sem subagentes.

## Resultado

Catálogo composto consulta os pacotes instalados em conjunto. Identidade/nome têm índice direto; estrutura visual faz pré-seleção global e refinamento de até64referências. A imagem não confirma sozinha o nome/edição. Uma origem sem verificação não herda a prova de completude de outro pacote ao introduzir um alias. Regras de impressão básica/exata, inglês e acabamento da017 permanecem. O histórico completo decide unicidade antes de limitar a32sugestões por leitura; outras edições continuam acessíveis pela pesquisa. Isso evita replicar milhares de registros em cada rascunho de uma carta muito reimpressa.

A tela de reconhecimento permite informar o servidor e **Verificar e atualizar pelo servidor**. É ação explícita com scanner pausado. Download somente de objetos novos/alterados, sem transferirJPEGs para o aparelho e sem enviar fotos. O conjunto anterior permanece ativo até validar tudo; um ponteiro atômico aplica o novo conjunto. Integridade/assinatura, arquivos faltantes, transferência interrompida, cancelamento e versão regressiva não produzem base parcialmente instalada. A carga inicial e uma atualização são coordenadas; objetos órfãos são limpos.

Canal assinadoEd25519, chave pública embarcada noapp e privada fora doGit/servidor. Isso permite confiar nos metadados completos preparados do snapshot oficial sem repetir milhares de consultas de verificação no celular. O prazo de confiança expira; imagens continuam sugestões, mas o resolvedor usa a fonte oficial para impressão quando não tem completude válida. Importação manual017 e base embarcada preservadas. Sem mudança da chave de assinaturaAndroid.

Base preparada para12011impressõesENpaper de15/10/2024a15/10/2026 e12245imagens de referência. Metadados históricos para35604impressões de7168identidades: o recorte de imagens não é usado como prova de impressão única. ExcluídasSecretLair/SLX/SLC, impressõespromocionais, tokens, memorabilia/funny. Incluídas variantes regulares.11reversíveis têmOracleIDnasfaces; mesmoOracle nas duas faces é reconhecido, identidades distintas não são inventadas. Nomes compostos reconhecem seus títulos individuais, com ambiguidade porOracle protegida.

Pacotes são divididos por identidade para conservar a prova completa, não por páginas daAPI ou por edição incompleta. Proteçõesporarquivo32MiB/10000prints, eporconjunto128pacotes/120000prints/40000refs/32MiBcompactados/128MiBdescompactados. Esse orçamento não é um limite do Android; ainda precisa de medição física para ampliar com segurança. Ver [instalação/atualizações noCasaOS](../deploy/references/ATUALIZACAO_018.md).

## Validação e pendências

Testes novos: assinaturaPython→Dart comUTF8; consulta conjunta acima de10000referências; procedência de aliases; update diferencial sem redescarregar objetos; falha/cancelamento/corrupção/arquivo faltante/expiração/rollback/limites/descompressão; reinício e falha de armazenamento. Regressões de scanner/persistência/impressão preservadas. Suíte final:203testesFlutter,5testesnativosYUV e10testesPython(7ferramentasdecoleta+3preparadordecanal); análise sem problemas. Hashes registrados após o build.

A preparação emLinux e o benchmark de índice não comprovam ganho de cadência, impressão física correta, consumo térmico ou sessões100+ noS22. O teste real ainda precisa de apresentação e conferência das cartas. Publicação do canal/transferência das imagens e publicação daRelease são etapas distintas do código doapp. O navegador bloqueou o acesso automatizado aoCasaOS durante esta execução por não conseguir verificar a política administrativa; nenhuma proteção foi contornada ouSSHhabilitado. Concluir os artefatos independentes e solicitar somente a transferência/publicação que permanecer bloqueada.

## Medição do pacote final

16pacotes novos:12830591bytes compactados (12,83MB),46653485bytes deJSON descompactado (46,65MB).12245JPEGsomam1106719851bytes (1,11GB). Todos osJPEG e os16objetos foram conferidos porSHA256; assinatura do canal verificada porPython e pelo leitorDartreal.

Ensaio do corpus no notebook: instalação inicial2192ms; verificação sem alteração2144ms com uma requisição de manifesto e nenhum objeto baixado; busca de candidatos mediana3,240ms/p9511,728ms em30referências públicas amostradas,30/30comOracleesperado entre sugestões. Não é teste de câmera nem acurácia física. Após manter a017, agregado tem7175identidades/35633metadados/12281descritores/17pacotes. A diferença é o acervo017 preservado e a deduplicação de descritores idênticos. O processoFluttertest/JIT após duas cargas usou510775296bytesRSS; inclui infraestrutura de teste e picos de carga, não representa memória doS22 nem prova vazamento.

APKs finaisARM64:33606367bytes cada,versionName0.1.18/versionCode2019. CertificadoSHA256298b88ae2a5a8edf634ce19cffdf1656633ab60699ebae39f7261564d3642397, igual ao anterior. SHA256normal1fff008b3e3102d655c7310f57f6bc21d491aeaeca3a7c0af6dc21d631927838;diagnósticofd0adddcb9af0bb4d8da342446d16c33a3927703bd73235899f05413bf777202. Não desinstalar/limpar dados para atualizar. A biblioteca completa vai na pasta pública `biblioteca`; oAPK mantém apenas a base017 embarcada e recebe a ampliação pelo botão.

Instalação finalS22confirmada:0.1.18/code2019, diagnóstico atualizado poradbinstall-r,semclear/desinstalação. BibliotecaZIP1123388381bytes,SHAbb97cb00cd1551ce229be85dae6a3fcc64e26cd6eb0b1be334bc0e71fcbe94b0. EnvioCasaOS e Release/anexos ainda pendentes pelo bloqueio da ferramenta de navegador.
