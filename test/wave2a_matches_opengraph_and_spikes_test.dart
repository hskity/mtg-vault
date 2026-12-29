import 'dart:convert';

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
import 'package:mtg_vault/domain/card_print.dart';
import 'package:mtg_vault/domain/collection_card.dart';
import 'package:mtg_vault/domain/price_service.dart';
import 'package:mtg_vault/domain/trade_models.dart';
import 'package:mtg_vault/features/collection/collection_screen.dart';
import 'package:mtg_vault/features/trades/public_trade_binder_screen.dart';
import 'package:mtg_vault/features/trades/trade_hub_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _drain(WidgetTester tester, [int ms = 30]) async {
  await tester.pump();
  for (var i = 0; i < 40; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(Duration(milliseconds: ms)),
    );
    await tester.pump();
    if (find.byType(LinearProgressIndicator).evaluate().isEmpty &&
        find.byType(CircularProgressIndicator).evaluate().isEmpty) {
      break;
    }
  }
  await tester.pumpAndSettle();
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('Onda 2A — Price Spikes, Matches e Histórico de Portfólio', () {
    testWidgets(
      'TradeItem.hasPriceSpike + propagateCollectionPrices preserva baselinePriceUsd e exibe trade-spike-badge na TradeHubScreen',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        // Valida getter puro de spike
        const stable = TradeItem(
          id: 'stable',
          name: 'Sol Ring',
          unitPriceUsd: 2.40,
          baselinePriceUsd: 2.00,
        );
        expect(stable.priceSpikeRatio, closeTo(0.20, 1e-6));
        expect(stable.hasPriceSpike, isFalse);

        const spiked = TradeItem(
          id: 'spiked',
          name: 'Rhystic Study',
          unitPriceUsd: 50.0,
          baselinePriceUsd: 40.0,
        );
        expect(spiked.priceSpikeRatio, closeTo(0.25, 1e-6));
        expect(spiked.hasPriceSpike, isTrue);

        final store = (await tester.runAsync(
          () => CollectionStore.open(databasePath: inMemoryDatabasePath),
        ))!;
        final tradeClient = TradeClient(store: store);
        final syncClient = SyncClient(
          store: store,
          client: MockClient((_) async => http.Response('{}', 404)),
        );
        final api = ScryfallClient(
          cache: store,
          client: MockClient((_) async => http.Response('{}', 404)),
        );

        try {
          const ragavanId = '11111111-1111-1111-1111-111111111111';
          const boltId = '22222222-2222-2222-2222-222222222222';
          await tester.runAsync(() async {
            await tradeClient.saveLocalBinder(
              const TradeBinder(
                shareCode: 'ALICE1',
                displayName: 'Alice',
                have: [
                  TradeItem(
                    id: 'have-ragavan',
                    scryfallId: ragavanId,
                    name: 'Ragavan, Nimble Pilferer',
                    setCode: 'mh2',
                    collectorNumber: '138',
                    finish: CardFinish.nonfoil,
                    quantity: 1,
                    unitPriceUsd: 40.0,
                    baselinePriceUsd: 40.0,
                  ),
                  TradeItem(
                    id: 'have-bolt',
                    scryfallId: boltId,
                    name: 'Lightning Bolt',
                    setCode: 'm11',
                    collectorNumber: '149',
                    finish: CardFinish.foil,
                    quantity: 2,
                    unitPriceUsd: 5.0,
                    baselinePriceUsd: 5.0,
                  ),
                ],
              ),
            );

            final updatedCount = await tradeClient.propagateCollectionPrices({
              ragavanId: CardPrint({
                'id': ragavanId,
                'name': 'Ragavan, Nimble Pilferer',
                'set': 'mh2',
                'set_name': 'Modern Horizons 2',
                'collector_number': '138',
                'lang': 'en',
                'prices': {'usd': '56.00'},
              }),
              boltId: CardPrint({
                'id': boltId,
                'name': 'Lightning Bolt',
                'set': 'm11',
                'set_name': 'Magic 2011',
                'collector_number': '149',
                'lang': 'en',
                'prices': {'usd_foil': '5.50'},
              }),
            });
            expect(updatedCount, 2);

            final reloaded = await tradeClient.loadLocalBinder();
            final ragavan = reloaded.have.firstWhere(
              (i) => i.id == 'have-ragavan',
            );
            expect(ragavan.unitPriceUsd, 56.0);
            expect(ragavan.baselinePriceUsd, 40.0);
            expect(ragavan.hasPriceSpike, isTrue);

            final bolt = reloaded.have.firstWhere((i) => i.id == 'have-bolt');
            expect(bolt.unitPriceUsd, 5.5);
            expect(bolt.baselinePriceUsd, 5.0);
            expect(bolt.hasPriceSpike, isFalse);
          });

          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.dark,
              home: TradeHubScreen(
                store: store,
                api: api,
                syncClient: syncClient,
                tradeClient: tradeClient,
              ),
            ),
          );
          await _drain(tester);

          expect(
            find.byKey(const Key('trade-spike-badge-have-ragavan')),
            findsOneWidget,
          );
          expect(find.text('Spike +40%'), findsOneWidget);
          expect(
            find.byKey(const Key('trade-spike-badge-have-bolt')),
            findsNothing,
          );
        } finally {
          await tester.runAsync(store.close);
        }
      },
    );

    testWidgets(
      'PublicTradeBinderScreen detecta Match Reverso com fichário local e popula Trade Balancer com 1 toque',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final store = (await tester.runAsync(
          () => CollectionStore.open(databasePath: inMemoryDatabasePath),
        ))!;
        final mockHttp = MockClient((req) async {
          if (req.url.path == '/trades/public/BOB123') {
            return http.Response(
              jsonEncode({
                'owner_username': 'bob',
                'share_code': 'BOB123',
                'display_name': 'Bob',
                'bio': 'Troco na liga',
                'have': [
                  {
                    'id': 'bob-have-1',
                    'name': 'Rhystic Study',
                    'set_code': 'wot',
                    'collector_number': '25',
                    'quantity': 1,
                    'unit_price_usd': 30.0,
                  },
                  {
                    'id': 'bob-have-2',
                    'name': 'Llanowar Elves',
                    'quantity': 1,
                    'unit_price_usd': 0.5,
                  },
                ],
                'want': [
                  {
                    'id': 'bob-want-1',
                    'name': 'Sol Ring',
                    'quantity': 1,
                    'unit_price_usd': 2.0,
                  },
                ],
                'updated_at': 1700000000,
              }),
              200,
            );
          }
          return http.Response('{}', 404);
        });
        final tradeClient = TradeClient(store: store, client: mockHttp);
        final syncClient = SyncClient(store: store, client: mockHttp);

        try {
          await tester.runAsync(() async {
            await tradeClient.saveLocalBinder(
              const TradeBinder(
                shareCode: 'ALICE1',
                displayName: 'Alice',
                have: [
                  TradeItem(
                    id: 'alice-have-1',
                    name: 'Sol Ring',
                    quantity: 2,
                    unitPriceUsd: 2.0,
                    baselinePriceUsd: 2.0,
                  ),
                ],
                want: [
                  TradeItem(
                    id: 'alice-want-1',
                    name: 'Rhystic Study // Rhystic Study',
                    quantity: 1,
                  ),
                ],
              ),
            );
          });

          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.dark,
              home: PublicTradeBinderScreen(
                store: store,
                shareCode: 'BOB123',
                serverUrl: 'https://sync.example.local',
                tradeClient: tradeClient,
                syncClient: syncClient,
                httpClient: mockHttp,
              ),
            ),
          );
          await _drain(tester);

          expect(
            find.byKey(const Key('public-trade-reverse-match-banner')),
            findsOneWidget,
          );
          expect(find.text('Match com seu fichário!'), findsOneWidget);
          expect(
            find.byKey(const Key('public-trade-balancer-bar')),
            findsNothing,
          );

          await tester.tap(
            find.byKey(const Key('public-trade-autofill-matches')),
          );
          await _drain(tester);

          expect(
            find.byKey(const Key('public-trade-balancer-bar')),
            findsOneWidget,
          );
          expect(find.text('Enviar proposta (2)'), findsOneWidget);
          expect(
            find.textContaining('Você pede: US\$ 30.00 · Oferece: US\$ 2.00'),
            findsOneWidget,
          );
        } finally {
          await tester.runAsync(store.close);
        }
      },
    );

    testWidgets(
      'TradeHubScreen exibe botão Matches e abre sheet com parceiros de /trades/matches',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final store = (await tester.runAsync(
          () => CollectionStore.open(databasePath: inMemoryDatabasePath),
        ))!;
        final mockHttp = MockClient((req) async {
          if (req.url.path == '/trades/me') {
            return http.Response(
              jsonEncode({
                'owner_username': 'alice',
                'share_code': 'ALICE1',
                'display_name': 'Alice',
                'bio': '',
                'have': [],
                'want': [],
                'updated_at': 1700000000,
              }),
              200,
            );
          }
          if (req.url.path == '/trades/inbox') {
            return http.Response(
              jsonEncode({'interests': [], 'pending_count': 0}),
              200,
            );
          }
          if (req.url.path == '/trades/matches') {
            return http.Response(
              jsonEncode({
                'matches': [
                  {
                    'partner_username': 'bob',
                    'partner_display_name': 'Bob',
                    'share_code': 'BOB123',
                    'they_have_for_you': [
                      {'id': 'b-1', 'name': 'Rhystic Study', 'quantity': 1},
                    ],
                    'you_have_for_them': [
                      {'id': 'a-1', 'name': 'Sol Ring', 'quantity': 1},
                    ],
                    'total_matches': 2,
                  },
                ],
              }),
              200,
            );
          }
          return http.Response('{}', 404);
        });
        final tradeClient = TradeClient(store: store, client: mockHttp);
        final syncClient = SyncClient(store: store, client: mockHttp);
        final api = ScryfallClient(
          cache: store,
          client: MockClient((_) async => http.Response('{}', 404)),
        );

        try {
          await tester.runAsync(() async {
            await store.writeCache(
              SyncClient.sessionCacheKey,
              CacheEntry(
                jsonEncode(
                  const SyncSession(
                    serverUrl: 'https://sync.example.local',
                    username: 'alice',
                    token: 'tok-alice',
                  ).toJson(),
                ),
                DateTime.utc(2099),
              ),
            );
          });

          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.dark,
              home: TradeHubScreen(
                store: store,
                api: api,
                syncClient: syncClient,
                tradeClient: tradeClient,
              ),
            ),
          );
          await _drain(tester);

          final matchesBtn = find.byKey(const Key('trade-hub-matches-button'));
          expect(matchesBtn, findsOneWidget);
          await tester.tap(matchesBtn);
          await _drain(tester);

          expect(
            find.byKey(const Key('trade-hub-matches-sheet')),
            findsOneWidget,
          );
          expect(find.text('Bob'), findsOneWidget);
          expect(find.text('Mútuo'), findsOneWidget);
          expect(
            find.textContaining('Rhystic Study'),
            findsOneWidget,
          );
          expect(
            find.textContaining('Sol Ring'),
            findsOneWidget,
          );
        } finally {
          await tester.runAsync(store.close);
        }
      },
    );

    testWidgets(
      'CollectionScreen grava snapshot de portfólio, propaga preços ao Trade Binder e exibe delta badge',
      (tester) async {
        tester.view.physicalSize = const Size(900, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        const cardId = '11111111-1111-1111-1111-111111111111';
        final store = (await tester.runAsync(
          () => CollectionStore.open(databasePath: inMemoryDatabasePath),
        ))!;
        final tradeClient = TradeClient(store: store);
        final scryfallMock = MockClient((req) async {
          if (req.url.path == '/cards/collection') {
            return http.Response(
              jsonEncode({
                'data': [
                  {
                    'id': cardId,
                    'name': 'Ragavan, Nimble Pilferer',
                    'set': 'mh2',
                    'set_name': 'Modern Horizons 2',
                    'collector_number': '138',
                    'lang': 'en',
                    'type_line': 'Legendary Creature',
                    'finishes': ['nonfoil'],
                    'games': ['paper'],
                    'prices': {'usd': '15.00'},
                  },
                ],
              }),
              200,
            );
          }
          return http.Response('{}', 404);
        });
        final api = ScryfallClient(cache: store, client: scryfallMock);

        try {
          await tester.runAsync(() async {
            await store.writeCache(
              PriceService.fxCacheKey,
              CacheEntry(
                jsonEncode({
                  'usd_to_brl': 5.0,
                  'fetched_at': DateTime.now().toUtc().millisecondsSinceEpoch,
                }),
                DateTime.now().toUtc().add(const Duration(hours: 24)),
              ),
            );
            await store.add(
              CollectionCard(
                scryfallId: cardId,
                name: 'Ragavan, Nimble Pilferer',
                setName: 'Modern Horizons 2',
                setCode: 'mh2',
                collectorNumber: '138',
                language: 'en',
                finish: CardFinish.nonfoil,
                quantity: 1,
                dateAdded: DateTime.utc(2026, 1, 1),
                cardJson: jsonEncode({
                  'id': cardId,
                  'name': 'Ragavan, Nimble Pilferer',
                  'prices': {'usd': '10.00'},
                }),
              ),
            );
            await tradeClient.saveLocalBinder(
              const TradeBinder(
                have: [
                  TradeItem(
                    id: 'have-rag',
                    scryfallId: cardId,
                    name: 'Ragavan, Nimble Pilferer',
                    setCode: 'mh2',
                    collectorNumber: '138',
                    finish: CardFinish.nonfoil,
                    quantity: 1,
                    unitPriceUsd: 10.0,
                    baselinePriceUsd: 10.0,
                  ),
                ],
              ),
            );
          });

          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.dark,
              home: CollectionScreen(store: store, api: api),
            ),
          );
          await _drain(tester);

          expect(
            find.byKey(const Key('collection-portfolio-delta-badge')),
            findsNothing,
          );

          await tester.tap(find.byTooltip('Coleções e exportação'));
          await _drain(tester);
          await tester.tap(find.text('Atualizar cotações (Scryfall)'));
          await _drain(tester);

          expect(
            find.byKey(const Key('collection-portfolio-delta-badge')),
            findsOneWidget,
          );
          expect(find.text('+US\$ 5.00 (+50,0%)'), findsOneWidget);

          final binderAfter = await tester.runAsync(
            tradeClient.loadLocalBinder,
          );
          expect(binderAfter!.have.single.unitPriceUsd, 15.0);
          expect(binderAfter.have.single.baselinePriceUsd, 10.0);
          expect(binderAfter.have.single.hasPriceSpike, isTrue);
        } finally {
          await tester.runAsync(store.close);
        }
      },
    );
  });
}
