# MTG Referências no CasaOS

Serviço separado do Forgejo. Usa Nginx oficial para servir imagens públicas e pacotes do MTG Vault na rede local. O Forgejo continua na porta3000; o novo serviço usará8088. O endereço192.168.15.4 foi confirmado pelo usuário. O serviço só lê sua pasta de conteúdo; não monta o socket Docker nem pastas do Forgejo.

## Instalação concreta

1. No aplicativo Files do CasaOS, crie `/DATA/AppData/mtg-references`. Envie o conteúdo deste kit: a pasta `public`, `default.conf` e `docker-compose.yml`. **O arquivo default.conf deve ser arquivo, não pasta**, e `public/index.html` deve existir antes de instalar.
2. CasaOS → `+` ao lado de App → **Instalar um aplicativo personalizado** → ícone de importação no topo → **Docker Compose**. Importe `docker-compose.yml`. Confira pastas, endereço192.168.15.4 e porta8088; se já estiver ocupada, escolha outra e atualize ambos os campos de porta/UI. Instale como **MTG Referências**.
3. Abra `http://192.168.15.4:8088/health` (deve retornar `ok`) e `http://192.168.15.4:8088/`. Confira uma imagem e baixe o catálogo. Isso exige que o celular esteja na mesma rede ou VPN doméstica.
4. No app0.1.17, o catálogo inicial já está embarcado. Para atualizar: baixe o JSON pelo navegador do celular e use Scanner → configurações → Catálogo e pacotes de referência → Importar pacote. A importação precisa de internet para conferir completude oficial; depois, a cobertura verificada pode resolver identidades sem rede por até7dias da criação. Catálogo vencido ainda sugere imagens; a decisão de impressão volta à consulta oficial.

O serviço não abre porta no roteador. Para acesso pela internet, definir domínio/HTTPS ou VPN é uma decisão separada. Não desative as proteções Android para aceitar HTTP; este primeiro fluxo baixa pelo navegador e importa arquivo. O app não consulta automaticamente este endereço nem envia fotos para o servidor.

## Atualização e expansão

O kit inicial cobre20identidades/59impressõesEN/70referências. Não são20 cartas físicas confirmadas: a seleção vem dos nomes observados no teste e inclui todas as impressões em inglês dessas identidades. A imagem original fica no servidor, o descritor compacto no app. Não baixar a coleção inteira para o celular.

Na raiz do repositório, preparar pacote por edição (exige Python3/Pillow e internet):

```bash
python3 tools/build_local_catalog.py --sets ltr --cache /caminho/cache --output /caminho/ltr.json --version ltr-AAAAMMDD
python3 tools/export_reference_server.py --package /caminho/ltr.json --cache /caminho/cache --output /caminho/kit
```

Limites atuais:32MiB de catálogo/10000impressões/10000referências por pacote. A preparação deve falhar se exceder os limites; dividir cobertura nesses casos. O app substitui um pacote ativo, sem fundir pacotes. Publique imagens e JSON em nomes novos, atualize `manifest.json` por último; mantenha a versão anterior até validar. O manifesto inclui tamanho/SHA256 de cada arquivo. Não colocar chave de assinatura, backups do app, tokens ou fotos particulares em `public`.

Fontes de implantação: https://hub.docker.com/_/nginx e https://github.com/IceWhaleTech/CasaOS-AppStore/blob/main/docs/specs/compose-and-x-casaos.md . O Compose foi preparado para importação; verificar sintaxe/configuração no host Docker antes de considerar o serviço implantado. A etiqueta `stable-alpine` acompanha o canal estável oficial; registrar o digest da imagem instalada ao validar no servidor.
