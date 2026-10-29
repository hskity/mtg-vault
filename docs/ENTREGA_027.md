# MTG Vault 0.1.27 — Scanner, cópias e OCR CJK

## Diagnóstico recuperado em 28/10/2026

Exportação 0.1.26 SHA256 `e86a4fa22e9584b9a93a29cae5ca8eb524501bcd76b5ce6f0a90c8cfafbc58fc`. O APK instalado foi comparado ao diagnóstico 0.1.26 original. Dados brutos permanecem fora do Git.

A sessão principal tem 162 tentativas exportadas ao longo de 19min12,7s: 82 rascunhos guardados, 58 rejeições de duplicata, sete OCRs vazios, dez sem resultado e cinco cancelamentos. Isso não mede precisão nem quantidade de cartas físicas distintas. Entre as guardadas, mediana por terço: 1814ms, 2179ms e 2295ms. A composição das cartas e decisões varia; os registros não provam vazamento de memória ou crescimento de fila. O trecho de log restante cobre somente 37 tentativas finais, com 73 OCRs nativos e oito fallbacks por foto. Não há prova de que as 17 falhas sejam japonesas ou chinesas: os títulos exportados não preservaram texto CJK nesses casos.

## Alterações

- Preview e controles têm espaços próprios. Foco, recorte e guia usam as dimensões do preview, incluindo orientação Rooms. Botões e indicador de qualidade se adaptam a telas estreitas. Busca manual fica no cabeçalho.
- Cópias guardadas aparecem em um único aviso discreto, com contador e desfazer da última. Sem fila de SnackBars. Aviso e liberação da captura não aguardam áudio/háptica; confirmação sonora continua posterior à persistência. Falha de gravação não gera sucesso.
- Modelo chinês incluído e reutilizado, com encerramento junto aos outros reconhecedores. Ajuste persistente permite Automático, Latino, Japonês ou Chinês. Em automático, cartas em pé tentam CJK antes das rotações latinas; Rooms preserva prioridade da rotação. Preferência explícita começa pelo modelo escolhido. Limite global existente mantido.
- Títulos CJK curtos e até quatro linhas podem resolver por alias exato do índice oficial. Texto CJK provisório sem alias não encerra outras tentativas. Sem aproximação arbitrária de caracteres; impressão continua exigindo sua evidência e revisão quando incerta. Cadastro permanece em inglês.
- Novas decisões incluem versão e idioma de OCR, preservando os registros antigos.

Dependência nativa segue a [documentação oficial ML Kit](https://developers.google.com/ml-kit/vision/text-recognition/v2/android), com modelo embarcado para uso offline. O APK foi inspecionado e contém modelos Hani, Jpan e Latn. Referências oficiais fixadas por SHA256 estão em `test/fixtures/ocr_reference_027.json`; imagens só no aplicativo de teste, fora do Git e do APK de produção.

## Limites e próximo teste

Repetir um lote conhecido no S22 e exportar diagnóstico ao final, incluindo cartas japonesas/chinesas e repetição de cópias. Conferir área de captura, feedback, edição/acabamento e tempo em sessão longa. Replay de imagens oficiais não equivale à câmera física, iluminação, desgaste nem precisão de impressão. Não foi criado classificador novo de símbolos/arte. Coleções, rascunhos, applicationId e chave preservados; atualização sem desinstalar ou limpar dados.

## Validação concluída

- Análise Flutter sem problemas. Suíte completa: 280 testes aprovados, dois opt-in ignorados. Replay opt-in novo executado separadamente: sete testes aprovados, incluindo o caso nativo adicional (281 testes Flutter distintos executados). Quinze testes Python e oito Kotlin aprovados.
- S22: 27 passagens do motor OCR de produção sobre dez imagens oficiais. Nos cinco arquivos CJK, Lightning Bolt em chinês simplificado e japonês resolveu por título exato; Cindervines em japonês, chinês simplificado e tradicional não resolveu por título. No japonês, a proteção anterior exige prova independente de rodapé; não foi relaxada. As duas chinesas ainda precisam de melhora de leitura/validação física. Esses resultados não medem a sessão longa nem precisão das impressões.
- Layout testado em 320×640 e 390×844 com texto ampliado em 20%, sem estouro ou sobreposição; três cópias rápidas produzem um aviso e desfazer remove só a última. Fluxos de captura, falha de gravação, pausa, reset, revisão e cópia durante OCR passaram.
- APKs normal e diagnóstico: ARM64, 0.1.27/code2028, minSdk24/target36, assinatura original, plugins/construtores ML Kit presentes, índice multilíngue idêntico ao anterior, arquivos íntegros e sem chave privada. 39.271.593 bytes cada. Hashes em `docs/APK_027_CHECKS.txt` e no anexo `SHA256_027.txt`.
- Diagnóstico instalado por atualização no S22: `Success`; versão2028 e `firstInstallTime=2026-10-07 08:10:41` preservados. Nenhuma desinstalação ou limpeza de dados. APK instalado comparado por SHA256 ao APK validado. Abertura solicitada após a instalação; reteste físico pelo usuário continua necessário.

Release privada publicada e conferida: [v0.1.27](http://192.168.15.4:3000/skity/card-scan/releases/tag/v0.1.27), tag/código `2687d6509f5dab04a548337dec2958a460a6dca2`. Página mostra os dois APKs (38 MiB cada), hashes (198 bytes) e fontes automáticas ZIP/TAR. Main e tag remotas conferidas. O hash do APK instalado corresponde ao diagnóstico validado; processo do app ativo após abertura. Captura da página não ficou disponível, mas título, commit, privacidade e anexos foram conferidos na interface.
