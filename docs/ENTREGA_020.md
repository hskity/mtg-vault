# MTG Vault 0.1.20 — correção da regressão de foco019

O usuário relatou imagem claramente mais desfocada depois da019. A ação corretiva é retirar a intervenção adicional dessa versão: não tentar calibrar mais limiares sem evidência física.

## Comportamento
- Retirados FocusRecovery, pedidos de refoco por detalhe baixo e espera fixa de450ms.
- FocusMode.auto do sistema continua. Solicitação explícita de ponto/exposição somente na abertura e por toque (incluindo toque solicitado durante OCR, aplicado ao terminar). É a política da018 com serialização e proteção de ciclo devida preservadas.
- Nenhuma chamada de foco nasce do processamento de quadros. A captura só aguarda um comando explícito que ainda esteja em andamento; sem cronômetro adicional de foco.
- Avaliação de estabilidade e de troca por luminância mantém a margem periférica de12% no modo na mão; estrutura central e regras de duplicatas preservadas.
- Métricas de luminância/contraste/detalhe centrais são passivas: calculadas no diagnóstico no máximo1vez/s, sem afetar câmera ou captura. Não medem foco óptico. Eventos de foco identificam a política initial_and_manual_only.
- Catálogo018, banco, coleções, appId e chave preservados. Sem instalação limpa nem novo download obrigatório de catálogo.

## Evidência e limites
Usuário relatou regressão física019. O históricoAndroid recuperado nesta conexão não continha MTG_TRACE: não foi possível atribuir causalidade por registro, nem recuperar o teste antigo. A retirada é uma correção conservadora baseada na regressão, não prova experimental de queAFfoiaúnicacausa. Nitidez/velocidade da020 noS22 exigem reteste.

## Validação e entrega
Analyze semproblemas e208testesFlutteraprovados,1testeopt-indo corpusnãoexecutadonestaalteração. APKs em preparação; estado final registrado no checkpoint. Teste de regressão mantém fluxo de quadros com baixo detalhe por mais de5s e exige somente o comando de foco inicial. Preservados testes de serialização e saída durante comando, bordas/pilha, troca central e duplicatas.

Publicação de Release requer conferir página e anexos, além de main/tag. Navegador estava bloqueado pela verificação administrativa nas últimas tentativas; não contornar esse bloqueio.
