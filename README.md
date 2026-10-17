# MTG Vault — Android 0.1.25

Código do aplicativo MTG Vault, hospedado no repositório `card-scan`. O nome do repositório não altera o nome, a identificação ou os dados do aplicativo.

Scanner Rápido com câmera, OCR Latin e japonês do ML Kit, consulta Scryfall, revisão de impressão e coleções SQLite. Perfis Rápido, Equilibrado e Rigoroso; tela acordada durante escaneamento ativo. Pausa, saída e revisão liberam a proteção de tela. Sessões pendentes são recuperáveis.

## Estado atual

- **0.1.25+26**: rodapé seletivo também no Rápido, número em linha própria com set explícito e conferência da impressão; origem da edição visível. Diário local limitado com exportação JSON, comparação assistida de símbolo/moldura na revisão, memória de correções sem autoescolha e preferência temporária de edição do lote. [Entrega025 e limites](docs/ENTREGA_025.md). 269 testes Flutter aprovados;22deles reexecutados na regressão final de precisão/revisão. Análise sem problemas. APKs ARM64 normal/diagnóstico0.1.25/code2026 com assinatura original conferidos; [Release025 com APKs, hashes e fontes](http://192.168.15.4:3000/skity/card-scan/releases/tag/v0.1.25) publicada e conferida; main/tag sincronizados. Diagnóstico025 instalado por atualização no S22 em17/10; versão0.1.25/code2026 e SHA256 do APK instalado conferidos. Dados preservados; reteste físico pendente.

- **0.1.24+25**: nome reconhecido é convertido para a identidadeEN antes da busca de edição/gravação. Índice compacto com287.414aliases oficiais, incluindo faces e todos os idiomas utilizáveis da fonte; acentos distinguem traduções que representam cartas diferentes. Não acrescenta modelosOCR nem presume edição. [Entrega024](docs/ENTREGA_024.md) e [ideias para precisão de edição](docs/PLANO_PRECISAO_EDICOES_024.md). 251 testes Flutter e cinco Python aprovados; análise sem problemas. APKs ARM64 com assinatura original. Diagnóstico024 instalado no S22 por atualização, versão2025 conferida e dados preservados. Código/main/tag enviados e [Release024 com APKs, hashes e fontes](http://192.168.15.4:3000/skity/card-scan/releases/tag/v0.1.24) publicada e conferida. Reteste físico pendente.

- **0.1.23+24**: “+1 cópia igual” disponível durante a identificação, copia a última leitura guardada e descarta a tentativa concorrente, sem uma cópia automática extra. Na revisão, “Selecionar todas” e “Marcar N como foil” aplicam foil à seleção em uma transação; impressões incompatíveis são identificadas sem alterações parciais. [Entrega023](docs/ENTREGA_023.md). 235 testes Flutter e análise aprovados; APKs ARM64 assinados com a chave original. Código/tag enviados e [Release023 com APKs e hashes publicada](http://192.168.15.4:3000/skity/card-scan/releases/tag/v0.1.23). Diagnóstico023 instalado por atualização no S22 em16/10, preservando os dados; reteste físico pendente.

- **0.1.22+23**: títulos em duas linhas, retentativa limitada para texto girado e japonês, guia horizontal para Rooms. Índice EN/PT/JP com 100.945 entradas; cadastro permanece em inglês. Não altera o foco nem transforma uma variante ilegível em impressão confirmada. [Correção e validação](docs/ENTREGA_022.md). 228 testes Flutter,8Kotlin,3Python e analyze aprovados;15passagens nativas noS22 sobre6referências oficiais, com reprodução das6identidades. Diagnóstico instalado-r/code2023, assinatura original preservada. Main/tag v0.1.22 enviados e conferidos. Reteste físico pendente. [Release022 com APKs](http://192.168.15.4:3000/skity/card-scan/releases/tag/v0.1.22) publicada em16/10 após o acesso ao navegador voltar.

- **0.1.21+22**: reconhece nomes impressos em português e mantém o cadastro em inglês, por autorização do usuário. Índice local com25.972entradas de nomes, ligado à identidadeEN; edição única/básica continua dependendo do histórico completo e das regras do perfil. Inclui correções de títulos verificadas nas imagens oficiais de Acólito de Aclazotz e Lutador Malamet.219testesFlutter+3Python aprovados e analyze semproblemas. [Entrega021](docs/ENTREGA_021.md) e [origem dos nomes](docs/PRINTED_NAMES_021.md). Diagnóstico instalado noS22 e versão2022conferida; main/tag sincronizados. Release comanexospendente pelo bloqueio administrativo do navegador. Reteste físico021pendente.

- **0.1.20+21**: retira o refoco adicional por heurística e a espera fixa de450ms introduzidos na019 após piora de foco relatada noS22. Mantém foco inicial/toque, proteções de ciclo de vida, bordas reduzidas no modo na mão e diagnóstico passivo. [Notas da correção](docs/ENTREGA_020.md). 208testesaprovados/analyzesemproblemas; diagnóstico instalado noS22 e versão2021conferida. Main/tag enviados; Release comanexospendente pelo bloqueio administrativo do navegador. Validação física da nitidez ainda pendente.

- **Histórico 0.1.19+20 (substituído pela020 por regressão relatada de foco)**: recuperação de foco limitada por estabilidade, luz e detalhe no centro; captura serializada com comandos de foco. Movimento apenas nas bordas pesa menos no modo na mão e no gatilho por luminância; comparação estrutural central e proteção contra duplicatas preservadas. [Notas e limites](docs/ENTREGA_019.md). APK de diagnóstico instalado noS22,210testes aprovados e analyze semproblemas; código/tag enviados. Release com anexos pendente pelo bloqueio administrativo do navegador.

- **0.1.18+19**: múltiplos pacotes consultados em conjunto, índice por nome/identidade e atualização explícita pelo servidor. O aparelho baixa apenas pacotes novos/alterados; uma troca atômica conserva a base anterior se algo falhar.
- Canal assinado e limites porarquivo/conjunto. Os JPEGs permanecem no servidor; o celular recebe vetores e metadados. A base017 permanece disponível. A confiança de completude vence e não transforma catálogo parcial em impressão única.
- Recorte inicial preparado:12011impressões físicas em inglês dos últimos dois anos (15/10/2024–15/10/2026), semSecretLair/promos/tokens;12245imagens. Histórico de35604impressões/7168identidades para conferir unicidade, sem baixar todos osJPEGs antigos. Pacotes novos:12,83MB compactados no celular; imagens:1,11GB no servidor. O catálogo017 é preservado.
- Câmera contínua/OCR emmemória, fallback àfoto, tela acordada, pendências visíveis, inglês e regras de básica/única/exata/foil mantidos. O ganho físico e a precisão noS22 ainda exigem reteste; não houve demonstração de vazamento ou limite de16cartas.

[Entrega0.1.18](docs/ENTREGA_018.md), [instalar biblioteca noCasaOS](deploy/references/ATUALIZACAO_018.md), [fontes0.1.18](http://192.168.15.4:3000/skity/card-scan/archive/v0.1.18.zip), [publicação obrigatória](docs/PUBLICACAO_VERSOES.md). Canal esperado após transferência: `http://192.168.15.4:8088/biblioteca/channel.json`. O usuário confirmou o carregamento da biblioteca018 e melhora subjetiva no telefone. A publicação da Release018 não foi verificada; o navegador estava bloqueado por verificação de política administrativa. Não confundir código/tag enviados com Release publicada.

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
