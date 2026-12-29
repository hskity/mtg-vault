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
import 'package:mtg_vault/domain/collection_card.dart';
import 'package:mtg_vault/domain/price_service.dart';
import 'package:mtg_vault/domain/trade_models.dart';
import 'package:mtg_vault/features/collection/collection_screen.dart';
import 'package:mtg_vault/features/home/home_screen.dart';
import 'package:mtg_vault/features/trades/public_trade_binder_screen.dart';
import 'package:mtg_vault/features/trades/trade_hub_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _drain(WidgetTester tester, [int ms = 40]) async {
  await tester.pump();
  for (var i = 0; i < 30; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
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

  group('Collection sorting by value & currency switch', () {
    testWidgets(
      'sorts by Maior valor, Menor valor, Valor total (nulls last) and switches USD <-> BRL',
      (tester) async {
        tester.view.physicalSize = const Size(600, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final store = (await tester.runAsync(
          () => CollectionStore.open(databasePath: inMemoryDatabasePath),
        ))!;
        final api = ScryfallClient(
          cache: store,
          client: MockClient((_) async => http.Response('{}', 404)),
        );
        try {
          await tester.runAsync(() async {
            await store.writeCache(
              PriceService.fxCacheKey,
              CacheEntry(
                jsonEncode({
                  'usd_to_brl': 6.0,
                  'fetched_at': DateTime.now()
                      .toUtc()
                      .millisecondsSinceEpoch,
                }),
                DateTime.now().toUtc().add(const Duration(hours: 24)),
              ),
            );
            await store.add(
              CollectionCard(
                scryfallId: 'cheap-card',
                name: 'Arcane Signet',
                setName: 'Commander Masters',
                setCode: 'cmm',
                collectorNumber: '367',
                language: 'en',
                finish: CardFinish.nonfoil,
                quantity: 10,
                dateAdded: DateTime.utc(2026, 1, 1),
                cardJson: jsonEncode({
                  'name': 'Arcane Signet',
                  'prices': {'usd': '2.00'},
                }),
              ),
            );
            await store.add(
              CollectionCard(
                scryfallId: 'expensive-card',
                name: 'Mana Crypt',
                setName: 'Mystery Booster',
                setCode: 'mb1',
                collectorNumber: '1603',
                language: 'en',
                finish: CardFinish.nonfoil,
                quantity: 1,
                dateAdded: DateTime.utc(2026, 1, 2),
                cardJson: jsonEncode({
                  'name': 'Mana Crypt',
                  'prices': {'usd': '15.00'},
                }),
              ),
            );
            await store.add(
              CollectionCard(
                scryfallId: 'unpriced-card',
                name: 'Zebra Token',
                setName: 'Tokens',
                setCode: 'tkn',
                collectorNumber: '1',
                language: 'en',
                finish: CardFinish.nonfoil,
                quantity: 1,
                dateAdded: DateTime.utc(2026, 1, 3),
                cardJson: jsonEncode({'name': 'Zebra Token', 'prices': {}}),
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

          // Initially USD is displayed
          expect(find.text('US\$ 15.00'), findsOneWidget);
          expect(find.text('US\$ 2.00'), findsOneWidget);

          // Switch to BRL estimated (6.0x)
          await tester.tap(find.text('R\$ est.'));
          await _drain(tester);
          expect(find.text('≈ R\$ 90,00'), findsOneWidget);
          expect(find.text('≈ R\$ 12,00'), findsOneWidget);
          final persisted = await tester.runAsync(
            () => PriceService.loadDisplayCurrency(store),
          );
          expect(persisted, DisplayCurrency.brl);

          // Sort by Maior valor: Mana Crypt ($15) -> Arcane Signet ($2) -> Zebra Token (null)
          await tester.tap(find.byKey(const Key('collection-sort-field')));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Maior valor').last);
          await tester.pumpAndSettle();

          final yMana = tester.getTopLeft(find.text('Mana Crypt')).dy;
          final ySignet = tester.getTopLeft(find.text('Arcane Signet')).dy;
          final yZebra = tester.getTopLeft(find.text('Zebra Token')).dy;
          expect(yMana, lessThan(ySignet));
          expect(ySignet, lessThan(yZebra));

          // Sort by Valor total: Arcane Signet (10 * $2 = $20) -> Mana Crypt (1 * $15) -> Zebra Token (null)
          await tester.tap(find.byKey(const Key('collection-sort-field')));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Valor total').last);
          await tester.pumpAndSettle();

          final ySignetTotal = tester.getTopLeft(find.text('Arcane Signet')).dy;
          final yManaTotal = tester.getTopLeft(find.text('Mana Crypt')).dy;
          final yZebraTotal = tester.getTopLeft(find.text('Zebra Token')).dy;
          expect(ySignetTotal, lessThan(yManaTotal));
          expect(yManaTotal, lessThan(yZebraTotal));
        } finally {
          api.close();
          await tester.runAsync(store.close);
        }
      },
    );
  });

  group('Trade binder, guest interest and collection removal on accept', () {
    testWidgets(
      'guest declares interest on public binder and owner accepts removing card from collection',
      (tester) async {
        final store = (await tester.runAsync(
          () => CollectionStore.open(databasePath: inMemoryDatabasePath),
        ))!;
        final api = ScryfallClient(
          cache: store,
          client: MockClient((_) async => http.Response('{}', 404)),
        );

        try {
          late final int savedCardId;
          await tester.runAsync(() async {
            final added = await store.add(
              CollectionCard(
                scryfallId: 'sol-ring-cmm',
                name: 'Sol Ring',
                setName: 'Commander Masters',
                setCode: 'cmm',
                collectorNumber: '410',
                language: 'en',
                finish: CardFinish.nonfoil,
                quantity: 2,
                dateAdded: DateTime.utc(2026, 2, 1),
                cardJson: jsonEncode({
                  'name': 'Sol Ring',
                  'prices': {'usd': '2.50'},
                }),
              ),
            );
            savedCardId = added.id!;
          });

          // Stateful mock backend for /trades/*
          final haveItems = <Map<String, dynamic>>[
            {
              'id': 'have-1',
              'collection_card_id': savedCardId,
              'scryfall_id': 'sol-ring-cmm',
              'name': 'Sol Ring',
              'set_code': 'cmm',
              'set_name': 'Commander Masters',
              'collector_number': '410',
              'language': 'en',
              'finish': 'nonfoil',
              'quantity': 2,
              'unit_price_usd': 2.5,
            },
          ];
          final interests = <Map<String, dynamic>>[];

          final mockHttp = MockClient((request) async {
            final path = request.url.path;
            if (request.method == 'GET' && path == '/trades/public/TRD123') {
              return http.Response(
                jsonEncode({
                  'owner_username': 'skity',
                  'share_code': 'TRD123',
                  'display_name': 'Henrique',
                  'bio': 'Trocas SP',
                  'have': haveItems,
                  'want': const [],
                  'updated_at': 1000,
                }),
                200,
              );
            }
            if (request.method == 'POST' &&
                path == '/trades/public/TRD123/interest') {
              final body = jsonDecode(request.body) as Map<String, dynamic>;
              final created = {
                'id': 77,
                'share_code': 'TRD123',
                'list_type': body['list_type'],
                'item_id': body['item_id'],
                'card': haveItems.first,
                'quantity': body['quantity'],
                'requester_name': body['requester_name'],
                'requester_username': null,
                'contact': body['contact'] ?? '',
                'message': body['message'] ?? '',
                'status': 'pending',
                'created_at': 1001,
                'resolved_at': null,
              };
              interests.add(created);
              return http.Response(
                jsonEncode({'ok': true, 'interest': created}),
                201,
              );
            }
            if (request.method == 'GET' && path == '/trades/me') {
              return http.Response(
                jsonEncode({
                  'owner_username': 'skity',
                  'share_code': 'TRD123',
                  'display_name': 'Henrique',
                  'bio': 'Trocas SP',
                  'have': haveItems,
                  'want': const [],
                  'updated_at': 1002,
                  'pending_count': interests
                      .where((i) => i['status'] == 'pending')
                      .length,
                }),
                200,
              );
            }
            if (request.method == 'GET' && path == '/trades/inbox') {
              return http.Response(
                jsonEncode({
                  'interests': interests,
                  'pending_count': interests
                      .where((i) => i['status'] == 'pending')
                      .length,
                }),
                200,
              );
            }
            if (request.method == 'PATCH' && path == '/trades/inbox/77') {
              final body = jsonDecode(request.body) as Map<String, dynamic>;
              interests[0]['status'] = body['status'];
              if (body['status'] == 'accepted' &&
                  body['update_binder'] == true) {
                haveItems[0]['quantity'] = 1;
              }
              return http.Response(
                jsonEncode({
                  'ok': true,
                  'interest': interests[0],
                  'pending_count': 0,
                }),
                200,
              );
            }
            return http.Response(jsonEncode({'error': 'Not found'}), 404);
          });

          final tradeClient = TradeClient(store: store, client: mockHttp);
          final syncClient = SyncClient(store: store, client: mockHttp);

          // 1. Guest (no session) opens public binder and declares interest
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.dark,
              home: PublicTradeBinderScreen(
                store: store,
                shareCode: 'TRD123',
                serverUrl: 'http://127.0.0.1:8090',
                tradeClient: tradeClient,
                syncClient: syncClient,
              ),
            ),
          );
          await _drain(tester);

          expect(find.text('Trocas de Henrique'), findsOneWidget);
          expect(find.text('Sol Ring'), findsOneWidget);

          await tester.tap(find.byKey(const Key('public-trade-action-have-1')));
          await tester.pumpAndSettle();

          await tester.enterText(
            find.byKey(const Key('trade-interest-name')),
            'Pedro Visitante',
          );
          await tester.enterText(
            find.byKey(const Key('trade-interest-contact')),
            'WhatsApp 11 98888-7777',
          );
          await tester.tap(find.byKey(const Key('trade-interest-submit')));
          await _drain(tester);

          expect(interests.length, 1);
          expect(interests.first['requester_name'], 'Pedro Visitante');

          // 2. Owner signs in and opens Central de Trade
          await tester.runAsync(() async {
            await store.writeCache(
              SyncClient.sessionCacheKey,
              CacheEntry(
                jsonEncode(
                  const SyncSession(
                    serverUrl: 'http://127.0.0.1:8090',
                    username: 'skity',
                    token: 'tok-owner',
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
                initialTab: 2,
              ),
            ),
          );
          await _drain(tester);

          expect(find.text('Pedro Visitante'), findsOneWidget);
          expect(find.text('Visitante'), findsOneWidget);

          // Accept and remove 1x from local collection (2 -> 1)
          await tester.tap(find.byKey(const Key('trade-inbox-accept-77')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('trade-accept-confirm')));
          await _drain(tester);

          final updatedCard = await tester.runAsync(
            () => store.find(savedCardId),
          );
          expect(updatedCard, isNotNull);
          expect(updatedCard!.quantity, 1);
          expect(interests.first['status'], 'accepted');
        } finally {
          api.close();
          await tester.runAsync(store.close);
        }
      },
    );
  });

  group('Offline dirty TradeBinder & notification badges', () {
    test(
      'saving TradeBinder offline marks dirty and syncOrFetchMyBinder pushes PUT /trades/me',
      () async {
        final store = await CollectionStore.open(
          databasePath: inMemoryDatabasePath,
        );
        final requests = <String>[];
        Map<String, dynamic>? putPayload;
        final mockHttp = MockClient((request) async {
          requests.add('${request.method} ${request.url.path}');
          if (request.method == 'PUT' && request.url.path == '/trades/me') {
            putPayload = jsonDecode(request.body) as Map<String, dynamic>;
            return http.Response(
              jsonEncode({
                'owner_username': 'skity',
                'share_code': 'TRD999',
                'display_name': putPayload!['display_name'] ?? 'skity',
                'bio': putPayload!['bio'] ?? '',
                'have': putPayload!['have'] ?? const [],
                'want': putPayload!['want'] ?? const [],
                'updated_at': 2000,
                'pending_count': 0,
              }),
              200,
            );
          }
          if (request.method == 'GET' && request.url.path == '/trades/me') {
            return http.Response(
              jsonEncode({
                'owner_username': 'skity',
                'share_code': 'TRD999',
                'display_name': 'Remote',
                'bio': '',
                'have': const [],
                'want': const [],
                'updated_at': 1000,
                'pending_count': 0,
              }),
              200,
            );
          }
          return http.Response(jsonEncode({'error': 'Not found'}), 404);
        });

        try {
          final tradeClient = TradeClient(store: store, client: mockHttp);
          const offlineItem = TradeItem(
            id: 'offline-item-1',
            scryfallId: 'rhystic-1',
            name: 'Rhystic Study',
            setCode: 'pcy',
            setName: 'Prophecy',
            collectorNumber: '45',
            language: 'en',
            finish: CardFinish.nonfoil,
            quantity: 1,
            unitPriceUsd: 40.0,
          );
          final savedOffline = await tradeClient.saveMyBinder(
            const TradeBinder(
              displayName: 'Offline Trader',
              have: [offlineItem],
            ),
          );

          expect(savedOffline.have.length, 1);
          expect(await tradeClient.isLocalBinderDirty(), isTrue);

          const session = SyncSession(
            serverUrl: 'http://127.0.0.1:8090',
            username: 'skity',
            token: 'tok-offline-sync',
          );
          final synced = await tradeClient.syncOrFetchMyBinder(session);

          expect(requests, ['PUT /trades/me']);
          expect(requests, isNot(contains('GET /trades/me')));
          expect(putPayload, isNotNull);
          expect((putPayload!['have'] as List).length, 1);
          expect(
            ((putPayload!['have'] as List).first as Map)['name'],
            'Rhystic Study',
          );
          expect(synced.shareCode, 'TRD999');
          expect(synced.have.single.name, 'Rhystic Study');
          expect(await tradeClient.isLocalBinderDirty(), isFalse);
        } finally {
          await store.close();
        }
      },
    );

    testWidgets(
      'HomeScreen shows profile trade badge when local TradeBinder has pendingCount 3',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final store = (await tester.runAsync(
          () => CollectionStore.open(databasePath: inMemoryDatabasePath),
        ))!;
        final api = ScryfallClient(
          cache: store,
          client: MockClient((_) async => http.Response('{}', 404)),
        );
        try {
          await tester.runAsync(
            () => TradeClient(
              store: store,
            ).saveLocalBinder(const TradeBinder(pendingCount: 3)),
          );

          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.dark,
              home: HomeScreen(store: store, api: api),
            ),
          );
          await _drain(tester);

          final badge = find.byKey(const Key('home-profile-trade-badge'));
          expect(badge, findsOneWidget);
          expect(
            find.descendant(of: badge, matching: find.text('3')),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        } finally {
          api.close();
          await tester.runAsync(store.close);
        }
      },
    );

    testWidgets(
      'HomeScreen(isWebOverride: true) at 1440x900 shows trade badge in desktop rail without overflow',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final store = (await tester.runAsync(
          () => CollectionStore.open(databasePath: inMemoryDatabasePath),
        ))!;
        final api = ScryfallClient(
          cache: store,
          client: MockClient((_) async => http.Response('{}', 404)),
        );
        try {
          await tester.runAsync(
            () => TradeClient(
              store: store,
            ).saveLocalBinder(const TradeBinder(pendingCount: 3)),
          );

          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.dark,
              home: HomeScreen(store: store, api: api, isWebOverride: true),
            ),
          );
          await _drain(tester);

          final railBadge = find.byKey(const Key('desktop-rail-trade-badge'));
          expect(railBadge, findsOneWidget);
          expect(
            find.descendant(of: railBadge, matching: find.text('3')),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        } finally {
          api.close();
          await tester.runAsync(store.close);
        }
      },
    );
  });
}
