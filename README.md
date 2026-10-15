# MTG Vault — Android 0.1.16

Código do aplicativo MTG Vault, hospedado no repositório `card-scan`. O nome do repositório não altera o nome, a identificação ou os dados do aplicativo.

Scanner Rápido com câmera, OCR Latin do ML Kit, consulta Scryfall, revisão de impressão e coleções SQLite. Perfis Rápido, Equilibrado e Rigoroso; tela acordada durante escaneamento ativo. Pausa, saída e revisão liberam a proteção de tela. Sessões pendentes são recuperáveis.

## Estado atual

- **0.1.16+17**: Rápido e Equilibrado atribuem a impressão única após consulta completa ou priorizam a básica quando só a identidade está resolvida. Rodapé exato tem prioridade sobre o padrão; escolhas assumidas ficam visíveis e podem ser alteradas.
- Ação **Aplicar impressão básica às pendentes** resolve rascunhos existentes sem apagar fotos, alterar acabamento ou sobrescrever escolhas manuais. Rigoroso mantém a revisão estrita.
- OCR otimizado da0.1.15, inglês nas novas leituras, rede/cache da0.1.14 e tela acordada durante escaneamento permanecem.
- Teste físico0.1.15: medianaOCR1,10s(n35),18leiturasguardadas e nenhuma pronta na captura. O usuário relatou ganho de velocidade, mas pendências de versão; [resultados e limites](docs/RESULTADO_TESTE_015.md).0.1.16 ainda requer reteste físico.

[Baixar APKs e fontes da0.1.16](http://192.168.15.4:3000/skity/card-scan/releases/tag/v0.1.16). Acesso pela rede do servidor, com autenticação no repositório privado. [Entrega](docs/ENTREGA_016.md), [plano](docs/PLANO_ACAO_MTG_VAULT.md), [cronograma](docs/CRONOGRAMA_MTG.md), [publicação obrigatória de versões](docs/PUBLICACAO_VERSOES.md).

O catálogo compacto e o motor visual antes de OCR continuam nas próximas entregas. Não foi demonstrado vazamento ou limite de16cartas. Documentos de versões anteriores são históricos.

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
