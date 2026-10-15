# Publicação obrigatória de versões

Regra solicitada pelo usuário em 15/10/2026: cada nova versão do MTG Vault deve ser atualizada no repositório privado skity/card-scan. A entrega inclui código e APKs; manter apenas arquivos no notebook não conclui a publicação.

1. Preservar checkpoint/base e chave; conferir versão em pubspec, versionCode, assinatura e compatibilidade de atualização. Executar validações proporcionais à mudança e documentar limites dos resultados.
2. Gerar APK ARM64 normal e diagnóstico quando pertinente. Preservar ambos e os hashes SHA256 antes de outra compilação.
3. Atualizar README, notas, cronograma/TODO e checkpoint. Auditar o conteúdo Git: sem keystore, credenciais, local.properties, SDK/cache, APK/ZIP ou logs brutos de aparelho.
4. Conferir a main remota e integrar alterações existentes sem sobrescrever histórico. Commitar o código final, criar tag vX.Y.Z no commit correspondente e enviar main e tag sem force push. Mudanças posteriores de documentação podem ter commit próprio; mudanças de código após build exigem nova validação e compilação.
5. Criar Release na tag, com versão, mudanças, validações e limites. Usar pré-lançamento enquanto a validação física estiver pendente. Anexar APKs e arquivo de hashes; fontes ZIP/TAR são geradas pelo Forgejo sem a chave privada.
6. Conferir HEAD/tag remotos e página da Release com anexos, nomes e tamanhos. Registrar URL e commit no checkpoint local. Só então comunicar a versão como publicada.

Destino autorizado: http://192.168.15.4:3000/skity/card-scan ; clone SSH configurado localmente. Manter o repositório privado e as permissões existentes. Falta de conexão/autenticação deve ser informada como pendência, sem contornar segurança nem solicitar segredos no chat.
