# MTG Vault 0.1.22 — Rooms, títulos alternativos e japonês

O usuário informou falhas com Defiled Crypt, Webstrike Elite alternativa e uma carta japonesa provavelmente Cindervines. Os logs 021 registraram WEDSTRIRKE/WEDSTRIKE/WEDSTRIRE sem identificação nas tentativas 113–115. Os candidatos visuais não provavam a variante. A orientação corrigia o sensor da câmera, mas não texto girado; havia apenas o modelo Latin e o índice de nomes portugueses.

## Correção

- Modelo japonês ML Kit incluído no APK, disponível sem baixar outro modelo. Os nomes japoneses apontam identidades inglesas verificadas; o inventário continua EN, conforme solicitado. Isso não converte registros antigos.
- Uma leitura sem título conhecido pode ampliar o título, tentar 90°/270° em Latin e uma passagem japonesa, no máximo quatro retentativas na mesma imagem e dentro do prazo da captura. Uma leitura reconhecida normalmente não paga essas passagens extras. Não há fila adicional de fotos nem refoco por heurística.
- Guia horizontal opcional no botão “Carta deitada / Rooms” permite enquadrar a carta inteira. Mantém o centro do guia/foco e reinicia apenas as amostras de qualidade. Não reabre a câmera.
- Títulos divididos em duas linhas são reunidos e conferidos no índice. Correções Latin limitadas a uma ou duas letras exigem título longo, mesmo início e uma identidade mais próxima sem empate; um prefixo sozinho como WEBSTRIKE não vira carta confirmada. Japonês normaliza largura e marcas de sonorização sem confundir パ e ハ. Uma substituição de caractere em título japonês de pelo menos cinco caracteres pode levantar candidatos, mas só se aceita após edição/número sem correção de OCR confirmarem a mesma identidade em impressão física EN atual. Colisões de nomes não são escolhidas sem essa prova; sem rodapé ou com dados vencidos permanece pendente. O rodapé JP é aceito como delimitador da edição, sem mudar o idioma de cadastro.
- Identidade não prova variante. Rodapé exato, histórico completo, impressão única e básica assumida continuam separados. Não acrescenta migração SQLite nem altera acabamento, assinatura, foco020, coleção ou biblioteca018.

## Dados e reprodução

`assets/catalogs/printed_names_022.json`: 100.945 entradas EN/PT/JP, 8.533.587 bytes JSON (compactado no APK). Nomes EN/face/flavor derivados do bulk Scryfall físico inglês; PT/JP do MTGJSON AtomicCards cruzados por OracleID e nome EN. Atribuição MIT em MTGJSON_LICENSE.txt; gerador `tools/build_printed_names.py`, correções documentadas em PRINTED_NAMES_021.md. Nenhuma imagem acompanha esse índice de produção. Aumenta a cobertura de nomes, não a cobertura visual do servidor.

Teste opt-in com seis imagens oficiais fixadas por SHA256 em `test/fixtures/ocr_reference_022.json`: DSK91, RNA161JA e DFT186/345/472/544. Preparar com `python3 tools/prepare_ocr_references.py`; JPEGs ficam ignorados pelo Git e entram somente no APK de testes. O teste nativo usa a mesma ScanOcrEngine de produção, largura632, nas orientações/modelos registrados. Não executar connectedAndroidTest: usar assembleReleaseAndroidTest, instalar-r os APKs manualmente e executar o ReferenceOcrRunner, preservando o app principal. O teste não abre a interface, não acessa coleções e não limpa dados. Relatórios brutos ficam fora do repositório.

O teste Dart com `--dart-define=OCR_REFERENCE_REPORT=/caminho/relatorio.txt` reproduz o texto/coordenadas do aparelho no seletor de nomes. Imagens de referência não medem taxa de acerto, foco, cadência ou precisão física da câmera. Também não provam reconhecimento de todas as cartas japonesas ou de todas as Rooms.

## Validação e entrega

Quinze passagens nativas em seis referências oficiais no S22 concluídas. A reprodução do texto e das coordenadas reais recuperou as seis identidades, incluindo a Room a90°, as duas variantes com título quebrado e Cindervines japonesa com correção de um caractere corroborada por RNA161. A ampliação do título melhorou Webstrike Elite alternativa, mas não resolveu sozinha o caractere japonês. O modelo japonês funciona localmente; a prova de rodapé pode precisar consultar o Scryfall se a impressão EN ainda não estiver em cache. As referências e saídas públicas mínimas estão fixadas em fixtures; não são logs da coleção do usuário. Resultados finais e hashes dos APKs serão registrados na entrega. É necessária atualização do APK; não é necessário copiar novos arquivos no CasaOS. Publicação inclui main/tag e Release com anexos, conforme PUBLICACAO_VERSOES.md. O navegador continua negando acesso ao Forgejo porque não conseguiu verificar a política administrativa; não contornar essa restrição. O envio Git autorizado permanece independente e disponível.


Validação final: **228 testes Flutter aprovados**, um teste de corpus opt-in não executado, **8 testes Kotlin**, **3 Python** e analyze sem problemas. A primeira suíte concorrente com compilação excedeu30s no benchmark de imagem; a repetição isolada passou, e a suíte final completa com prazo2min passou sem falhas. Não usar esse benchmarkLinux como velocidade da câmera.

APKs ARM64 versão0.1.22/code2023, targetSDK36/min24 e certificado original conferidos. Índice e licença no APK são idênticos à fonte; referências de teste e chave não foram empacotadas. Diagnóstico instalado-r noS22 com Success; primeira instalação07/10preservada, semdesinstalar/limpar dados. Repetidas15passagens sobre o APK final; texto/coordenadas idênticos às fixtures validadas.

Normal:38.536.488bytes, SHA256 `0cdda2802027054cfc36b01edf940966b4b38bcf3e1ef9fa6b8d8e1a57a41943`.
Diagnóstico:38.602.024bytes, SHA256 `2500b3a1d2f817c4acf2b1e1fe1a1dc4344a3db7a3a0f144c740e946df2753bc`.

Reteste físico pendente: usar o botão de guia horizontal para Defiled Crypt inteira; testar a japonesa e Webstrike Elite alternativa. Selecionar a variante real ainda depende do rodapé/arte suficientes; básica assumida permanece uma preferência de inventário. **Release com anexos pendente** por bloqueio administrativo do navegador. Código e tag v0.1.22 enviados e verificados no remoto: `197dc8d22cbb86ca7e523223fcdff958c6afa008`. A main pode receber documentação posterior sem alterar o código compilado da tag.


Atualização16/10/2026: o acesso ao navegador voltou. Releasev0.1.22 publicada pela interface normal doForgejo, comAPKnormal38536488bytes, diagnóstico38602024bytes eSHA256_022.txt198bytes; nomes/tamanhos/commit197dc8dvisíveis na página. Mantidos os mesmosAPKs validados na entrega original. A pendência histórica de publicação022 está resolvida; o reteste físico continua pendente.
