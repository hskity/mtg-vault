# Revisão técnica do MTG Vault — 22/10/2026

Base: 0.1.25+26, commit 950c48a11e8d54cd5ca49c4f38ddbaa175fa5bbf. Revisão e correções: 0.1.26+27.

## Resultado

A revisão encontrou problemas concretos de uso de memória, carregamento de listas e ciclo de vida. Foram aplicadas correções incrementais, preservando o comportamento de reconhecimento, as regras de impressão, os dados SQLite (schema 5), o identificador Android e a assinatura original. Não foi feita uma troca de arquitetura ou atualização indiscriminada de dependências.

## Correções implementadas

| Área | Problema observado no código/teste | Alteração |
|---|---|---|
| Resultados e edição | Busca criava os 180 resultados da regressão antes de rolar. Revisão, reconhecimento e comparação também criavam todos os candidatos. | Listas passam a construir os itens conforme entram na área visível e no cache de rolagem. Seleção e acesso ao último resultado são preservados. |
| Metadados da coleção | Cada acesso a cor, raridade, tipo, miniatura ou exportação decodificava novamente o JSON da mesma carta. | Uma decodificação sob demanda por registro, com mapa externo não modificável. Não persiste uma segunda cópia no banco. A retenção desse mapa é uma troca entre CPU e memória, sem medição de heap no S22 nesta revisão. |
| Downloads | Imagens verificavam o limite de 10 MiB somente depois de receber todo o corpo. A API não limitava o corpo recebido antes da conversão. | Leitor compartilhado limita imagens a 10 MiB e JSON remoto a 8 MiB durante a recepção, cancela o fluxo excedente e libera a fila. Rejeita tamanho declarado excessivo antes de armazenar o corpo. Mantém timeout/abort e fallback de cache vencido. |
| Disponibilidade da API | Falhas na leitura ou gravação do cache podiam invalidar uma consulta online bem-sucedida. | Cache opcional pode falhar sem impedir o resultado online; cache em memória continua útil. Mensagem de diagnóstico registra apenas o tipo da falha. |
| Encerramento da API | Consultas enfileiradas e novas consultas ainda podiam usar o transporte depois de close, especialmente com cliente injetado. | Encerramento bloqueia consultas posteriores/enfileiradas e libera o cache em memória. Cliente externo continua pertencendo ao chamador. |
| Troca de coleção | Dados da coleção anterior permaneciam acionáveis durante carregamento. Uma consulta atrasada podia publicar dados após outra seleção. | Captura da seleção por carregamento, geração de requisição e descarte de respostas antigas; lista anterior é ocultada durante espera/erro. |
| Inicialização do catálogo | A distribuição lia e decodificava a mesma base local duas vezes. | Reutiliza um snapshot da base já carregada, preservando ativação atômica, atualização e provas de completude. |
| Código sem uso | Classe ScanGate só era importada pelo próprio teste; o app usa QuickScanGate. Dois índices anteriores já não tinham consumidores. | Remove classe/testes obsoletos, dois catálogos substituídos pelo índice024, arquivo de IDE e imports nativos sem uso. Mantém fixtures históricas que ainda exercitam regressões. |
| Verificações | Não havia regras explícitas de análise; o teste da tela inicial escrevia em uma imagem versionada. | Regras direcionadas para tipos, expressões e uso de contexto após espera; guards verificáveis no scanner. Screenshot só é gravado quando MTG_HOME_SCREENSHOT é informado. |

Removidos 10.690.759 bytes de catálogos antigos do checkout de fontes (aproximadamente 10,2 MiB). Eles já não integravam os assets do APK; portanto essa limpeza não representa uma redução equivalente no APK nem apaga o histórico Git.

## Evidências e validação

Antes das alterações: 269 testes Flutter aprovados; um corpus opt-in não executado; análise estática limpa. Seis regressões novas foram executadas contra a base anterior e falharam, reproduzindo decodificação repetida, construção de todos os resultados, consumo de corpos excessivos e consultas após encerramento. Os logs de trabalho preservam essa comparação.

As regressões adicionadas cobrem limite declarado e por fluxo, cancelamento antes do fim da transmissão, liberação de fila/arquivos, fallback offline, falha de cache, encerramento com transporte externo, troca concorrente de coleção e rolagem/seleção do último resultado. Testes antigos de câmera simulada, OCR, resolução de impressão, banco, migrações e sessões longas continuam na suíte.

Validação final: 274 testes Flutter aprovados, um corpus opt-in ignorado; 15 testes Python e 8 testes Kotlin aprovados; análise estática sem problemas. A invocação inicial dos testes nativos em modo offline pediu arquiteturas não instaladas; executá-los com -Ptarget-platform=android-arm64 resolveu a configuração. APKs normal/diagnóstico compilados e conferidos: ARM64, 0.1.26/code2027, minSdk24/target36, assinatura idêntica à 0.1.25; registro SQLite/câmera/OCR e construtores ML Kit presentes. Índice 024 idêntico ao fonte, sem keystore no APK; MTG_TRACE ausente no normal e presente no diagnóstico. Cada APK tem 39.263.640 bytes. Os hashes estão em APK_026_CHECKS.txt e no SHA256_026.txt da entrega. Testes no notebook não medem taxa de acerto, latência, consumo de memória, aquecimento ou duração de bateria da câmera real no S22.

## Pontos relevantes para a próxima evolução

1. **Separar a coordenação do scanner da interface.** ScannerScreen concentra câmera, OCR, resolução, persistência, diagnóstico e navegação em mais de 2 mil linhas. Extrair um coordenador de sessão em passos pequenos, usando os testes existentes de pausa, cópia, recuperação e descarte de resultados atrasados como proteção. Evitar uma reescrita de todas essas regras de uma vez.
2. **Catalogar estados da revisão.** ScanDraft permanece mutável e a tela faz snapshots/rollback manual em várias ações. Consolidar comandos de edição e cópias imutáveis reduz o risco de divergência entre tela e banco, preservando as transações já existentes.
3. **Alinhar endereço do servidor e política Android.** A validação de URL aceita HTTP em IPs privados, enquanto o Android permite HTTP apenas para 192.168.15.4. Outros servidores locais exigem uma decisão explícita de configuração; não foi ampliada a permissão de tráfego nesta revisão.
4. **Publicação em loja.** A assinatura atual é a chave de desenvolvimento original, necessária para atualizar a instalação de teste. Uma distribuição pública exige planejar assinatura de produção e continuidade das instalações; a chave atual não foi trocada.
5. **Consolidar documentação.** README, TODO e cronograma acumulam estados de versões anteriores. Foi adicionado um estado atual e o histórico foi mantido. O README agora aponta para um histórico separado de 0.1.18–0.1.25. Consolidar também TODO/cronogramas em uma fonte atual única é uma próxima melhoria; as evidências e checkpoints devem ser preservados.
6. **Medir no aparelho.** Repetir um lote conhecido de pelo menos 100 cartas, incluindo correção de edição, cartas desconhecidas, rede lenta e offline; medir início/meio/fim, p95, memória e cartas corretas por minuto incluindo revisão. As metas de velocidade e precisão continuam dependendo dessa medição.

## Roteiro de teste físico

Instalar o APK ARM64 como atualização, sem desinstalar nem limpar dados. Conferir coleções e recuperar uma sessão existente. Trocar entre coleções, pesquisar uma carta com muitas impressões e selecionar opções no fim da lista. Escanear cartas repetidas e diferentes, pausar/retomar, usar +1 cópia, revisar edição/foil e exportar. Repetir offline e com rede lenta. Para investigar, usar o APK de diagnóstico e a exportação explícita existente.

## APKs e publicação

Destino autorizado: [Release 0.1.26](http://192.168.15.4:3000/skity/card-scan/releases/tag/v0.1.26), como pré-lançamento. Publicação concluída e conferida: tag v0.1.26 aponta para `73f996b72da77b706d3fd1bfb7292f3d922840c8`; dois APKs de 39.263.640 bytes, SHA256_026.txt de 198 bytes e fontes ZIP/TAR automáticas presentes. Main e tag sincronizadas; o registro final na main é apenas documental. Diagnóstico 0.1.26 instalado no S22 em 22/10/2026 por atualização sobre a 0.1.25, sem desinstalação ou limpeza de dados. VersionName 0.1.26/code2027, data da primeira instalação preservada e SHA256 do APK recuperado do telefone idêntico ao diagnóstico publicado (2e855701a3a9ac38f24f731c4937fc08ea836d7d59b5180516779d6fb11a5237). O teste físico com cartas reais permanece pendente.
