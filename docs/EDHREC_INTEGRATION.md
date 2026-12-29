# Integração EDHREC e Plano de Manutenção (MTG Vault)

## 1. Como funciona hoje
- **Serviço ([edhrec_service.dart](file:///home/skity/.gemini/antigravity/scratch/mtg-vault/lib/domain/edhrec_service.dart)):** consulta os endpoints JSON públicos do EDHREC (`https://json.edhrec.com/pages/commanders/<slug>.json` e `https://json.edhrec.com/pages/cards/<slug>.json`). No Android/desktop faz requisição direta; na Web passa por `/proxy/deck` do `sync_server` enviando `Authorization: Bearer <token>`.
- **Interface ([edhrec_recommendations_tab.dart](file:///home/skity/.gemini/antigravity/scratch/mtg-vault/lib/features/decks/edhrec_recommendations_tab.dart)):** detecta automaticamente os comandantes do deck (ou criaturas/planeswalkers lendários candidatos), oferece filtros em português (`Geral`, `Econômico`, `Caro` e temas), traduz os cabeçalhos padrão de seção para PT-BR (`translateSectionHeader`) e permite adicionar cartas direto ao deck.

---

## 2. Plano para Manter a Integração Atualizada

Como o `json.edhrec.com` não é uma API pública versionada, o contrato pode mudar sem aviso. O plano de manutenção segue quatro pilares:

1. **Parsing Defensivo + Fallbacks (já ativo e a manter):**
   - Ler múltiplos caminhos possíveis no JSON (`container.json_dict.cardlists`, `cardviews` ou `cards`, `sanitized` ou `sanitized_wo`) e nunca quebrar se um campo opcional mudar.
   - `translateSectionHeader` mantém fallback para o texto original caso o EDHREC crie uma seção nova não mapeada.

2. **Testes de Contrato com Fixtures Reais (`test/edhrec_recommendations_test.dart`):**
   - Manter fixtures JSON representativas de respostas reais do EDHREC (comandante normal, comandante parceiro, página de carta, página de tema/budget) no teste unitário.
   - Sempre que o app falhar ao carregar uma página no celular, capturar 1 amostra do JSON retornado e transformar em novo caso de regressão antes de corrigir o parser.

3. **Cache e Proxy Centralizado no `sync_server` (`deploy/sync_server/server.py`):**
   - Na Web (ou como fallback se o EDHREC limitar User-Agent mobile), o endpoint `/proxy/deck` (protegido por `Bearer`) centraliza as chamadas em `ALLOWED_DECK_PROXY_HOSTS`.
   - **Melhoria futura recomendada:** adicionar cache em memória/SQLite com TTL curto (ex.: 6h–12h) no `/proxy/deck` para respostas de `json.edhrec.com`, reduzindo latência e evitando bloqueios por excesso de requisições.

4. **Monitoramento Leve de Mudança de Schema:**
   - Se `parsePageJson` retornar `sections.isEmpty` em uma resposta HTTP 200 (sinal clássico de mudança no formato do JSON do EDHREC), registrar log de diagnóstico claro com as chaves raiz recebidas para atualização rápida do parser e do mapa `_sectionHeaderPtBr`.
