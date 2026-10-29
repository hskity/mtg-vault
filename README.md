# MTG Vault — Android 0.1.27

Aplicativo Flutter para reconhecer, conferir e organizar impressões físicas de Magic: The Gathering. Código no repositório privado `skity/card-scan`.

## Estado atual

**0.1.27+28:** controles separados do preview, aviso único de cópia com desfazer e confirmação sem bloquear captura pelo áudio. OCR chinês embarcado e preferência persistente de idioma; títulos CJK curtos e multilinha por alias exato. Diagnóstico da sessão de 19min analisado sem atribuir as falhas a um idioma sem evidência. [Correções, resultados e limites](docs/ENTREGA_027.md).

280 testes Flutter na suíte completa e replay opt-in adicional aprovados, 15 Python e oito Kotlin; análise limpa. S22 executou 27 passagens OCR em dez referências oficiais. Lightning Bolt JP/ZHS resolveu por título; Cindervines JP/ZHS/ZHT ainda teve título corrompido. Isso não mede a precisão da câmera física nem confirma edição. Diagnóstico 0.1.27/code2028 instalado por atualização no S22, preservando a instalação e dados. APKs normal e diagnóstico ARM64 validados com assinatura original; [checagens e hashes](docs/APK_027_CHECKS.txt). [Release 0.1.27](http://192.168.15.4:3000/skity/card-scan/releases/tag/v0.1.27) publicada e conferida; validação física pendente. Revisão geral anterior em [REVISAO_CODIGO_026.md](docs/REVISAO_CODIGO_026.md).

## Funcionalidades

- Scanner contínuo com perfis Rápido, Equilibrado e Rigoroso, ML Kit latino/japonês/chinês e índice multilíngue de nomes; cadastro em inglês.
- Resolução por identidade, rodapé e catálogos locais, com origem da escolha visível. Básica assumida, impressão única no catálogo e edição lida no rodapé são estados distintos.
- Sessões recuperáveis, pausa, +1 cópia, revisão de edição/acabamento, pendências identificáveis e coleções SQLite nomeadas.
- Biblioteca compacta atualizada explicitamente a partir do servidor, com assinatura e troca atômica. Imagens completas permanecem no servidor.
- Comparação assistida de símbolo/moldura, memória limitada de correções e preferência temporária de edição do lote. A assistência visual exige confirmação humana.
- Miniaturas com cache limitado, exportação CSV e diagnóstico JSON por ação explícita. Tela acordada durante scanner ativo.

Não há upload automático de fotos, serviço pago de reconhecimento ou modelo treinado para confirmar o símbolo de cada edição. [Limites da precisão de edição](docs/ENTREGA_025.md).

## Estrutura

| Pasta | Responsabilidade |
|---|---|
| `lib/domain` | Impressões, coleções e leituras pendentes |
| `lib/data` | SQLite, API, cache, biblioteca e distribuição |
| `lib/recognition` | Evidências, OCR, políticas e diagnóstico |
| `lib/features` | Telas e fluxo de revisão |
| `android/app/src` | Câmera/OCR nativo, arquivos, áudio e testes Kotlin |
| `tools` | Preparação de referências, ambiente e validações |
| `test` | Regressões Flutter e fixtures usadas |

## Preparar Linux

Ambiente de referência: Flutter 3.44.9 / Dart 3.12.2, JDK 17 completo e Android SDK 36. Caminhos `/workspace` em pacotes antigos pertencem a outro ambiente.

```bash
python3 tools/setup_mtg_linux.py --project "$PWD"
```

Siga a ativação indicada pelo script. A chave original de teste deve existir em `android/app/development.keystore`, fora do Git. Restaure-a por canal privado no notebook original; gerar outra chave impede atualizar as instalações atuais com a mesma assinatura.

## Validar e compilar

```bash
flutter pub get
flutter analyze
flutter test
python3 -m unittest discover -s tools -p 'test_*.py' -v
python3 tools/check_android_plugins.py
(cd android && ./gradlew app:testReleaseUnitTest -Ptarget-platform=android-arm64)
flutter build apk --release --target-platform android-arm64 --split-per-abi
python3 tools/check_android_plugins.py --apk build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
```

Para diagnóstico, adicionar `--dart-define=MTG_DIAGNOSTICS=true` ao build e preservar o APK normal antes da segunda compilação. A verificação de classes nativas depende do mapping R8 da mesma compilação. Conferir assinatura, pacote e versão de cada APK.

O teste da tela inicial só grava imagem se `MTG_HOME_SCREENSHOT=/caminho/saida.png` for informado; a execução normal não modifica a referência versionada.

## Publicação e teste físico

Cada versão deve atualizar main, tag e Release privada com APKs ARM64 e hashes, seguindo [PUBLICACAO_VERSOES.md](docs/PUBLICACAO_VERSOES.md). APKs, chaves, SDKs/caches, logs de aparelho e configurações locais ficam fora do Git. As fontes geradas pelo Forgejo não incluem a chave privada.

Atualizar o telefone com a mesma assinatura e applicationId, sem desinstalar ou limpar dados. CSV não restaura integralmente sessões e banco. [Roteiro de teste e revisão](docs/REVISAO_CODIGO_026.md#roteiro-de-teste-físico).

A pasta `sources/` do projeto ChatGPT é referência sincronizada e não integra esta raiz do aplicativo. Entregas anteriores e suas limitações estão no [histórico018–025](docs/HISTORICO_README_018_025.md), no [histórico anterior](docs/HISTORICO_README_011.md) e nas notas de cada versão.
