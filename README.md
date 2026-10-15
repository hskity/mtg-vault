# MTG Vault — Android 0.1.15

Código do aplicativo MTG Vault, hospedado no repositório `card-scan`. O nome do repositório não altera o nome, a identificação ou os dados do aplicativo.

Scanner Rápido com câmera, OCR Latin do ML Kit, consulta Scryfall, revisão de impressão e coleções SQLite. Perfis Rápido, Equilibrado e Rigoroso; tela acordada durante escaneamento ativo. Pausa, saída e revisão liberam a proteção de tela. Sessões pendentes são recuperáveis.

## Estado atual

- **0.1.15+16**: revisão mostra quais cartas estão pendentes, motivos e ações, com filtro e correção explícita de acabamento. Edição incerta aparece como sugestão.
- Novas leituras automáticas assumem inglês; faces e aliases são indexados. Impressão única exige prova global completa e fresca, preservando revisão nos casos ambíguos.
- Preparo do rodapé OCR otimizado com equivalência de pixels/JPEG nos casos de regressão. Caminho anterior disponível para comparação; diagnóstico separa preparo, arquivo e OCR nativo.
- Cache e controle de rede da 0.1.14, perfis Rápido/Equilibrado/Rigoroso e tela acordada durante escaneamento permanecem.
- 145 testes Dart distintos verificados (143 na suíte completa e dois adicionais de UI), sete testes Python e análise sem issues. Android ARM64, minSDK24, targetSDK36.

No notebook, a mediana de preparação isolada do rodapé foi de 1,008 s para 0,287 s. Isso não mede o ganho total do scanner no S22. Atualização 0.1.14 → 0.1.15 de diagnóstico instalada por USB sem desinstalação em 15/10/2026; teste físico de velocidade e acerto ainda pendente. Sessões de 100+ cartas e causas de degradação continuam sujeitas a medição; nenhum vazamento ou limite de 16 cartas foi demonstrado.

[Baixar a versão 0.1.15 e os APKs](http://192.168.15.4:3000/skity/card-scan/releases/tag/v0.1.15). O acesso depende da rede do servidor e de autenticação no repositório privado.

Documentos atuais: [entrega e limites](docs/ENTREGA_015.md), [validações](docs/APK_015_CHECKS.txt), [plano de ação](docs/PLANO_ACAO_MTG_VAULT.md), [cronograma](docs/CRONOGRAMA_MTG.md) e [publicação de versões](docs/PUBLICACAO_VERSOES.md). Catálogo compacto e motor visual antes do OCR seguem nas próximas entregas. Documentos antigos são históricos.

## Preparar Linux e compilar

Use Flutter3.44.9/Dart3.12.2, JDK17 completo e AndroidSDK36. O script prepara as ferramentas para a raiz real do checkout; caminhos `/workspace` de pacotes antigos pertencem a outro ambiente.

```bash
python3 tools/setup_mtg_linux.py --project "$PWD"
```

Siga a ativação de ambiente indicada pelo script. A chave original de teste deve estar disponível em `android/app/development.keystore` antes de compilar. Ela está preservada no notebook original e excluída do Git; restaure uma cópia por um canal privado. Não gerar uma chave substituta para atualizar o app instalado. O ZIP de fontes anteriormente entregue contém essa chave e não deve ser publicado como anexo do repositório.

```bash
flutter pub get
flutter analyze
flutter test
python3 -m unittest discover -s tools -p test_scan_trace_summary.py -v
flutter build apk --release --target-platform android-arm64 --split-per-abi
```

APK de diagnóstico:

```bash
flutter build apk --release --target-platform android-arm64 --split-per-abi --dart-define=MTG_DIAGNOSTICS=true
```

Saída: `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`. APKs vão nos anexos de Releases; SDKs, caches, assinatura, configurações locais e arquivos gerados ficam fora do histórico Git. Para atualizar o telefone, instalar com mesma chave/applicationId e sem desinstalar ou limpar dados. CSV não restaura integralmente sessões e banco.

## Escopo

Não há servidor de reconhecimento, login obrigatório, upload automático de fotos ou publicação na Play Store. Catálogo local por edição e piloto visual opcional já existem; expansão do catálogo, quadro de vídeo e OCR direcionado seguem os resultados do cronograma. A base `sources/` do projeto ChatGPT é referência sincronizada e não integra esta raiz de aplicativo.
