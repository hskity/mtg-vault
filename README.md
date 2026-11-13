# MTG Vault — Android 0.1.31

**0.1.31+32:** base StarTrek conferida em13/11/2026;1162impressõesEN locais e2426novos títulos/aliases. [Cobertura, validação e disponibilidade](docs/ENTREGA_031.md). APK em preparação; servidor e instalação não declarados atualizados.


**0.1.30+31 — identidade visual local:** tema StackTales, monogramaMV, fonte de títulos licenciada e íconeAndroid legado/adaptável. Captura grande e menu preservados. [Verificação e limites](docs/ENTREGA_030.md). APKsARM64 normal/diagnóstico0.1.30/code2031 conferidos, assinatura original e hashes emdocs/APK_030_CHECKS.txt; sem instalação ou publicação nesta tarefa.

Aplicativo Flutter para reconhecer, conferir e organizar impressões físicas de Magic: The Gathering. Código no repositório privado `skity/card-scan`.

## Estado atual

**0.1.29+30:** resultado progressivo com miniatura, identidade/título lido, edição a conferir, quantidade e ações rápidas de idioma/acabamento/variante. Lista do lote separada, câmera ampla e menu recolhível. Identidade oficial não ambígua aparece enquanto a edição é consultada; quantidade e cópia desse resultado somente após salvar. Áudio não bloqueia captura. EN de cadastro não é apresentado como idioma físico detectado.

[Comparação visual, medições e limites](docs/ENTREGA_029.md). 289 testes Flutter, 19 Python e análise limpa; regressões finais e replays visuais/comparativo aprovados. Métricas exportáveis por fase e primeiro quadro, com falhas/duplicatas separadas. Replay controlado reduziu duas consultas lógicas para uma num caso específico, sem prometer ganho físico geral. APKs ARM64 normal/diagnóstico0.1.29/code2030 com assinatura original e [hashes conferidos](docs/APK_029_CHECKS.txt). [Release029](http://192.168.15.4:3000/skity/card-scan/releases/tag/v0.1.29) publicada e conferida para validação. S22 atualizado em 29/10/2026 às 08h14 BRT para 0.1.29 diagnóstico/code2030, por cima da027. Integridade do APK instalado e abertura confirmadas; data original da instalação preservada. Comparação do lote físico continua pendente. Nenhuma taxa de acerto/velocidade inferida dos prints concorrentes. [Entrega028](docs/ENTREGA_028.md), [OCR027](docs/ENTREGA_027.md) e [revisão026](docs/REVISAO_CODIGO_026.md) preservados.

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
