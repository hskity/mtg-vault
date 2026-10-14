# MTG Vault — Android 0.1.14

Código do aplicativo MTG Vault, hospedado no repositório `card-scan`. O nome do repositório não altera o nome, a identificação ou os dados do aplicativo.

Scanner Rápido com câmera, OCR Latin do ML Kit, consulta Scryfall, revisão de impressão e coleções SQLite. Perfis Rápido, Equilibrado e Rigoroso; tela acordada durante escaneamento ativo. Pausa, saída e revisão liberam a proteção de tela. Sessões pendentes são recuperáveis.

## Estado atual

- 0.1.13 exige escolha explícita de impressão inferida antes de adicionar à coleção. Empates entre impressões não são decididos por preço ou tratamento. Beep indica leitura guardada, não acerto de impressão.
- 0.1.14 consulta cache válido antes da fila de rede, compartilha consultas repetidas e usa intervalo de150ms entre inícios de requisições novas.429/Retry-After, timeout, cancelamento e cache vencido explícito continuam.
- Diagnóstico local opcional registra fases e resultados sem fotos ou envio automático. APK normal desliga os novos eventos; diagnóstico usa `MTG_DIAGNOSTICS=true`.
-127 testes Dart distintos e6 testes Python aprovados; análise sem issues. Android ARM64, minSDK24, targetSDK36.

O benchmark de HTTP simulado mede apenas o intervalo configurado; não demonstra ganho físico no S22. Comparação inicial acordada com20cartas entre a versão instalada0.1.12 e0.1.14 de diagnóstico ainda depende da execução/conferência no aparelho. Degradação em100+ cartas, precisão, memória e aquecimento permanecem sujeitos à medição física. Nenhum vazamento ou limiar de16cartas foi assumido.

Documentos atuais: [cronograma](docs/CRONOGRAMA_MTG.md), [velocidade e limites](docs/VELOCIDADE_014.md), [protocolo S22](docs/MEDICAO_S22_014.md), [validações](docs/APK_014_CHECKS.txt). Documentos de versões anteriores são históricos e não definem o comportamento atual.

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
