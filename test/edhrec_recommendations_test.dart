import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mtg_vault/core/app_theme.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/domain/collection_card.dart';
import 'package:mtg_vault/domain/deck.dart';
import 'package:mtg_vault/domain/deck_url_importer.dart';
import 'package:mtg_vault/domain/edhrec_service.dart';
import 'package:mtg_vault/features/decks/deck_builder_screen.dart';
import 'package:mtg_vault/features/decks/edhrec_recommendations_tab.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Finder _edhrecVerticalScrollable() => find.descendant(
  of: find.byType(EdhrecRecommendationsTab),
  matching: find.byWidgetPredicate(
    (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
  ),
);

Future<void> _scrollEdhrecTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    250,
    scrollable: _edhrecVerticalScrollable(),
  );
  await _settleAsync(tester);
}

Future<void> _settleAsync(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 60; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump(const Duration(milliseconds: 50));
    if (find.byType(LinearProgressIndicator).evaluate().isEmpty &&
        find.byType(CircularProgressIndicator).evaluate().isEmpty) {
      break;
    }
  }
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await tester.pumpAndSettle();
}

Map<String, dynamic> _scryfallCardJson({
  required String id,
  required String name,
  String setCode = 'cmm',
  String collectorNumber = '1',
  String typeLine = 'Artifact',
  String oracleText = '',
}) => {
  'id': id,
  'oracle_id': '00000000-0000-0000-0000-${id.substring(0, 12)}',
  'name': name,
  'set': setCode,
  'set_name': setCode.toUpperCase(),
  'collector_number': collectorNumber,
  'lang': 'en',
  'type_line': typeLine,
  'oracle_text': oracleText,
  'mana_cost': '{1}',
  'cmc': 1.0,
  'colors': const <String>[],
  'color_identity': const <String>[],
  'games': const ['paper'],
  'finishes': const ['nonfoil', 'foil'],
};

http.Response _jsonResponse(Object payload, [int statusCode = 200]) =>
    http.Response.bytes(
      utf8.encode(jsonEncode(payload)),
      statusCode,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

ScryfallClient _buildMockScryfall(
  CollectionStore store,
  List<Map<String, dynamic>> cards,
) {
  return ScryfallClient(
    cache: store,
    client: MockClient((request) async {
      final path = request.url.path;
      if (path.startsWith('/cards/') &&
          path != '/cards/search' &&
          path != '/cards/named') {
        final id = path.split('/').last.toLowerCase();
        for (final c in cards) {
          if ((c['id'] as String).toLowerCase() == id) {
            return _jsonResponse(c);
          }
        }
        return _jsonResponse({}, 404);
      }
      if (path == '/cards/search') {
        final q = (request.url.queryParameters['q'] ?? '').toLowerCase();
        final matches = cards.where((c) {
          final name = (c['name'] as String).toLowerCase();
          return q.contains(name);
        }).toList();
        return _jsonResponse({'data': matches, 'has_more': false});
      }
      if (path == '/cards/named') {
        final fuzzy = (request.url.queryParameters['fuzzy'] ?? '').toLowerCase();
        for (final c in cards) {
          if ((c['name'] as String).toLowerCase() == fuzzy) {
            return _jsonResponse(c);
          }
        }
      }
      return _jsonResponse({}, 404);
    }),
  );
}

Map<String, dynamic> _sampleEdhrecJson({
  String header = "Atraxa, Praetors' Voice",
  List<Map<String, dynamic>>? tagCounts,
  List<Map<String, dynamic>>? cardlists,
}) => {
  'header': header,
  'tag_counts':
      tagCounts ??
      [
        {'slug': 'tokens', 'label': 'Tokens', 'count': 601},
        {'slug': 'superfriends', 'label': 'Superfriends', 'count': 1240},
      ],
  'container': {
    'json_dict': {
      'cardlists':
          cardlists ??
          [
            {
              'header': 'High Synergy Cards',
              'tag': 'highsynergycards',
              'cardviews': [
                {
                  'name': 'Doubling Season',
                  'sanitized': 'doubling-season',
                  'id': '11111111-1111-1111-1111-111111111111',
                  'synergy': 0.649,
                  'num_decks': 790,
                  'potential_decks': 1000,
                },
                {
                  'name': 'Esika, God of the Tree',
                  'sanitized': 'esika-god-of-the-tree',
                  'id': '22222222-2222-2222-2222-222222222222',
                  'synergy': 0.41,
                  'num_decks': 400,
                  'potential_decks': 1000,
                },
              ],
            },
            {
              'header': 'Top Cards',
              'tag': 'topcards',
              'cardviews': [
                {
                  'name': 'Sol Ring',
                  'sanitized': 'sol-ring',
                  'id': '33333333-3333-3333-3333-333333333333',
                  'synergy': 0.05,
                  'num_decks': 850,
                  'potential_decks': 1000,
                },
                {
                  'name': 'Rhystic Study',
                  'sanitized': 'rhystic-study',
                  'id': '44444444-4444-4444-4444-444444444444',
                  'synergy': 0.25,
                  'num_decks': 620,
                  'potential_decks': 1000,
                },
              ],
            },
          ],
    },
  },
};

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('EdhrecService', () {
    test('toSlug normaliza vírgulas, apóstrofos, acentos e dupla face', () {
      expect(
        EdhrecService.toSlug("Atraxa, Praetors' Voice"),
        'atraxa-praetors-voice',
      );
      expect(
        EdhrecService.toSlug('Kraum, Ludevic’s Opus'),
        'kraum-ludevics-opus',
      );
      expect(
        EdhrecService.toSlug('Esika, God of the Tree // The Prismatic Bridge'),
        'esika-god-of-the-tree',
      );
      expect(EdhrecService.toSlug('Dandân'), 'dandan');
      expect(EdhrecService.toSlug("Lim-Dûl's Vault"), 'lim-duls-vault');
      expect(EdhrecService.toSlug('Séance'), 'seance');
      expect(EdhrecService.toSlug('Áéíóú Çñ`s!'), 'aeiou-cns');
    });

    test('commanderSlug ordena parceiros alfabeticamente e deduplica', () {
      expect(
        EdhrecService.commanderSlug([
          'Tymna the Weaver',
          "Kraum, Ludevic's Opus",
        ]),
        'kraum-ludevics-opus-tymna-the-weaver',
      );
      expect(
        EdhrecService.commanderSlug([
          'Sol Ring',
          'sol ring',
          '  ',
        ]),
        'sol-ring',
      );
    });

    test('buildCommanderJsonUri e buildCardJsonUri montam endpoints corretos', () {
      expect(
        EdhrecService.buildCommanderJsonUri('atraxa-praetors-voice').toString(),
        'https://json.edhrec.com/pages/commanders/atraxa-praetors-voice.json',
      );
      expect(
        EdhrecService.buildCommanderJsonUri(
          'atraxa-praetors-voice',
          budget: EdhrecBudgetFilter.budget,
        ).toString(),
        'https://json.edhrec.com/pages/commanders/atraxa-praetors-voice/budget.json',
      );
      expect(
        EdhrecService.buildCommanderJsonUri(
          'atraxa-praetors-voice',
          budget: EdhrecBudgetFilter.expensive,
        ).toString(),
        'https://json.edhrec.com/pages/commanders/atraxa-praetors-voice/expensive.json',
      );
      expect(
        EdhrecService.buildCommanderJsonUri(
          'atraxa-praetors-voice',
          themeSlug: 'tokens',
          budget: EdhrecBudgetFilter.budget,
        ).toString(),
        'https://json.edhrec.com/pages/commanders/atraxa-praetors-voice/tokens.json',
      );
      expect(
        EdhrecService.buildCardJsonUri('sol-ring').toString(),
        'https://json.edhrec.com/pages/cards/sol-ring.json',
      );
    });

    test('parsePageJson extrai synergy, inclusionPercent, scryfallId, tag_counts e cardlists', () {
      final parsed = EdhrecService.parsePageJson(
        jsonEncode(_sampleEdhrecJson()),
        queriedSlug: 'atraxa-praetors-voice',
      );

      expect(parsed.header, "Atraxa, Praetors' Voice");
      expect(parsed.queriedSlug, 'atraxa-praetors-voice');
      expect(parsed.isCardPage, isFalse);
      expect(parsed.themes, hasLength(2));
      expect(parsed.themes.first.slug, 'superfriends');
      expect(parsed.themes.first.count, 1240);
      expect(parsed.themes[1].slug, 'tokens');
      expect(parsed.themes[1].label, 'Tokens');
      expect(parsed.themes[1].count, 601);

      expect(parsed.sections, hasLength(2));
      final firstSection = parsed.sections.first;
      expect(firstSection.header, 'High Synergy Cards');
      expect(firstSection.tag, 'highsynergycards');
      final doubling = firstSection.cards.first;
      expect(doubling.name, 'Doubling Season');
      expect(doubling.sanitizedSlug, 'doubling-season');
      expect(doubling.synergy, closeTo(0.649, 0.0001));
      expect(doubling.inclusionPercent, closeTo(0.79, 0.0001));
      expect(
        doubling.thumbnailUri,
        'https://cards.scryfall.io/small/front/1/1/11111111-1111-1111-1111-111111111111.jpg',
      );

      const withoutUuid = EdhrecCardRecommendation(
        name: 'Custom',
        sanitizedSlug: 'custom',
        scryfallId: 'not-a-uuid',
        sectionHeader: 'Top',
        sectionTag: 'top',
      );
      expect(withoutUuid.thumbnailUri, isNull);
    });

    test('Web proxy routing chama /proxy/deck primeiro e usa proxy padrão quando vazio', () async {
      final requestedUris = <Uri>[];
      final client = MockClient((request) async {
        requestedUris.add(request.url);
        expect(request.headers.containsKey('User-Agent'), isFalse);
        return _jsonResponse(_sampleEdhrecJson());
      });

      const service = EdhrecService();
      final result = await service.fetchCommanderRecommendations(
        ["Atraxa, Praetors' Voice"],
        useWebProxy: true,
        proxyBaseUrl: '',
        client: client,
      );

      expect(result.sections, isNotEmpty);
      expect(requestedUris, hasLength(1));
      final uri = requestedUris.single;
      expect(
        uri.toString(),
        '${DeckUrlImporter.defaultWebProxyBaseUrl}/proxy/deck?url=${Uri.encodeComponent('https://json.edhrec.com/pages/commanders/atraxa-praetors-voice.json')}',
      );
    });

    test('Modo direto (!useWebProxy) envia User-Agent e fallback de parceiro para primeiro comandante em 404', () async {
      final visited = <Uri>[];
      final client = MockClient((request) async {
        visited.add(request.url);
        expect(request.headers['User-Agent'], 'MTGVault/1.0');
        expect(request.headers['Accept'], 'application/json');
        if (request.url.path.contains('kraum-ludevics-opus-tymna-the-weaver')) {
          return _jsonResponse({'error': 'not found'}, 404);
        }
        return _jsonResponse(_sampleEdhrecJson(header: 'Tymna the Weaver'));
      });

      final service = EdhrecService(client: client, useWebProxy: false);
      final result = await service.fetchCommanderRecommendations([
        'Tymna the Weaver',
        "Kraum, Ludevic's Opus",
      ]);

      expect(visited, hasLength(2));
      expect(
        visited[0].toString(),
        'https://json.edhrec.com/pages/commanders/kraum-ludevics-opus-tymna-the-weaver.json',
      );
      expect(
        visited[1].toString(),
        'https://json.edhrec.com/pages/commanders/tymna-the-weaver.json',
      );
      expect(result.queriedSlug, 'tymna-the-weaver');
      expect(result.header, 'Tymna the Weaver');
    });

    test('fetchCardRecommendations consulta /pages/cards/<slug>.json e lança EdhrecException em erro/vazio', () async {
      final client = MockClient((request) async {
        if (request.url.path == '/pages/cards/sol-ring.json') {
          return _jsonResponse(_sampleEdhrecJson(header: 'Sol Ring'));
        }
        if (request.url.path == '/pages/cards/empty-card.json') {
          return _jsonResponse({'header': 'Empty', 'container': {'json_dict': {'cardlists': []}}});
        }
        return _jsonResponse({}, 404);
      });

      final service = EdhrecService(client: client, useWebProxy: false);
      final cardResult = await service.fetchCardRecommendations('Sol Ring');
      expect(cardResult.isCardPage, isTrue);
      expect(cardResult.header, 'Sol Ring');

      await expectLater(
        () => service.fetchCardRecommendations('Empty Card'),
        throwsA(isA<EdhrecException>()),
      );
      await expectLater(
        () => service.fetchCardRecommendations('Missing Card'),
        throwsA(isA<EdhrecException>()),
      );

      final timeoutService = EdhrecService(
        useWebProxy: false,
        client: MockClient((_) => Future<http.Response>.error(TimeoutException('timeout'))),
      );
      await expectLater(
        () => timeoutService.fetchCommanderRecommendations(['Sol Ring']),
        throwsA(
          isA<EdhrecException>().having(
            (e) => e.message,
            'message',
            contains('Tempo esgotado'),
          ),
        ),
      );
    });
  });

  group('DeckBuilderScreen EDHREC Tab', () {
    testWidgets(
      'Aba EDHREC carrega comandante, exibe métricas/badges, filtra e adiciona direto no Deck e Maybeboard sem overflow em 390x844',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final store = (await tester.runAsync(
          () => CollectionStore.open(databasePath: inMemoryDatabasePath),
        ))!;

        final scryfallCards = [
          _scryfallCardJson(
            id: '11111111-1111-1111-1111-111111111111',
            name: 'Doubling Season',
            setCode: 'cmm',
            collectorNumber: '283',
            typeLine: 'Enchantment',
          ),
          _scryfallCardJson(
            id: '44444444-4444-4444-4444-444444444444',
            name: 'Rhystic Study',
            setCode: 'woc',
            collectorNumber: '105',
            typeLine: 'Enchantment',
            oracleText: 'Whenever an opponent casts a spell, you may draw a card.',
          ),
        ];
        final api = _buildMockScryfall(store, scryfallCards);

        final requestedUrls = <String>[];
        final edhrecService = EdhrecService(
          useWebProxy: false,
          client: MockClient((request) async {
            requestedUrls.add(request.url.toString());
            if (request.url.path.endsWith('/tokens.json')) {
              return _jsonResponse(
                _sampleEdhrecJson(
                  cardlists: [
                    {
                      'header': 'Tokens Synergy',
                      'tag': 'tokens',
                      'cardviews': [
                        {
                          'name': 'Parallel Lives',
                          'sanitized': 'parallel-lives',
                          'id': '55555555-5555-5555-5555-555555555555',
                          'synergy': 0.58,
                          'num_decks': 510,
                          'potential_decks': 601,
                        },
                      ],
                    },
                  ],
                ),
              );
            }
            return _jsonResponse(_sampleEdhrecJson());
          }),
        );

        try {
          final deck = (await tester.runAsync(() async {
            final created = await store.createDeck(
              name: 'Atraxa Superfriends',
              format: DeckFormat.commander,
            );
            await store.addCardToDeck(
              DeckCard(
                deckId: created.id!,
                scryfallId: '00000000-0000-0000-0000-000000000001',
                name: "Atraxa, Praetors' Voice",
                setCode: 'cmm',
                collectorNumber: '1',
                zone: DeckZone.commander,
                primaryCategory: 'Commander',
                categories: const ['Commander'],
              ),
            );
            await store.addCardToDeck(
              DeckCard(
                deckId: created.id!,
                scryfallId: '33333333-3333-3333-3333-333333333333',
                name: 'Sol Ring',
                setCode: 'cmm',
                collectorNumber: '410',
                zone: DeckZone.mainboard,
                primaryCategory: 'Ramp',
                categories: const ['Ramp'],
              ),
            );
            await store.addCardToDeck(
              DeckCard(
                deckId: created.id!,
                scryfallId: '22222222-2222-2222-2222-222222222222',
                name: 'Esika, God of the Tree // The Prismatic Bridge',
                setCode: 'khm',
                collectorNumber: '168',
                zone: DeckZone.mainboard,
                primaryCategory: 'Creatures',
                categories: const ['Creatures'],
              ),
            );
            await store.add(
              CollectionCard(
                scryfallId: '11111111-1111-1111-1111-111111111111',
                name: 'Doubling Season',
                setCode: 'cmm',
                collectorNumber: '283',
                setName: 'Commander Masters',
                language: 'en',
                finish: CardFinish.nonfoil,
                quantity: 2,
                dateAdded: DateTime.utc(2026),
              ),
            );
            return created;
          }))!;

          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.dark,
              home: DeckBuilderScreen(
                store: store,
                api: api,
                initialDeck: deck,
                edhrecService: edhrecService,
              ),
            ),
          );
          await _settleAsync(tester);

          // Aba EDHREC está entre Maybeboard e Estatísticas, FAB visível na aba Deck
          expect(find.widgetWithText(Tab, 'EDHREC'), findsOneWidget);
          expect(find.text('Adicionar carta'), findsOneWidget);

          // Vai para a aba EDHREC
          await tester.ensureVisible(find.widgetWithText(Tab, 'EDHREC'));
          await tester.tap(find.widgetWithText(Tab, 'EDHREC'));
          await _settleAsync(tester);

          // FAB oculto na aba EDHREC
          expect(find.text('Adicionar carta'), findsNothing);

          // Comandante auto-detectado e consultado no EDHREC
          expect(
            requestedUrls,
            contains(
              'https://json.edhrec.com/pages/commanders/atraxa-praetors-voice.json',
            ),
          );
          expect(find.text("Atraxa, Praetors' Voice"), findsOneWidget);
          expect(find.text('Doubling Season'), findsOneWidget);
          expect(find.text('79% inclusão'), findsOneWidget);
          expect(find.text('+65% sinergia'), findsOneWidget);
          expect(find.text('Na coleção: 2'), findsOneWidget);
          // Esika (match pela face frontal antes de //) e Sol Ring contabilizados
          expect(find.text('No deck'), findsOneWidget);
          expect(find.text('Ocultar já no deck (2)'), findsOneWidget);

          // Rola até Sol Ring para confirmar o badge "No deck" na seção Top Cards
          await _scrollEdhrecTo(tester, find.text('Sol Ring'));
          expect(find.text('Sol Ring'), findsOneWidget);
          expect(find.text('No deck'), findsWidgets);

          // Volta para o topo da aba EDHREC
          await tester.drag(_edhrecVerticalScrollable(), const Offset(0, 600));
          await _settleAsync(tester);

          // Filtrar por "Ocultar já no deck"
          await tester.tap(find.byKey(const Key('edhrec-hide-in-deck-chip')));
          await _settleAsync(tester);
          expect(find.text('Esika, God of the Tree'), findsNothing);
          expect(find.text('Doubling Season'), findsOneWidget);
          await _scrollEdhrecTo(tester, find.text('Rhystic Study'));
          expect(find.text('Sol Ring'), findsNothing);
          expect(find.text('Rhystic Study'), findsOneWidget);

          // Volta para o topo e desmarca "Ocultar já no deck"
          await tester.drag(_edhrecVerticalScrollable(), const Offset(0, 600));
          await _settleAsync(tester);
          await tester.tap(find.byKey(const Key('edhrec-hide-in-deck-chip')));
          await _settleAsync(tester);

          // Filtro de texto + limpar pelo ícone X
          final searchField = find.widgetWithText(
            TextField,
            'Filtrar recomendações',
          );
          await tester.enterText(searchField, 'Rhystic');
          await _settleAsync(tester);
          expect(find.text('Rhystic Study'), findsOneWidget);
          expect(find.text('Doubling Season'), findsNothing);

          await tester.tap(find.byKey(const Key('edhrec-filter-clear-button')));
          await _settleAsync(tester);
          expect(find.text('Doubling Season'), findsOneWidget);

          // Filtro sem resultados e botão limpar filtro do estado vazio
          await tester.enterText(searchField, 'Inexistente');
          await _settleAsync(tester);
          expect(
            find.text('Nenhuma recomendação encontrada para "Inexistente".'),
            findsOneWidget,
          );
          await tester.tap(find.widgetWithText(OutlinedButton, 'Limpar filtro'));
          await _settleAsync(tester);
          expect(find.text('Doubling Season'), findsOneWidget);

          // Adicionar Doubling Season ao Deck (+ Deck)
          await _scrollEdhrecTo(
            tester,
            find.byKey(const Key('edhrec-add-deck-doubling-season')),
          );
          await tester.tap(
            find.byKey(const Key('edhrec-add-deck-doubling-season')),
          );
          await _settleAsync(tester);

          final cardsAfterDeckAdd = await tester.runAsync(
            () => store.deckCards(deck.id!),
          );
          expect(
            cardsAfterDeckAdd!.any(
              (c) =>
                  c.name == 'Doubling Season' && c.zone == DeckZone.mainboard,
            ),
            isTrue,
          );
          final doublingCard = find.ancestor(
            of: find.text('Doubling Season'),
            matching: find.byType(Card),
          );
          expect(
            find.descendant(of: doublingCard, matching: find.text('No deck')),
            findsOneWidget,
          );

          // Adicionar Rhystic Study ao Maybeboard (+ Maybe)
          await _scrollEdhrecTo(
            tester,
            find.byKey(const Key('edhrec-add-maybe-rhystic-study')),
          );
          await tester.tap(
            find.byKey(const Key('edhrec-add-maybe-rhystic-study')),
          );
          await _settleAsync(tester);

          final cardsAfterMaybeAdd = await tester.runAsync(
            () => store.deckCards(deck.id!),
          );
          expect(
            cardsAfterMaybeAdd!.any(
              (c) =>
                  c.name == 'Rhystic Study' && c.zone == DeckZone.maybeboard,
            ),
            isTrue,
          );
          final rhysticCard = find.ancestor(
            of: find.text('Rhystic Study'),
            matching: find.byType(Card),
          );
          expect(
            find.descendant(
              of: rhysticCard,
              matching: find.text('No Maybeboard'),
            ),
            findsOneWidget,
          );

          // Volta para o topo, confirma contagem atualizada e seleciona tema ("Tokens (601)") -> /tokens.json
          await tester.drag(_edhrecVerticalScrollable(), const Offset(0, 800));
          await _settleAsync(tester);
          expect(find.text('Ocultar já no deck (3)'), findsOneWidget);
          await tester.ensureVisible(find.text('Tokens (601)'));
          await tester.tap(find.text('Tokens (601)'));
          await _settleAsync(tester);

          expect(
            requestedUrls,
            contains(
              'https://json.edhrec.com/pages/commanders/atraxa-praetors-voice/tokens.json',
            ),
          );
          expect(find.text('Parallel Lives'), findsOneWidget);
          expect(tester.takeException(), isNull);
        } finally {
          api.close();
          await tester.runAsync(store.close);
        }
      },
    );

    testWidgets(
      'Deck sem comandante mostra busca manual e candidatos lendários do deck',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final store = (await tester.runAsync(
          () => CollectionStore.open(databasePath: inMemoryDatabasePath),
        ))!;
        final api = _buildMockScryfall(store, const []);

        final requestedUrls = <String>[];
        final edhrecService = EdhrecService(
          useWebProxy: false,
          client: MockClient((request) async {
            requestedUrls.add(request.url.toString());
            return _jsonResponse(
              _sampleEdhrecJson(
                header: 'Kinnan, Bonder Prodigy',
                cardlists: [
                  {
                    'header': 'High Synergy Cards',
                    'tag': 'highsynergycards',
                    'cardviews': [
                      {
                        'name': 'Basalt Monolith',
                        'sanitized': 'basalt-monolith',
                        'synergy': 0.72,
                        'num_decks': 700,
                        'potential_decks': 1000,
                      },
                    ],
                  },
                ],
              ),
            );
          }),
        );

        try {
          final deck = (await tester.runAsync(() async {
            final created = await store.createDeck(
              name: 'Sem Comandante',
              format: DeckFormat.commander,
            );
            await store.addCardToDeck(
              DeckCard(
                deckId: created.id!,
                scryfallId: 'kinnan-1',
                name: 'Kinnan, Bonder Prodigy',
                setCode: 'iko',
                collectorNumber: '192',
                zone: DeckZone.mainboard,
                primaryCategory: 'Creatures',
                categories: const ['Creatures'],
                cardJson: jsonEncode({
                  'name': 'Kinnan, Bonder Prodigy',
                  'type_line': 'Legendary Creature — Human Druid',
                }),
              ),
            );
            return created;
          }))!;

          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.dark,
              home: DeckBuilderScreen(
                store: store,
                api: api,
                initialDeck: deck,
                edhrecService: edhrecService,
              ),
            ),
          );
          await _settleAsync(tester);

          await tester.ensureVisible(find.widgetWithText(Tab, 'EDHREC'));
          await tester.tap(find.widgetWithText(Tab, 'EDHREC'));
          await _settleAsync(tester);

          expect(requestedUrls, isEmpty);
          expect(find.text('Nenhum comandante definido'), findsOneWidget);
          expect(find.text('Candidatos no deck:'), findsOneWidget);

          // Busca manual digitando comandante
          final manualField = find.widgetWithText(
            TextField,
            'Buscar comandante no EDHREC',
          );
          expect(manualField, findsOneWidget);
          await tester.enterText(manualField, 'Kinnan, Bonder Prodigy');
          await tester.tap(find.widgetWithText(FilledButton, 'Buscar'));
          await _settleAsync(tester);

          expect(
            requestedUrls,
            contains(
              'https://json.edhrec.com/pages/commanders/kinnan-bonder-prodigy.json',
            ),
          );
          expect(find.text('Basalt Monolith'), findsOneWidget);
          expect(tester.takeException(), isNull);
        } finally {
          api.close();
          await tester.runAsync(store.close);
        }
      },
    );

    test('translateSectionHeader traduz seções conhecidas e preserva novas', () {
      expect(
        EdhrecService.translateSectionHeader('High Synergy Cards'),
        'Alta Sinergia',
      );
      expect(
        EdhrecService.translateSectionHeader('game changers'),
        'Cartas Decisivas',
      );
      expect(
        EdhrecService.translateSectionHeader('Mana Artifacts'),
        'Pedras de Mana',
      );
      expect(
        EdhrecService.translateSectionHeader(''),
        'Recomendações',
      );
      expect(
        EdhrecService.translateSectionHeader('Custom Bracket Section'),
        'Custom Bracket Section',
      );
    });

    test('envia Authorization Bearer quando useWebProxy está ativo', () async {
      late http.Request capturedRequest;
      final client = MockClient((request) async {
        capturedRequest = request;
        return _jsonResponse(
          _sampleEdhrecJson(header: "Atraxa, Praetors' Voice"),
        );
      });

      final service = EdhrecService(
        client: client,
        proxyBaseUrl: 'https://sync.example.com/',
        authToken: '  jwt-token-123  ',
        useWebProxy: true,
      );

      final result = await service.fetchCommanderRecommendations([
        "Atraxa, Praetors' Voice",
      ]);

      expect(result.sections, isNotEmpty);
      expect(capturedRequest.url.origin, 'https://sync.example.com');
      expect(capturedRequest.url.path, '/proxy/deck');
      expect(
        capturedRequest.url.queryParameters['url'],
        'https://json.edhrec.com/pages/commanders/atraxa-praetors-voice.json',
      );
      expect(
        capturedRequest.headers['Authorization'],
        'Bearer jwt-token-123',
      );
    });
  });
}
