# Retomada da entrega0.1.15

Este código corresponde à versão0.1.15+16, APKversionCode2016. Ler primeiro docs/CHECKPOINT_RELEASE_015.md, docs/ENTREGA_015.md e docs/PLANO_ACAO_MTG_VAULT.md. Alguns checkpoints numéricos antigos descrevem0.1.5/0.1.8; o maior número de arquivo não determina versão mais recente. Código/assinatura do aplicativo local devem ser preservados; não substituir por ZIP0.1.9.

Na máquina de trabalho atual, raiz:retomada/mtg_vault no espelho do projeto. Ferramentas emretomada/toolchains, ativaçãoativar_ambiente.sh. Para outro Linux, usar tools/setup_mtg_linux.py com--project apontando à raiz real deste app. local.properties e caches de build não estão noZIP. Flutter3.44.9/Dart3.12.2/JDK17/SDK36 são as versões de referência. Preservar android/app/development.keystore; não gerar outra chave.

APKsnormal/diagnóstico têm mesmo applicationId/versão/assinatura; atualizar sem desinstalar/limpardados. MTG_DIAGNOSTICS=true habilita logs; MTG_LEGACY_FOOTER=true ativa o rodapé antigo paraA/B, mantendo lógica de reconhecimento/revisão. Na versão padrão o preparo otimizado tem igualdade de pixels/JPEG nas regressões, mas retesteS22 permanece necessário.

Primeira entrega concluídaemLinux: pendências/motivos/filtro/ações, preview, pressupostoENautoscans, faces/aliases, unicidade global verificada, rodapé otimizado e coletaUSBresiliente. Catálogo compacto/motorvisualantesOCR/servidordedistribuição ainda são etapas seguintes. Trabalho semsubagentes. sources do projeto espelhado são readonly. Antes de operações longas, salvar checkpoint/snapshot.
