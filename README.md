# MTG Vault — Android 0.1.17

Código do aplicativo MTG Vault, hospedado no repositório `card-scan`. O nome do repositório não altera o nome, a identificação ou os dados do aplicativo.

Scanner Rápido com câmera, OCR Latin do ML Kit, consulta Scryfall, revisão de impressão e coleções SQLite. Perfis Rápido, Equilibrado e Rigoroso; tela acordada durante escaneamento ativo. Pausa, saída e revisão liberam a proteção de tela. Sessões pendentes são recuperáveis.

## Estado atual

- **0.1.17+18, pré-lançamento**: detector de troca compara estrutura da arte e título, com compensação de luz e pequenos deslocamentos. Câmera permanece ativa durante a leitura; apenas o quadro recente é analisado, sem fila de OCR. Foto continua como alternativa automática e pode ser escolhida nos ajustes.
- Recorte/conversão nativos em memória evitam arquivo e JPEG no caminho de OCR. O catálogo visual sugere candidatos antes da leitura; título confirma identidade. Rodapé é aprofundado quando necessário, preservando distinção entre impressão básica assumida e impressão identificada.
- Catálogo inicial de **20 identidades / 59 impressões físicas em inglês / 70 referências**,195759bytes. Cobertura explícita do lote observado, sem alegação de catálogo completo de Magic. Outros nomes seguem pelo OCR/busca online. Atualizações por arquivo, com SHA256, verificação oficial e substituição atômica.
- Regras0.1.16 de impressão única/básica, pendências com motivos, inglês automático, controle de duplicação e tela acordada permanecem. A preferência pela básica não comprova a edição física.
- Validações emLinux e referências públicas descritas na [entrega0.1.17](docs/ENTREGA_017.md). Ganho, aquecimento e acurácia no S22 ainda dependem do teste físico;20 emmenosde1min permanece meta.

[Baixar APKs e fontes da0.1.17](http://192.168.15.4:3000/skity/card-scan/releases/tag/v0.1.17). Repositório privado, acessível na rede do servidor. [Plano de validação](docs/PROXIMOS_GANHOS_APOS_016.md), [cronograma](docs/CRONOGRAMA_MTG.md), [publicação de versões](docs/PUBLICACAO_VERSOES.md).

Para distribuir imagens/pacotes no mesmo servidor do Forgejo, veja o [kit CasaOS](deploy/references/README.md). O serviço está preparado; a implantação no host ainda precisa ser validada. Não foi demonstrado vazamento de memória nem limite de16cartas.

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

Reconhecimento no aparelho, referências públicas preparadas no notebook/servidor e distribuídas por pacotes. Nenhum upload automático de fotos, API paga ou servidor de reconhecimento por imagem. O kit de hospedagem estático é independente do Forgejo. O catálogo visual atual usa descritores compactos; um modelo treinado/ORB e calibração física mais ampla não estão incluídos.

A base `sources/` do projeto ChatGPT é referência sincronizada e não integra esta raiz de aplicativo. Documentos de versões anteriores são históricos.
