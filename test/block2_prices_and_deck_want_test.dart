import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mtg_vault/core/app_theme.dart';
import 'package:mtg_vault/data/api_cache.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/data/sync_client.dart';
import 'package:mtg_vault/data/trade_client.dart';
import 'package:mtg_vault/domain/collection_card.dart';
import 'package:mtg_vault/domain/deck.dart';
import 'package:mtg_vault/domain/price_service.dart';
import 'package:mtg_vault/features/cards/search_screen.dart';
import 'package:mtg_vault/features/decks/deck_builder_screen.dart';
import 'package:mtg_vault/features/decks/deck_stats_view.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<CollectionStore> _openIsolatedStore() async {
  final dir = await Directory.systemTemp.createTemp('mtg_block2_test_');
  final store = await CollectionStore.open(
    databasePath: '${dir.path}/vault.db',
  );
  addTearDown(() async {
    await store.close();
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  });
  return store;
}

Future<CollectionStore> _openWidgetIsolatedStore(WidgetTester tester) async {
  late Directory dir;
  late CollectionStore store;
  await tester.runAsync(() async {
    dir = await Directory.systemTemp.createTemp('mtg_block2_widget_test_');
    store = await CollectionStore.open(databasePath: '${dir.path}/vault.db');
  });
  addTearDown(() async {
    await tester.runAsync(() async {
      await store.close();
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    });
  });
  return store;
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
  String typeLine = 'Artifact',
  String usdPrice = '1.00',
}) => {
  'id': id,
  'oracle_id':
      '00000000-0000-0000-0000-${id.replaceAll('-', '').padRight(12, '0').substring(0, 12)}',
  'name': name,
  'set': setCode,
  'set_name': setCode.toUpperCase(),
  'collector_number': collectorNumber,
  'lang': 'en',
  'type_line': typeLine,
  'oracle_text': '',
  'mana_cost': '{1}',
  'cmc': 1.0,
  'colors': const <String>[],
  'color_identity': const <String>[],
  'games': const ['paper'],
  'finishes': const ['nonfoil', 'foil'],
  'prices': {'usd': usdPrice},
};

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('Bloco 2 — Preços em lote, Deck -> Want, Moeda Global e Tombstones', () {
    test(
      'ScryfallClient.fetchCollectionPrintsBatch + CollectionStore.updateCollectionCardPrices atualizam cotação na coleção',
      () async {
        final store = await _openIsolatedStore();
        const cardId = '11111111-1111-1111-1111-111111111111';

        await store.add(
          CollectionCard(
            scryfallId: cardId,
            name: 'Sol Ring',
            setName: 'CMM',
            setCode: 'cmm',
            collectorNumber: '410',
            language: 'en',
            finish: CardFinish.nonfoil,
            quantity: 2,
            dateAdded: DateTime.utc(2026, 12, 1),
            cardJson: jsonEncode(
              _cardJson(
                id: cardId,
                name: 'Sol Ring',
                setCode: 'cmm',
                collectorNumber: '410',
                usdPrice: '1.00',
              ),
            ),
          ),
        );

        final capturedPayloads = <Map<String, dynamic>>[];
        final api = ScryfallClient(
          cache: store,
          client: MockClient((req) async {
            expect(req.method, 'POST');
            expect(req.url.toString(), 'https://api.scryfall.com/cards/collection');
            final decoded = jsonDecode(req.body) as Map<String, dynamic>;
            capturedPayloads.add(decoded);
            return _jsonResponse({
              'object': 'list',
              'data': [
                _cardJson(
                  id: cardId,
                  name: 'Sol Ring',
                  setCode: 'cmm',
                  collectorNumber: '410',
                  usdPrice: '5.50',
                ),
              ],
            });
          }),
        );
        addTearDown(api.close);

        // Empty or invalid IDs return [] without network calls.
        expect(
          await api.fetchCollectionPrintsBatch(const ['invalid-id', '']),
          isEmpty,
        );
        expect(capturedPayloads, isEmpty);

        final progressCalls = <(int, int)>[];
        final prints = await api.fetchCollectionPrintsBatch(
          [
            cardId.toUpperCase(),
            cardId,
            'not-a-uuid',
          ],
          onProgress: (fetched, total) => progressCalls.add((fetched, total)),
        );

        expect(capturedPayloads, hasLength(1));
        expect(capturedPayloads.single['identifiers'], [
          {'id': cardId},
        ]);
        expect(progressCalls, [(1, 1)]);
        expect(prints, hasLength(1));
        expect(prints.single.priceUsd(CardFinish.nonfoil), 5.50);

        final priceDate = DateTime.utc(2026, 12, 20, 12, 0);
        final updated = await store.updateCollectionCardPrices(
          {for (final p in prints) p.id.toUpperCase(): jsonEncode(p.raw)},
          priceDate: priceDate,
        );
        expect(updated, 1);

        final storedCards = await store.list();
        expect(storedCards, hasLength(1));
        expect(storedCards.single.unitPriceUsd, 5.50);
        expect(storedCards.single.priceDate, priceDate);
      },
    );

    testWidgets(
      'DeckBuilderScreen exibe deck-filter-missing-chip, filtra faltantes e envia apenas faltantes ao Want sem duplicar',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final store = await _openWidgetIsolatedStore(tester);
        final api = ScryfallClient(
          cache: store,
          client: MockClient((_) async => _jsonResponse({}, 404)),
        );
        addTearDown(api.close);

        final deck = (await tester.runAsync(() async {
          await store.add(
            CollectionCard(
              scryfallId: '22222222-2222-2222-2222-222222222222',
              name: 'Sol Ring',
              setName: 'CMM',
              setCode: 'cmm',
              collectorNumber: '410',
              language: 'en',
              finish: CardFinish.nonfoil,
              quantity: 1,
              dateAdded: DateTime.utc(2026, 12, 1),
            ),
          );

          final created = await store.createDeck(
            name: 'Atraxa Want Test',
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
              quantity: 1,
              cardJson: jsonEncode(
                _cardJson(
                  id: '11111111-1111-1111-1111-111111111111',
                  name: "Atraxa, Praetors' Voice",
                  setCode: 'cmm',
                  collectorNumber: '1',
                  typeLine: 'Legendary Creature',
                  usdPrice: '10.00',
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
              quantity: 1,
            ),
          );
          await store.addCardToDeck(
            DeckCard(
              deckId: created.id!,
              scryfallId: '33333333-3333-3333-3333-333333333333',
              name: 'Arcane Signet',
              setCode: 'cmm',
              collectorNumber: '360',
              zone: DeckZone.mainboard,
              primaryCategory: 'Ramp',
              quantity: 2,
            ),
          );
          await store.addCardToDeck(
            DeckCard(
              deckId: created.id!,
              scryfallId: '44444444-4444-4444-4444-444444444444',
              name: 'Rest in Peace',
              setCode: 'rtr',
              collectorNumber: '18',
              zone: DeckZone.sideboard,
              primaryCategory: 'Removal',
              quantity: 1,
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

        final missingChip = find.byKey(const Key('deck-filter-missing-chip'));
        final sendWantChip = find.byKey(const Key('deck-send-missing-to-want'));
        expect(missingChip, findsOneWidget);
        expect(sendWantChip, findsOneWidget);
        expect(find.text('Faltam na coleção (3)'), findsOneWidget);

        // Initially all active cards are shown.
        expect(find.text('Sol Ring'), findsOneWidget);
        expect(find.text("Atraxa, Praetors' Voice"), findsOneWidget);
        expect(find.text('Arcane Signet'), findsOneWidget);

        // Tapping filter chip hides owned cards (Sol Ring) and keeps missing cards.
        await tester.tap(missingChip);
        await tester.pumpAndSettle();
        expect(find.text('Sol Ring'), findsNothing);
        expect(find.text("Atraxa, Praetors' Voice"), findsOneWidget);
        expect(find.text('Arcane Signet'), findsOneWidget);

        // Send missing active cards to Want.
        await tester.tap(sendWantChip);
        await _settleAsync(tester);

        final tradeClient = TradeClient(store: store);
        final binder1 = (await tester.runAsync(tradeClient.loadLocalBinder))!;
        expect(binder1.want.map((w) => w.name).toSet(), {
          "Atraxa, Praetors' Voice",
          'Arcane Signet',
        });
        expect(
          binder1.want.firstWhere((w) => w.name == 'Arcane Signet').quantity,
          2,
        );
        expect(
          find.text('2 cartas faltantes enviadas para o seu Want!'),
          findsOneWidget,
        );

        // Second tap does not duplicate items in Want.
        await tester.tap(sendWantChip);
        await _settleAsync(tester);

        final binder2 = (await tester.runAsync(tradeClient.loadLocalBinder))!;
        expect(binder2.want, hasLength(2));
        expect(
          find.text('As cartas faltantes já estão no seu Want.'),
          findsOneWidget,
        );
      },
    );

    test(
      'SyncClient.tryAutoSync preserva deleted_cards tombstones e decremento de quantidade (2 -> 1) após pullAll -> pushAll',
      () async {
        final store = await _openIsolatedStore();
        await store.writeCache(
          SyncClient.sessionCacheKey,
          CacheEntry(
            jsonEncode({
              'server_url': 'http://127.0.0.1:8090',
              'username': 'skity',
              'token': 'tok-123',
              'must_change_password': false,
            }),
            DateTime.utc(2099),
          ),
        );

        final t0 = DateTime.utc(2026, 12, 1, 10, 0);
        const idA = '11111111-1111-1111-1111-111111111111';
        const idB = '22222222-2222-2222-2222-222222222222';

        final cardA = await store.add(
          CollectionCard(
            scryfallId: idA,
            name: 'Sol Ring',
            setName: 'CMM',
            setCode: 'cmm',
            collectorNumber: '410',
            language: 'en',
            finish: CardFinish.nonfoil,
            quantity: 2,
            dateAdded: t0,
          ),
        );
        final cardB = await store.add(
          CollectionCard(
            scryfallId: idB,
            name: 'Arcane Signet',
            setName: 'CMM',
            setCode: 'cmm',
            collectorNumber: '360',
            language: 'en',
            finish: CardFinish.nonfoil,
            quantity: 1,
            dateAdded: t0,
          ),
        );

        // Server still holds stale pre-edit snapshot (A qty=2, B qty=1).
        final staleServerCollection = {
          'version': 1,
          'collections': [
            {'name': 'Minha coleção'},
          ],
          'cards': [
            {
              'collection_name': 'Minha coleção',
              'scryfall_id': idA,
              'name': 'Sol Ring',
              'set_name': 'CMM',
              'set_code': 'cmm',
              'collector_number': '410',
              'language': 'en',
              'finish': 'nonfoil',
              'quantity': 2,
              'condition': 'unspecified',
              'date_added': t0.millisecondsSinceEpoch,
              'updated_at': t0.millisecondsSinceEpoch,
            },
            {
              'collection_name': 'Minha coleção',
              'scryfall_id': idB,
              'name': 'Arcane Signet',
              'set_name': 'CMM',
              'set_code': 'cmm',
              'collector_number': '360',
              'language': 'en',
              'finish': 'nonfoil',
              'quantity': 1,
              'condition': 'unspecified',
              'date_added': t0.millisecondsSinceEpoch,
              'updated_at': t0.millisecondsSinceEpoch,
            },
          ],
          'deleted_cards': <String, int>{},
        };

        // Locally decrement A (2 -> 1) and remove B (1 -> 0, creates tombstone).
        await store.setQuantity(cardA.id!, 1);
        await store.setQuantity(cardB.id!, 0);

        Map<String, dynamic>? pushedCollection;
        final callLog = <String>[];
        final syncClient = SyncClient(
          store: store,
          client: MockClient((req) async {
            callLog.add('${req.method} ${req.url.path}');
            if (req.method == 'GET' && req.url.path == '/sync/decks') {
              return http.Response(
                jsonEncode({'version': 1, 'decks': []}),
                200,
              );
            }
            if (req.method == 'GET' && req.url.path == '/sync/history') {
              return http.Response(
                jsonEncode({'version': 1, 'revisions': [], 'matches': []}),
                200,
              );
            }
            if (req.method == 'GET' && req.url.path == '/sync/collection') {
              return http.Response(jsonEncode(staleServerCollection), 200);
            }
            if (req.method == 'PUT' && req.url.path == '/sync/collection') {
              pushedCollection =
                  jsonDecode(req.body) as Map<String, dynamic>;
              return http.Response(jsonEncode({'ok': true}), 200);
            }
            if (req.method == 'PUT' && req.url.path.startsWith('/sync/')) {
              return http.Response(jsonEncode({'ok': true}), 200);
            }
            return http.Response('{}', 404);
          }),
        );

        final summary = await syncClient.tryAutoSync(force: true);
        expect(summary, isNotNull);
        expect(
          callLog.indexOf('GET /sync/collection'),
          lessThan(callLog.indexOf('PUT /sync/collection')),
        );

        final localAfter = await store.list();
        expect(localAfter, hasLength(1));
        expect(localAfter.single.scryfallId, idA);
        expect(localAfter.single.quantity, 1);

        expect(pushedCollection, isNotNull);
        final pushedCards =
            (pushedCollection!['cards'] as List).cast<Map<String, dynamic>>();
        expect(pushedCards, hasLength(1));
        expect(pushedCards.single['scryfall_id'], idA);
        expect(pushedCards.single['quantity'], 1);

        final deletedMap = pushedCollection!['deleted_cards'] as Map;
        expect(
          deletedMap.containsKey(
            'minha coleção|$idB|en|nonfoil|unspecified',
          ),
          isTrue,
        );
      },
    );

    testWidgets(
      'DisplayCurrency.brl destaca estimativa R\$ em DeckStatsView e formata preço primário em SearchScreen',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final store = await _openWidgetIsolatedStore(tester);
        final now = DateTime.now().toUtc();
        await tester.runAsync(() async {
          await PriceService.saveDisplayCurrency(store, DisplayCurrency.brl);
          await store.writeCache(
            PriceService.fxCacheKey,
            CacheEntry(
              jsonEncode({
                'usd_to_brl': 5.00,
                'fetched_at': now.millisecondsSinceEpoch,
              }),
              now.add(const Duration(hours: 24)),
            ),
          );
        });

        final deck = (await tester.runAsync(
          () => store.createDeck(
            name: 'BRL Deck',
            format: DeckFormat.commander,
          ),
        ))!;

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: Scaffold(
              body: DeckStatsView(
                deck: deck,
                cards: [
                  DeckCard(
                    id: 1,
                    deckId: deck.id!,
                    scryfallId: '11111111-1111-1111-1111-111111111111',
                    name: 'Sol Ring',
                    setCode: 'cmm',
                    collectorNumber: '410',
                    zone: DeckZone.mainboard,
                    primaryCategory: 'Ramp',
                    quantity: 1,
                    cardJson: jsonEncode(
                      _cardJson(
                        id: '11111111-1111-1111-1111-111111111111',
                        name: 'Sol Ring',
                        setCode: 'cmm',
                        collectorNumber: '410',
                        usdPrice: '2.00',
                      ),
                    ),
                  ),
                ],
                ownedByName: const {},
                store: store,
              ),
            ),
          ),
        );
        await _settleAsync(tester);

        final usdText = tester.widget<Text>(find.text('US\$ 2.00'));
        final brlText = tester.widget<Text>(find.text('≈ R\$ 10,00'));
        expect(usdText.style?.color, isNot(AppTheme.accent));
        expect(brlText.style?.color, AppTheme.accent);

        final api = ScryfallClient(
          cache: store,
          client: MockClient((req) async {
            if (req.url.path == '/cards/search') {
              return _jsonResponse({
                'object': 'list',
                'has_more': false,
                'data': [
                  _cardJson(
                    id: '11111111-1111-1111-1111-111111111111',
                    name: 'Sol Ring',
                    setCode: 'cmm',
                    collectorNumber: '410',
                    usdPrice: '2.00',
                  ),
                ],
              });
            }
            return _jsonResponse({}, 404);
          }),
        );
        addTearDown(api.close);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: SearchScreen(store: store, api: api, initialQuery: 'Sol Ring'),
          ),
        );
        await _settleAsync(tester);

        await tester.tap(find.widgetWithText(FilledButton, 'Buscar impressões'));
        await _settleAsync(tester);

        expect(find.text('≈ R\$ 10,00'), findsOneWidget);
      },
    );
  });
}
