# MTG Vault 0.1.31 — base Star Trek

Fonte: páginas completas da API oficial do Scryfall capturadas em **13/11/2026**, sem excluir coleções por data de lançamento futura. A montagem final reutilizou essas páginas após a API limitar consultas adicionais. IDs únicos, totais por página e integridade foram conferidos.

| Conjunto | Números de impressão | Registros por idioma | EN no pacote local |
|---|---:|---:|---:|
| TRK | 586 | 2.866 | 576 |
| TRC | 556 | 2.662 | 556 |
| SDS | 30 | 180 | 30 |

São **5.708 registros por idioma**, correspondentes a 1.172 números de impressão. O carregador local conserva seu contrato em inglês, com 1.162 impressões. O snapshot distribuível também guarda traduções e os conjuntos relacionados de tokens e arte. A cobertura disponível varia entre DE, ES, FR, IT, JA e TLH; PT, ZHS, ZHT e promos de pré-release separadas não aparecem nesse snapshot físico. [Cobertura por idioma](catalog/031/coverage.json).

O índice passa a 289.840 títulos/aliases: **2.426 novos** em relação à versão 024. Ambiguidades reais são preservadas. [Amostras presentes nos assets](catalog/031/sample_checks.json). Não se afirma histórico global completo de reimpressões, novas referências visuais ou melhoria do modelo OCR.

O app mescla a base inicial, o suplemento e os arquivos válidos já baixados. Pacotes antigos não escondem os novos conjuntos; uma impressão nova invalida uma prova antiga de unicidade quando necessário. Não há migração ou limpeza de coleções, rascunhos ou correções pessoais.

**Validação:** análise limpa. Na suíte completa, 291 testes passaram e dois de temporização falharam sob execução paralela; os arquivos correspondentes foram reexecutados isoladamente e seus nove testes passaram, incluindo os dois que falharam. Dois testes opt-in permaneceram ignorados. Nenhum desempenho físico é inferido desses testes.

**Estado:** dados integrados e validação concluída; APK em compilação. A instalação comprovada no S22 continua sendo a 0.1.30 de 06/11. O aparelho não foi reinstalado nesta retomada.

O pacote local `MTG_Vault_Catalogo_031.zip` contém dados e hashes, sem chaves nem fotos pessoais. O script `deploy_catalog_031.sh` publica uma pasta datada nova no CasaOS e recusa sobrescrever um destino existente. Não substitui o canal assinado `channel.json`, nem altera NGINX, serviços, permissões ou portas. A implantação remota ainda depende do acesso administrativo ao CasaOS; não é declarada concluída.

Fontes: [TRK](https://api.scryfall.com/sets/trk), [TRC](https://api.scryfall.com/sets/trc), [SDS](https://api.scryfall.com/sets/sds), [Wizards](https://magic.wizards.com/en/news/feature/collecting-star-trek).
