import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mtg_vault/core/app_theme.dart';
import 'package:mtg_vault/data/api_cache.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/data/sync_client.dart';
import 'package:mtg_vault/domain/deck.dart';
import 'package:mtg_vault/features/sync/sync_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<CollectionStore> _openIsolatedStore() async {
  final dir = await Directory.systemTemp.createTemp('mtg_wave0_sync_test_');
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
    dir = await Directory.systemTemp.createTemp('mtg_wave0_widget_test_');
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

Future<void> _writeSession(
  CollectionStore store, {
  required String serverUrl,
  String username = 'skity',
  String token = 'tok-wave0',
}) {
  return store.writeCache(
    SyncClient.sessionCacheKey,
    CacheEntry(
      jsonEncode({
        'server_url': serverUrl,
        'username': username,
        'token': token,
        'must_change_password': false,
      }),
      DateTime.utc(2099),
    ),
  );
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() predicate, {
  int maxSteps = 100,
}) async {
  await tester.pump();
  for (var i = 0; i < maxSteps; i++) {
    final loadingGone =
        find.byType(LinearProgressIndicator).evaluate().isEmpty &&
        find.byType(CircularProgressIndicator).evaluate().isEmpty;
    if (loadingGone && predicate()) break;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('Deck updatedAt on setDeckCardQuantity / removeDeckCard', () {
    test(
      'setDeckCardQuantity and removeDeckCard advance deck.updatedAt and win LWW merge',
      () async {
        final store = await _openIsolatedStore();
        final deck = await store.createDeck(name: 'Boros Aggro');
        final added = await store.addCardToDeck(
          DeckCard(
            deckId: deck.id!,
            scryfallId: 'lightning-bolt',
            name: 'Lightning Bolt',
            setCode: 'lea',
            collectorNumber: '161',
            quantity: 1,
          ),
        );

        final afterAdd = (await store.decks()).single.updatedAt;
        await Future<void>.delayed(const Duration(milliseconds: 15));

        await store.setDeckCardQuantity(added.id!, 3);
        final afterSetQty = (await store.decks()).single.updatedAt;
        expect(
          afterSetQty.millisecondsSinceEpoch,
          greaterThan(afterAdd.millisecondsSinceEpoch),
        );

        final staleSnapshot = {
          'version': 1,
          'decks': [
            {
              'name': 'Boros Aggro',
              'format': 'commander',
              'description': '',
              'tags': <String>[],
              'custom_categories': <String>[],
              'created_at': deck.createdAt.toUtc().millisecondsSinceEpoch,
              'updated_at': afterAdd.toUtc().millisecondsSinceEpoch,
              'cards': [
                {
                  'scryfall_id': 'lightning-bolt',
                  'name': 'Lightning Bolt',
                  'set_code': 'lea',
                  'collector_number': '161',
                  'language': 'en',
                  'finish': 'nonfoil',
                  'zone': 'mainboard',
                  'quantity': 1,
                  'primary_category': 'Sem categoria',
                  'categories': <String>['Sem categoria'],
                },
              ],
            },
          ],
        };

        // Quantidade local (3) vence o snapshot mais antigo (1) no merge LWW
        expect(await store.importDecksSnapshot(staleSnapshot), 0);
        expect((await store.deckCards(deck.id!)).single.quantity, 3);

        await Future<void>.delayed(const Duration(milliseconds: 15));
        await store.removeDeckCard(added.id!);
        final afterRemove = (await store.decks()).single.updatedAt;
        expect(
          afterRemove.millisecondsSinceEpoch,
          greaterThan(afterSetQty.millisecondsSinceEpoch),
        );
        expect(await store.deckCards(deck.id!), isEmpty);

        // Remoção local vence snapshot mais antigo no merge LWW
        expect(await store.importDecksSnapshot(staleSnapshot), 0);
        expect(await store.deckCards(deck.id!), isEmpty);
      },
    );
  });

  group('SyncClient failover & /sync/history error propagation', () {
    test(
      'alternateOfficialServerUrl toggles official URLs and returns null for custom URLs',
      () {
        expect(
          SyncClient.alternateOfficialServerUrl(SyncClient.localLanServerUrl),
          SyncClient.externalTunnelServerUrl,
        );
        expect(
          SyncClient.alternateOfficialServerUrl(
            '${SyncClient.externalTunnelServerUrl}/',
          ),
          SyncClient.localLanServerUrl,
        );
        expect(
          SyncClient.alternateOfficialServerUrl('http://127.0.0.1:8090'),
          isNull,
        );
      },
    );

    test(
      'pullAll & pushAll failover LAN -> Tunnel on ClientException and persist active serverUrl',
      () async {
        final store = await _openIsolatedStore();
        await _writeSession(store, serverUrl: SyncClient.localLanServerUrl);
        final session = (await store.readCache(SyncClient.sessionCacheKey))!;
        final initialSession = SyncClient.parseSessionEntry(session)!;

        final requests = <String>[];
        final client = SyncClient(
          store: store,
          client: MockClient((req) async {
            final full = '${req.method} ${req.url}';
            requests.add(full);
            if (req.url.toString().startsWith(SyncClient.localLanServerUrl)) {
              throw http.ClientException('Connection timed out', req.url);
            }
            if (req.method == 'GET' && req.url.path == '/sync/decks') {
              return http.Response(
                jsonEncode({
                  'version': 1,
                  'decks': [
                    {
                      'name': 'Deck Túnel',
                      'format': 'commander',
                      'description': '',
                      'tags': <String>[],
                      'custom_categories': <String>[],
                      'created_at': 1000,
                      'updated_at': 2000,
                      'cards': <Object>[],
                    },
                  ],
                }),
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
              return http.Response(
                jsonEncode({
                  'version': 1,
                  'collections': [
                    {'name': 'Minha coleção'},
                  ],
                  'cards': <Object>[],
                }),
                200,
              );
            }
            if (req.method == 'PUT' && req.url.path.startsWith('/sync/')) {
              return http.Response(jsonEncode({'ok': true}), 200);
            }
            return http.Response('{}', 404);
          }),
        );

        final pulled = await client.pullAll(initialSession);
        expect(pulled.decks, 1);

        final afterPullSession = await client.loadSession();
        expect(afterPullSession, isNotNull);
        expect(afterPullSession!.serverUrl, SyncClient.externalTunnelServerUrl);

        // Na sequência, pushAll com a sessão atualizada usa diretamente o túnel
        requests.clear();
        final pushed = await client.pushAll(afterPullSession);
        expect(pushed.decks, 1);
        expect(
          requests.every(
            (r) => r.contains(SyncClient.externalTunnelServerUrl),
          ),
          isTrue,
        );
      },
    );

    test(
      'tryAutoSync fails over Tunnel -> LAN and uses updated activeSession for TradeClient',
      () async {
        final store = await _openIsolatedStore();
        await _writeSession(
          store,
          serverUrl: SyncClient.externalTunnelServerUrl,
        );

        final requests = <String>[];
        final client = SyncClient(
          store: store,
          client: MockClient((req) async {
            requests.add('${req.method} ${req.url}');
            if (req.url.toString().startsWith(
                  SyncClient.externalTunnelServerUrl,
                )) {
              throw http.ClientException('Network unreachable', req.url);
            }
            if (req.method == 'GET' && req.url.path == '/sync/decks') {
              return http.Response(
                jsonEncode({'version': 1, 'decks': <Object>[]}),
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
              return http.Response(
                jsonEncode({
                  'version': 1,
                  'collections': [
                    {'name': 'Minha coleção'},
                  ],
                  'cards': <Object>[],
                }),
                200,
              );
            }
            if (req.method == 'PUT' && req.url.path.startsWith('/sync/')) {
              return http.Response(jsonEncode({'ok': true}), 200);
            }
            if (req.method == 'GET' && req.url.path == '/trades/me') {
              return http.Response(
                jsonEncode({
                  'username': 'skity',
                  'display_name': 'skity',
                  'bio': '',
                  'share_code': 'TRD123',
                  'updated_at': 1000,
                  'have': <Object>[],
                  'want': <Object>[],
                }),
                200,
              );
            }
            return http.Response('{}', 404);
          }),
        );

        final summary = await client.tryAutoSync(force: true);
        expect(summary, isNotNull);

        final session = await client.loadSession();
        expect(session!.serverUrl, SyncClient.localLanServerUrl);
        expect(
          requests,
          contains('GET ${SyncClient.localLanServerUrl}/trades/me'),
        );
      },
    );

    test(
      'HTTP 401 on LAN does NOT failover to tunnel and throws SyncException immediately',
      () async {
        final store = await _openIsolatedStore();
        await _writeSession(store, serverUrl: SyncClient.localLanServerUrl);
        final session = (await SyncClient(store: store).loadSession())!;

        final requests = <String>[];
        final client = SyncClient(
          store: store,
          client: MockClient((req) async {
            requests.add('${req.method} ${req.url}');
            return http.Response(
              jsonEncode({'error': 'Token expirado.'}),
              401,
            );
          }),
        );

        await expectLater(
          () => client.pullAll(session),
          throwsA(
            isA<SyncException>()
                .having((e) => e.statusCode, 'statusCode', 401)
                .having((e) => e.message, 'message', 'Token expirado.'),
          ),
        );
        expect(requests, ['GET ${SyncClient.localLanServerUrl}/sync/decks']);
      },
    );

    test(
      'HTTP 500 on GET /sync/history during pullAll throws SyncException',
      () async {
        final store = await _openIsolatedStore();
        await _writeSession(store, serverUrl: 'http://127.0.0.1:8090');
        final session = (await SyncClient(store: store).loadSession())!;

        final client = SyncClient(
          store: store,
          client: MockClient((req) async {
            if (req.method == 'GET' && req.url.path == '/sync/decks') {
              return http.Response(
                jsonEncode({'version': 1, 'decks': <Object>[]}),
                200,
              );
            }
            if (req.method == 'GET' && req.url.path == '/sync/history') {
              return http.Response(
                jsonEncode({'error': 'Falha interna no histórico.'}),
                500,
              );
            }
            return http.Response('{}', 404);
          }),
        );

        await expectLater(
          () => client.pullAll(session),
          throwsA(
            isA<SyncException>()
                .having((e) => e.statusCode, 'statusCode', 500)
                .having(
                  (e) => e.message,
                  'message',
                  'Falha interna no histórico.',
                ),
          ),
        );
      },
    );
  });

  group('SyncScreen 1-tap server presets', () {
    testWidgets(
      'tapping sync-preset-tunnel and sync-preset-lan fills the server field',
      (tester) async {
        final store = await _openWidgetIsolatedStore(tester);
        final mockHttp = MockClient((req) async {
          if (req.method == 'GET' && req.url.path == '/health') {
            return http.Response(
              jsonEncode({
                'ok': true,
                'protocol_version': 2,
                'features': [
                  'sync',
                  'sync_collection',
                  'share_decks',
                  'match_rooms',
                ],
              }),
              200,
            );
          }
          return http.Response('{}', 404);
        });
        final syncClient = SyncClient(store: store, client: mockHttp);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: SyncScreen(store: store, syncClient: syncClient),
          ),
        );
        await _pumpUntil(
          tester,
          () => find.text('Entrar na sua conta').evaluate().isNotEmpty,
        );

        final serverField = find.widgetWithText(
          TextField,
          'Endereço do servidor',
        );
        expect(serverField, findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('sync-preset-tunnel')));
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(serverField).controller!.text,
          SyncClient.externalTunnelServerUrl,
        );

        await tester.tap(find.byKey(const ValueKey('sync-preset-lan')));
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(serverField).controller!.text,
          SyncClient.localLanServerUrl,
        );
      },
    );

    testWidgets(
      'connected SyncScreen shows switch chips and updates session serverUrl in 1 tap',
      (tester) async {
        final store = await _openWidgetIsolatedStore(tester);
        await tester.runAsync(
          () => _writeSession(store, serverUrl: SyncClient.localLanServerUrl),
        );
        final mockHttp = MockClient((req) async {
          if (req.method == 'GET' && req.url.path == '/health') {
            return http.Response(
              jsonEncode({
                'ok': true,
                'protocol_version': 2,
                'features': [
                  'sync',
                  'sync_collection',
                  'share_decks',
                  'match_rooms',
                ],
              }),
              200,
            );
          }
          return http.Response('{}', 404);
        });
        final syncClient = SyncClient(store: store, client: mockHttp);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: SyncScreen(store: store, syncClient: syncClient),
          ),
        );
        await _pumpUntil(
          tester,
          () => find.text('Conectado como skity').evaluate().isNotEmpty,
        );

        expect(
          find.text('Alternância automática Wi-Fi ↔ externo ativa'),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const ValueKey('sync-switch-tunnel')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pumpAndSettle();

        expect(find.text(SyncClient.externalTunnelServerUrl), findsOneWidget);
        final updated = (await tester.runAsync(syncClient.loadSession))!;
        expect(updated.serverUrl, SyncClient.externalTunnelServerUrl);

        await tester.tap(find.byKey(const ValueKey('sync-switch-lan')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pumpAndSettle();

        expect(find.text(SyncClient.localLanServerUrl), findsOneWidget);
        final reverted = (await tester.runAsync(syncClient.loadSession))!;
        expect(reverted.serverUrl, SyncClient.localLanServerUrl);
      },
    );
  });
}
