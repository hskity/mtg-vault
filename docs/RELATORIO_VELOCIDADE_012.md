# MTG Vault 0.1.12 — velocidade e tela acordada

## O que existia e o que mudou
Os três perfis já estavam conectados ao OCR e ao resolvedor na 0.1.11: Rápido dispensava reforço do rodapé e pesquisa mais ampla, Equilibrado usava reforço seletivo e Rigoroso exigia mais evidência. Isso não comprovava uma diferença perceptível no S22: a preparação da foto era comum, o modo não ficava destacado/salvo e o Equilibrado consultava reimpressões antes de liberar a próxima carta.

Nesta versão, crop JPEG, amostra de qualidade e miniatura são preparados em uma única decodificação fora da interface. A foto original continua em veryHigh; a largura da entrada OCR tem limites 1100/1400/1800 px para Rápido/Equilibrado/Rigoroso, sem recortar mais o rodapé. Uma foto menor que o limite mantém sua dimensão. O polling automático passa de 400 para 200 ms; as exigências de estabilidade existentes 240 ms Na mão/800 ms Alta precisão continuam.

O botão **Modo** exibe e troca o perfil, que fica salvo. No Equilibrado, nome/edição/número concordantes com dados atuais liberam a próxima carta após guardar a leitura, antes da consulta de reimpressões. No Rápido e nos resultados de edições locais também há conferência pendente. A marca persistida `needs_print_check` impede confirmação do lote até consulta na revisão ou escolha explícita de edição. A consulta na revisão agrupa cópias da mesma impressão, conserva pendência em erro/cancelamento/dados vencidos e exige escolha quando existem alternativas. O Rigoroso mantém essa consulta durante a leitura.

**Tela acordada:** o scanner ativo usa a janela Android com FLAG_KEEP_SCREEN_ON. Ao pausar, entrar em revisão/configuração/escolha de modo, sair ou colocar o app em segundo plano, libera a tela. Sem nova permissão de wake lock e sem dependência adicional. Referência oficial: https://developer.android.com/develop/background-work/background-tasks/awake/screen-on .

## Fatos, hipóteses e metas
**Fatos do código:** custos de preparação redundantes removidos e uma consulta de reimpressões retirada do caminho completo do Equilibrado. Nenhum limite de 16 cartas adicionado e nenhuma afirmação de vazamento de memória. Base 0.1.11 arquivada antes das alterações, schema SQLite v5, dados de coleção, chave e applicationId preservados.
**Medições Linux:** resultados finais abaixo; benchmark de preparação usa a mesma foto sintética 1600×2200, mesmo guia/crop 1400×1925, 8 pares de amostras. Compara crop→descrição→miniatura da preparação anterior com preparação única. Exclui câmera, OCR nativo, rede e liberação CameraX. Na 0.1.11 a descrição de qualidade se sobrepunha ao OCR nativo; portanto a economia somada de CPU de imagens NÃO equivale a uma redução igual do tempo até beep. Valores variam com execução concorrente/aquecimento/JIT. Benchmark dos modos usa 30 leituras OCR pré-geradas por modo e atraso de API simulado 4 ms; não mede cartas reais nem precisão.
**Hipóteses:** a redução de CPU, do volume enviado ao OCR e de consultas síncronas pode melhorar cadência e sustentação em sessões longas. A qualidade de OCR com entrada menor precisa ser avaliada com fotos/câmera reais.
**Metas pendentes no S22:** medir tempo guia→beep e liberação da próxima carta, início/meio/fim de 100+ leituras com o mesmo lote, rede/iluminação equivalentes, precisão de impressão e temperatura; conferir suspensão da tela e retorno de pausa/segundo plano. Não há validação física sem aparelho conectado.

## Instalação
Atualize com o APK ARM64 desta entrega mantendo o app instalado. A assinatura é a mesma da entrega 0.1.11. Fontes incluem testes, documentação e a chave preservada; guarde o pacote em local privado.

## Resultados finais

0.1.12+13, versionCode 2013, br.com.henrique.mtg_vault, ARM64 exclusivo, min24/target36.
113 testes aprovados, 4 testes/benchmarks isolados aprovados; análise sem issues.
APK: 33167315 bytes; SHA256 b122f94ca48f8f99f323ba3caafe3466436484b353aa48b970c041157fd5a478.
Assinatura v2 válida, certificado SHA256 298b88ae2a5a8edf634ce19cffdf1656633ab60699ebae39f7261564d3642397; chave idêntica à base 0.1.11.
Schema SQLite v5, pubspec.lock e applicationId preservados.
Plugins câmera/SQLite/OCR e registradores ML Kit presentes no DEX da compilação atual.
Canal Android screen_awake e setEnabled presentes no DEX.
Preparação de imagens Linux: mediana 1410.2→769.9ms, redução 45.4%; p95 1661.7→884.0ms. 8 pares, mesma foto/guia, sem câmera/OCR/rede.
Nenhum teste físico de cadência/precisão/tela/temperatura no S22; aparelhos listados em devices_012.log.

Consultas simuladas para 30 leituras OCR por perfil: fast: 30, balanced: 30, rigorous: 40. Variação de latência das amostras curtas não comprova uma ordenação de velocidade entre modos.
