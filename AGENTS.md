# Trabalho no MTG Vault

- Preservar alterações existentes, coleções, rascunhos, applicationId e chave de assinatura. Nunca substituir o código atual por pacote antigo.
- Trabalhar sem subagentes, conforme solicitação do usuário.
- Separar fatos medidos, hipóteses e metas. Não afirmar ganho no telefone com base somente no notebook ou em testes simulados.
- Salvar checkpoint antes de operações demoradas.
- **Toda nova versão deve atualizar este repositório**: código na main, README e documentação atuais, tag correspondente ao código compilado e Release com APKs ARM64 validados e hashes. Seguir docs/PUBLICACAO_VERSOES.md. Usuário autorizou esse fluxo recorrente; não pedir confirmação rotineira para publicar no mesmo repositório privado.
- Não declarar entrega concluída enquanto faltar sincronização/publicação. Se houver impedimento externo, registrar exatamente o que falta e solicitar somente a ação necessária.
- Não versionar nem publicar chaves, credenciais, SDKs, caches, dados pessoais ou logs brutos de aparelho. APKs são anexos de Release. ZIP local de fontes pode conter keystore: não anexá-lo; usar arquivos gerados pelo Forgejo a partir da tag.
