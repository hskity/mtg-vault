# Biblioteca ampliada — MTG Vault0.1.18

O serviçoNginx já existente continua na porta8088. Nenhuma alteração noForgejo ou SSH é necessária. A nova pasta `biblioteca` fica dentro de `public`, preservando o pacote017 existente.

## Colocar os arquivos no servidor pelo Files

1. No notebook, extraia `MTG_Biblioteca_018_Servidor.zip`. A pasta resultante chama-se `biblioteca`.
2. CasaOS → Files → DATA → AppData → mtg-references → public.
3. Carregar ou criar → Upload de pasta. Selecione a pasta `biblioteca` extraída no notebook. Espere terminar o envio. O caminho final é `/DATA/AppData/mtg-references/public/biblioteca`.
4. Abra `http://192.168.15.4:8088/biblioteca/`. A página mostra a cobertura. `channel.json` é o canal assinado; `catalogs` contém índices compactos e `images` contém as referênciasJPEG. Imagens completas não vão para o celular.
5. No app0.1.18: Scanner → Ajustes → Catálogo e pacotes de referência → **Verificar e atualizar pelo servidor**. Endereço padrão: `http://192.168.15.4:8088/biblioteca/`. Coleções e rascunhos são preservados. Download/cancelamento falho conserva o conjunto ativo anterior.

Não é necessário extrairZIP no CasaOS nem instalar ComposeToolbox. O aplicativo só precisa dos índices para reconhecer: se desejar enviar em duas partes, primeiro crie `biblioteca` e envie `catalogs`, `channel.json`, `coverage.json` e `index.html`; depois envie `images` dentro dela. Aguarde todos os índices antes de atualizar o app. As imagensJPEG no servidor são arquivo de referências/preparação; esta versão não buscaJPEG remoto por captura.

## Cobertura e comportamento

Período inicial:15/10/2024–15/10/2026, ENpaper, semSecretLair/SLX/SLС, impressões promocionais, tokens e produtos comemorativos/funny. Inclui variantes de produtos regulares. A seleção oficial contém12011impressões, com12245imagens (234impressões de duas faces). Metadados de35604impressões históricas de7168identidades permitem conferir reimpressões fora do período. Essas imagens antigas não são baixadas para o servidor. Contagens finais/tamanhos no `coverage.json` do pacote.

O catálogo017 embarcado/importado também é mantido. O índice só sugere candidatos; OCR confirma o título, e a impressão básica assumida continua explícita. A assinatura do canal garante que o arquivo foi preparado com a chave deste projeto; não mede a precisão visual. Confiança de completude é temporária: após a validade, o índice ainda sugere referências, mas o app volta à consulta oficial para decidir impressão. Atualizações são acionadas pelo botão, fora da captura. Não há upload de fotos ou download em segundo plano.

## Preparar atualizações futuras

Na raiz do código, com Python3/Pillow/cryptography instalados:

```bash
python3 tools/build_catalog_channel.py --start AAAA-MM-DD --end AAAA-MM-DD --work /caminho/cache --output /caminho/biblioteca --key /caminho/privado/catalog-ed25519.key
```

A chave de catálogo é separada da chaveAndroid e fica fora doGit e da pasta pública. Preservá-la privadamente: seu par público está noapp. Trocar a chave exige nova versão doapp. Não enviar a chave para o serviçoNginx.

A ferramenta usa seleção paginada oficial e snapshotglobalScryfall para os metadados; interrompe a preparação se os dados não forem completos ou excederem os limites. OsJPEG/vetores são reutilizados quando a URL oficial da imagem não mudou. Pacotes são divididos por grupos de identidade, mantendo todas as impressões de uma identidade juntas; o recorte visual continua definido por período/produto. Essa divisão permite verificar unicidade, sem presumir que uma edição contém a história completa da carta.

Publicar objetos novos antes de trocar `channel.json`. O app confere assinaturaEd25519, hash, tamanho, versão e limites; troca um único ponteiro do conjunto após validar todos os arquivos. Pacotes já presentes com mesmo hash não são baixados novamente. Depois do sucesso, objetos antigos são removidos do cache do aparelho. Para a próxima atualização de catálogo não é preciso recompilar oAPK, desde que formato/chave sejam os mesmos.

Limites de proteção atuais:32MiBporarquivo/10000impressõesporpacote;128pacotes,120000registros deimpressão e40000referências no conjunto;32MiBdearquivoscompactados/128MiBdescompactados por conjunto. A troca pode guardar temporariamente o conjunto anterior e o novo. São limites próprios do catálogo, não limite doAndroid nem orçamento total de coleções/cache de imagens. O espaço real medido e o comportamento noS22 devem orientar próximas ampliações.

Se o ícone doCasaOS continuar abrindo a página do pacote017, use o endereço completo `/biblioteca/` acima. Opcionalmente ajuste o caminhoWebUI do aplicativoMTGReferências para `/biblioteca/`; isso não altera o serviço nem os dados.
