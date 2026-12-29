import 'dart:convert';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mtg_vault/core/app_theme.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/domain/collection_card.dart';
import 'package:mtg_vault/domain/deck.dart';
import 'package:mtg_vault/domain/edhrec_service.dart';
import 'package:mtg_vault/features/decks/deck_builder_screen.dart';
import 'package:mtg_vault/features/decks/decks_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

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

http.Response _jsonResponse(Object payload, [int statusCode = 200]) =>
    http.Response.bytes(
      utf8.encode(jsonEncode(payload)),
      statusCode,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

Map<String, dynamic> _cardJson({
  required String id,
  required String name,
  required String setCode,
  required String collectorNumber,
  required String typeLine,
  String manaCost = '{1}',
  double cmc = 1.0,
  List<String> colors = const [],
  List<String> colorIdentity = const [],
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
  'mana_cost': manaCost,
  'cmc': cmc,
  'colors': colors,
  'color_identity': colorIdentity,
  'games': const ['paper'],
  'finishes': const ['nonfoil', 'foil'],
};

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('Desktop Deck Builder UX', () {
    testWidgets(
      'DecksScreen renderiza GridView responsivo sem overflow em 1440x900 e 1280x800',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final store = (await tester.runAsync(
          () => CollectionStore.open(databasePath: inMemoryDatabasePath),
        ))!;
        final api = ScryfallClient(
          cache: store,
          client: MockClient((_) async => _jsonResponse({}, 404)),
        );

        try {
          await tester.runAsync(() async {
            final d1 = await store.createDeck(
              name: 'Atraxa Superfriends Proliferate Control',
              format: DeckFormat.commander,
              tags: ['Control', 'Planeswalkers', 'Ramp', 'Combo', 'Budget', 'cEDH'],
            );
            await store.addCardToDeck(
              DeckCard(
                deckId: d1.id!,
                scryfallId: '11111111-1111-1111-1111-111111111111',
                name: "Atraxa, Praetors' Voice",
                setCode: 'cmm',
                collectorNumber: '1',
                zone: DeckZone.commander,
                primaryCategory: 'Commander',
              ),
            );

            final d2 = await store.createDeck(
              name: 'Tymna & Thrasios Midrange',
              format: DeckFormat.commander,
              tags: ['Combo', 'cEDH'],
            );
            await store.addCardToDeck(
              DeckCard(
                deckId: d2.id!,
                scryfallId: '22222222-2222-2222-2222-222222222222',
                name: 'Tymna the Weaver',
                setCode: 'c16',
                collectorNumber: '48',
                zone: DeckZone.commander,
                primaryCategory: 'Commander',
              ),
            );
            await store.addCardToDeck(
              DeckCard(
                deckId: d2.id!,
                scryfallId: '33333333-3333-3333-3333-333333333333',
                name: 'Thrasios, Triton Hero',
                setCode: 'c16',
                collectorNumber: '46',
                zone: DeckZone.commander,
                primaryCategory: 'Commander',
              ),
            );

            await store.createDeck(
              name: 'Boros Burn Modern',
              format: DeckFormat.modern,
              tags: ['Aggro', 'Burn'],
            );
            await store.createDeck(
              name: 'Commander Sem Comandante',
              format: DeckFormat.commander,
            );
          });

          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.dark,
              home: DecksScreen(store: store, api: api),
            ),
          );
          await _settleAsync(tester);

          expect(find.byType(GridView), findsOneWidget);
          expect(
            find.text('Atraxa Superfriends Proliferate Control'),
            findsOneWidget,
          );
          expect(find.text('Tymna & Thrasios Midrange'), findsOneWidget);
          expect(find.text('Boros Burn Modern'), findsOneWidget);
          expect(find.text('Commander Sem Comandante'), findsOneWidget);

          // Verifica múltiplas colunas horizontais na primeira linha (decks ordenados por updated_at DESC)
          final firstTop = tester.getTopLeft(
            find.text('Commander Sem Comandante'),
          );
          final secondTop = tester.getTopLeft(find.text('Boros Burn Modern'));
          final thirdTop = tester.getTopLeft(
            find.text('Tymna & Thrasios Midrange'),
          );
          final fourthTop = tester.getTopLeft(
            find.text('Atraxa Superfriends Proliferate Control'),
          );
          expect(secondTop.dx, greaterThan(firstTop.dx));
          expect(thirdTop.dx, greaterThan(secondTop.dx));
          expect((secondTop.dy - firstTop.dy).abs(), lessThan(4));
          expect((thirdTop.dy - firstTop.dy).abs(), lessThan(4));
          expect(fourthTop.dy, greaterThan(firstTop.dy + 150));
          expect(tester.takeException(), isNull);

          // Redimensiona para 1280x800 e garante zero overflow
          tester.view.physicalSize = const Size(1280, 800);
          await tester.pumpAndSettle();

          expect(find.byType(GridView), findsOneWidget);
          expect(tester.takeException(), isNull);
        } finally {
          api.close();
          await tester.runAsync(store.close);
        }
      },
    );

    testWidgets(
      'DeckBuilderScreen Master-Detail e Inspector funcionam em 1440x900 e 1280x800 com DeckStatsView em 2 colunas',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final store = (await tester.runAsync(
          () => CollectionStore.open(databasePath: inMemoryDatabasePath),
        ))!;
        final api = ScryfallClient(
          cache: store,
          client: MockClient((_) async => _jsonResponse({}, 404)),
        );

        try {
          final deck = (await tester.runAsync(() async {
            final created = await store.createDeck(
              name: 'Atraxa Desktop',
              format: DeckFormat.commander,
            );
            await store.addCardToDeck(
              DeckCard(
                deckId: created.id!,
                scryfallId: '11111111-1111-1111-1111-111111111111',
                name: "Atraxa, Praetors' Voice",
                setCode: 'cmm',
                collectorNumber: '1',
                zone: DeckZone.commander,
                primaryCategory: 'Commander',
                categories: const ['Commander', 'Creatures'],
                cardJson: jsonEncode(
                  _cardJson(
                    id: '11111111-1111-1111-1111-111111111111',
                    name: "Atraxa, Praetors' Voice",
                    setCode: 'cmm',
                    collectorNumber: '1',
                    typeLine: 'Legendary Creature — Phyrexian Angel Horror',
                    manaCost: '{G}{W}{U}{B}',
                    cmc: 4,
                    colors: const ['G', 'W', 'U', 'B'],
                    colorIdentity: const ['G', 'W', 'U', 'B'],
                  ),
                ),
              ),
            );
            await store.addCardToDeck(
              DeckCard(
                deckId: created.id!,
                scryfallId: '22222222-2222-2222-2222-222222222222',
                name: 'Sol Ring',
                setCode: 'cmm',
                collectorNumber: '410',
                zone: DeckZone.mainboard,
                primaryCategory: 'Ramp',
                categories: const ['Ramp', 'Artifacts'],
                cardJson: jsonEncode(
                  _cardJson(
                    id: '22222222-2222-2222-2222-222222222222',
                    name: 'Sol Ring',
                    setCode: 'cmm',
                    collectorNumber: '410',
                    typeLine: 'Artifact',
                    manaCost: '{1}',
                    cmc: 1,
                  ),
                ),
              ),
            );
            await store.addCardToDeck(
              DeckCard(
                deckId: created.id!,
                scryfallId: '33333333-3333-3333-3333-333333333333',
                name: 'Rhystic Study',
                setCode: 'woc',
                collectorNumber: '105',
                zone: DeckZone.mainboard,
                primaryCategory: 'Draw',
                categories: const ['Draw', 'Enchantments'],
                cardJson: jsonEncode(
                  _cardJson(
                    id: '33333333-3333-3333-3333-333333333333',
                    name: 'Rhystic Study',
                    setCode: 'woc',
                    collectorNumber: '105',
                    typeLine: 'Enchantment',
                    manaCost: '{2}{U}',
                    cmc: 3,
                    colors: const ['U'],
                    colorIdentity: const ['U'],
                  ),
                ),
              ),
            );
            await store.addCardToDeck(
              DeckCard(
                deckId: created.id!,
                scryfallId: '44444444-4444-4444-4444-444444444444',
                name: 'Swords to Plowshares',
                setCode: 'cmm',
                collectorNumber: '62',
                zone: DeckZone.mainboard,
                primaryCategory: 'Removal',
                categories: const ['Removal', 'Instants'],
                cardJson: jsonEncode(
                  _cardJson(
                    id: '44444444-4444-4444-4444-444444444444',
                    name: 'Swords to Plowshares',
                    setCode: 'cmm',
                    collectorNumber: '62',
                    typeLine: 'Instant',
                    manaCost: '{W}',
                    cmc: 1,
                    colors: const ['W'],
                    colorIdentity: const ['W'],
                  ),
                ),
              ),
            );
            await store.add(
              CollectionCard(
                scryfallId: '22222222-2222-2222-2222-222222222222',
                name: 'Sol Ring',
                setName: 'Commander Masters',
                setCode: 'cmm',
                collectorNumber: '410',
                language: 'en',
                finish: CardFinish.nonfoil,
                quantity: 1,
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
              ),
            ),
          );
          await _settleAsync(tester);

          // Inspector lateral visível e preenchido automaticamente com o comandante
          final inspectorFinder = find.byKey(const Key('desktop-card-inspector'));
          expect(inspectorFinder, findsOneWidget);
          expect(tester.getTopLeft(inspectorFinder).dx, greaterThan(900));
          expect(
            find.descendant(
              of: inspectorFinder,
              matching: find.text("Atraxa, Praetors' Voice"),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(of: inspectorFinder, matching: find.text('CMM #1')),
            findsOneWidget,
          );

          // Verifica layout de 2 colunas de categorias na esquerda (Ramp vs Draw)
          expect(
            tester.getTopLeft(find.text('Ramp').first).dx,
            lessThan(tester.getTopLeft(find.text('Draw').first).dx),
          );

          // Hover com mouse sobre Sol Ring atualiza o inspector
          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await mouse.addPointer(location: Offset.zero);
          addTearDown(mouse.removePointer);
          await mouse.moveTo(tester.getCenter(find.text('Sol Ring').first));
          await tester.pumpAndSettle();

          expect(
            find.descendant(
              of: inspectorFinder,
              matching: find.text('Sol Ring'),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: inspectorFinder,
              matching: find.text('CMM #410'),
            ),
            findsOneWidget,
          );

          // Tap em Rhystic Study atualiza o inspector sem abrir modal sheet
          await tester.tap(find.text('Rhystic Study').first);
          await tester.pumpAndSettle();

          expect(find.widgetWithText(FilledButton, 'Salvar'), findsNothing);
          expect(
            find.descendant(
              of: inspectorFinder,
              matching: find.text('Rhystic Study'),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: inspectorFinder,
              matching: find.text('WOC #105'),
            ),
            findsOneWidget,
          );

          // +1 direto pelo inspector atualiza contagem e persistência
          await tester.tap(find.byKey(const Key('inspector-qty-inc')));
          await _settleAsync(tester);

          expect(
            find.descendant(
              of: inspectorFinder,
              matching: find.text('2×'),
            ),
            findsOneWidget,
          );
          expect(find.text('Commander / EDH · 5/100'), findsOneWidget);
          final cardsAfterInc = (await tester.runAsync(
            () => store.deckCards(deck.id!),
          ))!;
          expect(
            cardsAfterInc.firstWhere((c) => c.name == 'Rhystic Study').quantity,
            2,
          );

          // -1 direto pelo inspector reduz de 2× para 1× antes de mover
          await tester.tap(find.byKey(const Key('inspector-qty-dec')));
          await _settleAsync(tester);

          expect(
            find.descendant(
              of: inspectorFinder,
              matching: find.text('1×'),
            ),
            findsOneWidget,
          );
          expect(find.text('Commander / EDH · 4/100'), findsOneWidget);

          // Trocar zona para Maybeboard com 1 clique pelo inspector
          await tester.tap(
            find.byKey(const Key('inspector-zone-maybeboard')),
          );
          await _settleAsync(tester);

          expect(
            find.text('Commander / EDH · 3/100 (+1 Maybe)'),
            findsOneWidget,
          );
          final cardsAfterMove = (await tester.runAsync(
            () => store.deckCards(deck.id!),
          ))!;
          expect(
            cardsAfterMove.firstWhere((c) => c.name == 'Rhystic Study').zone,
            DeckZone.maybeboard,
          );

          // Aba Maybeboard inspeciona Rhystic Study e Remover pede confirmação
          await tester.tap(find.widgetWithText(Tab, 'Maybeboard'));
          await _settleAsync(tester);
          expect(
            find.descendant(
              of: find.byKey(const Key('desktop-card-inspector')),
              matching: find.text('Rhystic Study'),
            ),
            findsOneWidget,
          );
          await tester.tap(
            find.descendant(
              of: find.byKey(const Key('desktop-card-inspector')),
              matching: find.text('Remover'),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('Remover carta?'), findsOneWidget);
          await tester.tap(
            find.descendant(
              of: find.byType(AlertDialog),
              matching: find.text('Remover'),
            ),
          );
          await _settleAsync(tester);
          expect(find.text('Commander / EDH · 3/100'), findsOneWidget);
          expect(
            find.descendant(
              of: find.byKey(const Key('desktop-card-inspector')),
              matching: find.text(
                'Passe o mouse ou clique em uma carta para inspecionar',
              ),
            ),
            findsOneWidget,
          );

          // Aba Sideboard (vazia) exibe placeholder do inspector
          await tester.tap(find.widgetWithText(Tab, 'Sideboard'));
          await _settleAsync(tester);
          expect(
            find.descendant(
              of: find.byKey(const Key('desktop-card-inspector')),
              matching: find.text(
                'Passe o mouse ou clique em uma carta para inspecionar',
              ),
            ),
            findsOneWidget,
          );

          // Aba Estatísticas em 2 colunas (1440x900)
          await tester.tap(find.widgetWithText(Tab, 'Estatísticas'));
          await _settleAsync(tester);

          expect(
            find.text('Curva de Mana (sem terrenos)'),
            findsOneWidget,
          );
          expect(find.text('Cores das mágicas'), findsOneWidget);
          expect(find.text('Categorias (Archidekt)'), findsOneWidget);
          expect(
            tester
                .getTopLeft(find.text('Curva de Mana (sem terrenos)'))
                .dx,
            lessThan(tester.getTopLeft(find.text('Cores das mágicas')).dx),
          );
          expect(tester.takeException(), isNull);

          // Volta para aba Deck e verifica layouts em 1280x800, 1024x800 e 1920x1080 sem overflow
          await tester.tap(find.widgetWithText(Tab, 'Deck'));
          await _settleAsync(tester);
          for (final size in const [
            Size(1280, 800),
            Size(1024, 800),
            Size(1920, 1080),
          ]) {
            tester.view.physicalSize = size;
            await tester.pumpAndSettle();
            expect(
              find.byKey(const Key('desktop-card-inspector')),
              findsOneWidget,
            );
            expect(tester.takeException(), isNull);
          }
        } finally {
          api.close();
          await tester.runAsync(store.close);
        }
      },
    );

    testWidgets(
      'EdhrecRecommendationsTab renderiza SliverGrid multi-coluna em 1440x900 e 1280x800 sem overflow e + Deck funciona',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final store = (await tester.runAsync(
          () => CollectionStore.open(databasePath: inMemoryDatabasePath),
        ))!;

        final scryfallCards = [
          _cardJson(
            id: '11111111-1111-1111-1111-111111111111',
            name: 'Doubling Season',
            setCode: 'cmm',
            collectorNumber: '283',
            typeLine: 'Enchantment',
            manaCost: '{4}{G}',
            cmc: 5,
            colors: const ['G'],
          ),
        ];

        final api = ScryfallClient(
          cache: store,
          client: MockClient((request) async {
            final path = request.url.path;
            if (path.startsWith('/cards/') &&
                path != '/cards/search' &&
                path != '/cards/named') {
              final id = path.split('/').last.toLowerCase();
              for (final c in scryfallCards) {
                if ((c['id'] as String).toLowerCase() == id) {
                  return _jsonResponse(c);
                }
              }
            }
            if (path == '/cards/search') {
              return _jsonResponse({'data': scryfallCards, 'has_more': false});
            }
            if (path == '/cards/named') {
              return _jsonResponse(scryfallCards.first);
            }
            return _jsonResponse({}, 404);
          }),
        );

        final edhrecService = EdhrecService(
          useWebProxy: false,
          client: MockClient((_) async {
            return _jsonResponse({
              'header': "Atraxa, Praetors' Voice",
              'tag_counts': [
                {'slug': 'tokens', 'label': 'Tokens', 'count': 601},
              ],
              'container': {
                'json_dict': {
                  'cardlists': [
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
                          'name':
                              'Esika, God of the Tree // The Prismatic Bridge',
                          'sanitized': 'esika-god-of-the-tree',
                          'id': '22222222-2222-2222-2222-222222222222',
                          'synergy': 0.41,
                          'num_decks': 400,
                          'potential_decks': 1000,
                        },
                        {
                          'name': 'Vorinclex, Monstrous Raider',
                          'sanitized': 'vorinclex-monstrous-raider',
                          'id': '33333333-3333-3333-3333-333333333333',
                          'synergy': 0.52,
                          'num_decks': 540,
                          'potential_decks': 1000,
                        },
                      ],
                    },
                  ],
                },
              },
            });
          }),
        );

        try {
          final deck = (await tester.runAsync(() async {
            final created = await store.createDeck(
              name: 'Atraxa EDHREC Desktop',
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
                setName: 'Commander Masters',
                setCode: 'cmm',
                collectorNumber: '283',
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

          await tester.tap(find.widgetWithText(Tab, 'EDHREC'));
          await _settleAsync(tester);

          expect(find.byType(SliverGrid), findsOneWidget);
          expect(find.text('Doubling Season'), findsOneWidget);
          expect(
            find.text('Esika, God of the Tree // The Prismatic Bridge'),
            findsOneWidget,
          );
          expect(find.text('Vorinclex, Monstrous Raider'), findsOneWidget);

          // Confirma disposição multi-coluna horizontal (mesmo Y, X diferentes)
          final doublingPos = tester.getTopLeft(find.text('Doubling Season'));
          final esikaPos = tester.getTopLeft(
            find.text('Esika, God of the Tree // The Prismatic Bridge'),
          );
          expect(esikaPos.dx, greaterThan(doublingPos.dx));
          expect((esikaPos.dy - doublingPos.dy).abs(), lessThan(4));
          expect(tester.takeException(), isNull);

          // Testa + Deck direto na grade desktop
          await tester.tap(
            find.byKey(const Key('edhrec-add-deck-doubling-season')),
          );
          await _settleAsync(tester);

          final saved = (await tester.runAsync(
            () => store.deckCards(deck.id!),
          ))!;
          expect(
            saved.any(
              (c) =>
                  c.name == 'Doubling Season' && c.zone == DeckZone.mainboard,
            ),
            isTrue,
          );
          expect(find.text('Commander / EDH · 3/100'), findsOneWidget);
          expect(tester.takeException(), isNull);

          // Valida também em 1280x800 e 1100x800 (~350px por tile) sem overflow
          for (final size in const [Size(1280, 800), Size(1100, 800)]) {
            tester.view.physicalSize = size;
            await tester.pumpAndSettle();

            expect(find.byType(SliverGrid), findsOneWidget);
            expect(tester.takeException(), isNull);
          }
        } finally {
          api.close();
          await tester.runAsync(store.close);
        }
      },
    );
  });
}
