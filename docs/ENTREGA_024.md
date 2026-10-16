# MTG Vault0.1.24 — nome reconhecido em inglês

Solicitação: assim que um nome for reconhecido em qualquer idioma, usar o nome da identidadeEN. Usuário confirmou problemas com cartasPT; logs recuperados não conservaram as tentativasOCR e não provam as causas individuais. Ideias de edição/variante em [PLANO_PRECISAO_EDICOES_024.md](PLANO_PRECISAO_EDICOES_024.md), separadas desta implementação.

## Alteração

- Amplia deEN/PT/JP para todos os títulos utilizáveis fornecidos pelo MTGJSON AtomicCards local de15/10, cruzados com OracleID/nome de impressões físicasEN do snapshotScryfall. Inclui nomes de faces ligados ao nomeEN completo. Não traduz livremente nem escolhe uma carta pelo sentido de uma palavra.
- Novo índice compacto formato2:287.414entradas,282.481chaves sem acento e37.864identidades compartilhadas,11.238.758bytesJSON compactado noAPK.16rótulos de idioma estrangeiro possuem aliases utilizáveis, além dos nomesEN. Não é garantia deOCR em16idiomas: os modelosLatin/japonês existentes continuam os mesmos; texto ilegível ou escrita não suportada pode exigir busca/revisão. Títulos só em fonte privada/sem letras não viram chave vazia.
- Preserva acentos quando eles distinguem cartas: RelâmpagoPT→Thunderbolt; RelámpagoES→LightningBolt. “Relampago” sem acento continua ambíguo. Nomes ingleses que também sejam faces de outra identidade continuam exigindo evidência; não priorizar uma identidade arbitrária.
- Seleção de títulos usa letrasUnicode e reconhece nomes oficiais também no caminho de título mais baixo, já admitido pelo parser. Título completo em duas linhas tem prioridade sobre prefixo que também seja outro nome (Raio / deFogo→Firebolt, sem virarRaio/LightningBolt).
- A leitura é normalizada para inglês ANTES de buscar edição e de persistir o nome reconhecido. Resolver e revisão seguem o mesmo mapeamento. Se a busca da impressão falhar, não se perde o nome inglês já conhecido. O textoOCR original é preservado; metadados/idiomas de coleções antigas não são convertidos em massa.
- IdiomaEN não prova edição/variante. Dados vencidos/incompletos, colisões de identidade e acabamento continuam protegidos. Única comprovada, básica assumida, rodapé exato e escolha manual permanecem distintos. Sem novo algoritmo de símbolo, nova biblioteca de imagens, refoco ou migraçãoSQLite. Cópia/foil023 preservados.

## Fonte e reprodução

[MTGJSON ForeignData](https://mtgjson.com/data-models/foreign-data/) fornece nome e faceName associados ao cartão. AvisoMIT incluído noAPK. FonteAtomicCardsSHA256 `6f5a72943e6dfda97d12988bf071aa2540e8b526b264a98edf3d16c40b38231c`. MetadadosEN são conferidos no bulkScryfall local de15/10. Duas correçõesPT verificadas em imagens oficiais continuam em data/printed_names/verified_corrections.json.

Gerar com tools/build_printed_names.py --atomic ARQUIVO_ATOMIC_XZ --scryfall BULK_JSONL_GZ --corrections data/printed_names/verified_corrections.json --compact --output assets/catalogs/printed_names_024.json. Dados brutos/imagens/chaves permanecem fora doGit. O formato2 compartilha nomeEN/OracleID entre aliases; carregamento é reutilizado durante a sessão e evita trabalho de normalizaçãoKana em nomes que não precisam dele.

## Validação e entrega

251 testes Flutter aprovados (um corpus opt-in não executado), cinco testes Python aprovados e flutter analyze sem problemas. Os dois APKs ARM64 foram conferidos: versão 0.1.24/code2025, asset024 idêntico ao fonte, licença MIT incluída e assinatura original. APK normal:39.066.500 bytes; diagnóstico:39.132.036 bytes. Hashes em SHA256_024.txt na Release. Diagnóstico024 instalado no S22 SM-S901E por atualização-r, Success; versão/code conferidos e firstInstallTime de07/10 preservado. Reteste físico pendente. O teste de conversão cobre nomes oficiais deLightningBolt em11idiomas, acentos entre cartas diferentes, títulos baixos/multilinha, nomes desconhecidos/ambíguos, edição indisponível e persistência real do fluxo de scanner com OCR simuladoPT. Registros de aparelho ficam privados fora doGit. Não afirmar que todos os errosPT físicos foram reproduzidos; faltam exemplos identificados do lote relatado.

Atualização0.1.24/code2025 com a chave original. Não requer copiar nada novo noCasaOS. Reteste físico necessário para OCR e edição; conversão correta de um nome conhecido não torna uma edição incerta confirmada.

Publicação concluída: código compilado em `3dcc0af5948b9492539894d36650934ebf601129`, tag `v0.1.24` e main enviadas sem force. [Release024](http://192.168.15.4:3000/skity/card-scan/releases/tag/v0.1.24) conferida pela interface: APKs ARM64 normal/diagnóstico (37MiB cada), SHA256_024.txt (198B), fontesZIP/TAR automáticas. Pré-lançamento até o reteste físico; logs brutos privados não publicados.
