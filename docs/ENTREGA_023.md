# MTG Vault 0.1.23 — cópias durante a leitura e foil na seleção

O usuário não conseguia tocar em “+1 cópia igual” porque uma nova tentativa de identificação deixava o botão cinza. A ação e o botão compartilhavam o bloqueio `_busy` do OCR, mesmo quando a última carta já estava guardada. Também foi solicitada uma ação foil para todas as cartas selecionadas.

## Comportamento

- “+1 cópia igual” fica disponível enquanto a câmera identifica, desde que exista uma última leitura com impressão/acabamento válidos e o scanner esteja ativo. Copia exatamente a leitura exibida ao tocar, incluindo edição, idioma, acabamento, condição e pendências. Não adivinha a carta atualmente diante da câmera.
- O toque invalida a tentativa concorrente. O reconhecimento nativo pode terminar sua execução, mas seu resultado fica descartado; isso evita uma carta extra além da cópia solicitada. A gravação da cópia tem bloqueio próprio e não libera o bloqueio do OCR ainda em andamento. O botão só fica temporariamente indisponível durante a gravação da própria cópia.
- Beep da cópia ocorre depois de persistir, independentemente do OCR; falha não apita. Pausa/saída invalida gravação atrasada como antes. “Desfazer” continua disponível. Ações de revisão/reset e nova captura não disputam a gravação da cópia.
- Na revisão da sessão: selecionar as caixas desejadas ou usar “Selecionar todas”; depois tocar em “Marcar N como foil”. “Selecionar todas” respeita o filtro “Somente pendentes”. “Limpar seleção” desmarca as leituras visíveis.
- Foil normal aplica apenas à seleção e desmarca etched. Mantém impressão, idioma, condição, foto e motivos pendentes de edição/reimpressão. A transação guarda todo o lote de alterações ou nenhuma alteração; não adiciona à coleção antes de confirmar a sessão.
- Se alguma impressão não aceitar foil normal ou ainda não tiver edição escolhida, nada muda. O diálogo identifica número e nome de cada leitura incompatível para escolher outra impressão ou retirá-la da seleção. Não troca edição automaticamente e não trata etched como foil normal.

Nenhuma migração de banco, substituição de biblioteca ou alteração do reconhecimento de nomes/variantes/modelos/foco da022. Assinatura e applicationId preservados. Não requer atualização noCasaOS.

## Validação

Novos testes exercitam cópia comOCRretido, persistência sem esperar oOCR, bloqueio de segundo toque durante gravação, falha de disco sembeep, descarte doOCRatrasado, foil sobre seleção inteira/parcial, filtro de pendências, preservação de idioma/condição/edição, incompatibilidade identificada e falha da transação. Regressões anteriores cobrem pausa/desfazer e rollbackSQLite. **235 testes Flutter aprovados**, um corpus opt-in não executado, e análise sem problemas. Nenhum novo ensaio nativo necessário nesta alteração de fluxo/interface; motores e modelos da022 preservados.

## Entrega e limites

APKs ARM64 normal e diagnóstico0.1.23/code2024, chaveoriginal. O S22 não apareceu noUSB na checagem desta entrega; instalação e teste físico pendentes. Não afirmar instalação ou melhoria de tempo físico com base no teste simulado. Repositório e Release devem seguir PUBLICACAO_VERSOES.md; o acesso ao navegador voltou em16/10 e permite publicar os anexos pela interface normal.

APKs verificados: applicationId `br.com.henrique.mtg_vault`, versão0.1.23/code2024, ARM64, certificadoSHA256 `298b88ae2a5a8edf634ce19cffdf1656633ab60699ebae39f7261564d3642397`. Chaveoriginal conferida porhash; nenhumsegredo nosAPKs/fontes. Normal38.536.572bytes/SHA256 `af3ae842aee177d2cfc920526b678813dce2a47701d47a82cbdce76c1178fafa`; diagnóstico38.602.108bytes/SHA256 `eb62e48e522123186c4af667ed155d8108e9fe91ec369b34f1b92ab48a34c61b`.

Publicação16/10/2026 concluída: main e tagv0.1.23 no código `d278426965a1883a51855a046a643424edba8a98`, conferidos noGitremoto. Releasepré-lançamento publicada pela interface normal, URLhttp://192.168.15.4:3000/skity/card-scan/releases/tag/v0.1.23. Página conferida: tag/commit corretos, APKnormal e diagnóstico37MiB cada, SHA256_023.txt198bytes, fontes automáticasZIP/TAR. Os arquivos enviados foram osAPKs locais de38.536.572/38.602.108bytes verificados acima. Prova visual salva na entrega local `release_023.jpg`; não versionar APKs ou captura. A documentação posterior à tag não altera o código compilado. Também resolvida a publicação022que estava bloqueada; as versões históricas018–021 conservam suas pendências registradas e não foram declaradas publicadas nesta entrega.
