import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mtg_vault/data/api_cache.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/data/sync_client.dart';
import 'package:mtg_vault/domain/collection_card.dart';
import 'package:mtg_vault/features/life_counter/companion_models.dart';
import 'package:mtg_vault/features/life_counter/life_counter_screen.dart';
import 'package:mtg_vault/features/life_counter/room_state_patch.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  testWidgets('dice menu displays all 9 buttons in a single-screen grid',
      (tester) async {
    final store = (await tester.runAsync(
      () => CollectionStore.open(databasePath: inMemoryDatabasePath),
    ))!;
    addTearDown(() async => tester.runAsync(store.close));

    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: LifeCounterScreen(store: store),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.casino));
    await tester.pumpAndSettle();

    expect(find.text('Ferramentas da Mesa'), findsOneWidget);
    for (final label in const [
      '1º Jogador',
      'Rolar D20',
      'Moeda',
      'Jogadores',
      'Layout',
      'Vida Inicial',
      'Reiniciar',
      'Sala Ao Vivo',
      'Salvar',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
  });

  test('SyncClient detects outdated sync server when creating or fetching room',
      () async {
    final store = await CollectionStore.open(
      databasePath: inMemoryDatabasePath,
    );
    addTearDown(store.close);

    final outdatedClient = SyncClient(
      store: store,
      client: MockClient((req) async {
        if (req.method == 'POST' && req.url.path == '/rooms') {
          return http.Response(
            jsonEncode({'error': 'Usuário e senha obrigatórios.'}),
            400,
          );
        }
        return http.Response(
          jsonEncode({'error': 'Rota não encontrada.'}),
          404,
        );
      }),
    );

    await expectLater(
      outdatedClient.createMatchRoom('http://192.168.15.4:8090', {'players': []}),
      throwsA(
        isA<SyncException>().having(
          (e) => e.message,
          'message',
          contains('server.py'),
        ),
      ),
    );

    await expectLater(
      outdatedClient.fetchMatchRoom('http://192.168.15.4:8090', 'AB12CD'),
      throwsA(
        isA<SyncException>().having(
          (e) => e.message,
          'message',
          contains('server.py'),
        ),
      ),
    );
  });

  test('collection & folders snapshot round-trip and SyncClient.checkServerHealth',
      () async {
    final source = await CollectionStore.open(
      databasePath: inMemoryDatabasePath,
    );
    final target = await CollectionStore.open(
      databasePath: inMemoryDatabasePath,
    );
    addTearDown(source.close);
    addTearDown(target.close);

    final folder = await source.createCollection('Pasta Commander');
    await source.add(
      CollectionCard(
        collectionId: folder.id,
        scryfallId: 'sol-ring-1',
        name: 'Sol Ring',
        setName: 'Commander Masters',
        setCode: 'cmm',
        collectorNumber: '410',
        language: 'en',
        finish: CardFinish.foil,
        quantity: 2,
        dateAdded: DateTime.utc(2026, 11, 1),
      ),
    );

    final snapshot = await source.exportCollectionSnapshot();
    final imported = await target.importCollectionSnapshot(snapshot);
    expect(imported, 1);

    final targetFolders = await target.collections();
    expect(targetFolders.any((c) => c.name == 'Pasta Commander'), isTrue);
    final importedFolder = targetFolders.firstWhere(
      (c) => c.name == 'Pasta Commander',
    );
    final targetCards = await target.list(collectionId: importedFolder.id);
    expect(targetCards.length, 1);
    expect(targetCards.single.name, 'Sol Ring');
    expect(targetCards.single.quantity, 2);

    // Server health check (v2 compatible vs v1 outdated)
    final client = SyncClient(
      store: source,
      client: MockClient((req) async {
        if (req.url.host == 'ok.local') {
          return http.Response(
            jsonEncode({
              'ok': true,
              'protocol_version': 2,
              'features': ['sync', 'sync_collection', 'share_decks', 'match_rooms'],
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'ok': true}), 200);
      }),
    );

    final okHealth = await client.checkServerHealth('http://ok.local:8090');
    expect(okHealth.isCompatible, isTrue);

    final oldHealth = await client.checkServerHealth('http://old.local:8090');
    expect(oldHealth.isCompatible, isFalse);
    expect(oldHealth.missingFeatures, contains('match_rooms'));
  });

  test(
    'SyncClient sends X-Room-Token across room APIs, supports patchMatchRoom and subscribeMatchRoomEvents SSE',
    () async {
      final store = await CollectionStore.open(
        databasePath: inMemoryDatabasePath,
      );
      addTearDown(store.close);

      final seenTokens = <String, String?>{};
      final sseController = StreamController<List<int>>();

      final client = SyncClient(
        store: store,
        client: MockClient.streaming((req, bodyStream) async {
          await bodyStream.drain<void>();
          seenTokens['${req.method} ${req.url.path}'] =
              req.headers['X-Room-Token'];

          if (req.method == 'GET' && req.url.path == '/rooms/SEC123/events') {
            return http.StreamedResponse(
              sseController.stream,
              200,
              headers: {'content-type': 'text/event-stream; charset=utf-8'},
            );
          }

          final payload = switch ('${req.method} ${req.url.path}') {
            'POST /rooms' => {
                'code': 'SEC123',
                'version': 1,
                'state': {'player_count': 2, 'players': []},
              },
            'GET /rooms/SEC123' => {
                'code': 'SEC123',
                'version': 1,
                'state': {'player_count': 2, 'players': []},
              },
            'PUT /rooms/SEC123' => {
                'code': 'SEC123',
                'version': 2,
                'state': {'player_count': 2, 'players': []},
              },
            'PATCH /rooms/SEC123' => {
                'code': 'SEC123',
                'version': 3,
                'state': {
                  'player_count': 2,
                  'players': [
                    {'life': 38},
                    {'life': 40},
                  ],
                },
              },
            _ => {'error': 'Not found'},
          };
          final status = payload.containsKey('error') ? 404 : 200;
          return http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode(payload))),
            status,
          );
        }),
      );

      const tok = 'room-secret-token';
      await client.createMatchRoom(
        'http://127.0.0.1:9090',
        {'players': []},
        roomToken: tok,
      );
      await client.fetchMatchRoom(
        'http://127.0.0.1:9090',
        'SEC123',
        roomToken: tok,
      );
      await client.updateMatchRoom(
        'http://127.0.0.1:9090',
        'SEC123',
        {'players': []},
        roomToken: tok,
      );
      final patched = await client.patchMatchRoom(
        'http://127.0.0.1:9090',
        'SEC123',
        {
          'player_index': 0,
          'player_patch': {'life_delta': -2},
        },
        roomToken: tok,
      );
      expect(patched.version, 3);

      final received = <MatchRoomSnapshot>[];
      final sub = client
          .subscribeMatchRoomEvents(
            'http://127.0.0.1:9090',
            'SEC123',
            roomToken: tok,
          )
          .listen(received.add);

      sseController.add(
        utf8.encode(
          ': keep-alive\n\nevent: state\ndata: ${jsonEncode({
            'code': 'SEC123',
            'version': 3,
            'state': {
              'player_count': 2,
              'players': [
                {'life': 38},
                {'life': 40},
              ],
            },
          })}\n\n',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 40));
      await sub.cancel();
      await sseController.close();

      expect(received.length, 1);
      expect(received.single.version, 3);
      expect(seenTokens, {
        'POST /rooms': tok,
        'GET /rooms/SEC123': tok,
        'PUT /rooms/SEC123': tok,
        'PATCH /rooms/SEC123': tok,
        'GET /rooms/SEC123/events': tok,
      });
    },
  );

  testWidgets(
    'default aroundTable orientation faces side players outward across 2, 3, 4, 5, and 6 players',
    (tester) async {
      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      addTearDown(() async => tester.runAsync(store.close));

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: LifeCounterScreen(store: store),
        ),
      );
      await tester.pumpAndSettle();

      List<int> currentQuarterTurns() => [
        for (final box in tester.widgetList<RotatedBox>(find.byType(RotatedBox)))
          box.quarterTurns,
      ];

      // Default 4 players: left column = 1, right column = 3
      expect(currentQuarterTurns(), [1, 3, 1, 3]);

      Future<void> switchPlayerCount(int count) async {
        await tester.tap(find.byIcon(Icons.casino));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Jogadores'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('$count jogadores'));
        await tester.pumpAndSettle();
      }

      await switchPlayerCount(2);
      expect(currentQuarterTurns(), [2, 0]);

      await switchPlayerCount(3);
      expect(currentQuarterTurns(), [2, 1, 3]);

      await switchPlayerCount(5);
      expect(currentQuarterTurns(), [1, 3, 1, 0, 3]);

      await switchPlayerCount(6);
      expect(currentQuarterTurns(), [1, 2, 3, 1, 0, 3]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'middle shortcut bar shows all 5 quick actions without overlapping names or life totals and triggers actions cleanly',
    (tester) async {
      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      addTearDown(() async => tester.runAsync(store.close));

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: LifeCounterScreen(store: store),
        ),
      );
      await tester.pumpAndSettle();

      const centerIcons = [
        Icons.casino,
        Icons.explore_outlined,
        Icons.style_outlined,
        Icons.restart_alt,
        Icons.wifi_tethering,
      ];

      Future<void> verifyBarNoOverlap(int playerCount) async {
        final barRects = [
          for (final icon in centerIcons) ...[
            () {
              final finder = find.byIcon(icon);
              expect(finder, findsOneWidget);
              return tester.getRect(finder);
            }(),
          ],
        ];
        final combinedBarRect = barRects.reduce((a, b) => a.expandToInclude(b));

        for (var i = 1; i <= playerCount; i++) {
          final nameRect = tester.getRect(find.text('Jogador $i'));
          expect(
            combinedBarRect.overlaps(nameRect),
            isFalse,
            reason:
                'Jogador $i name ($nameRect) overlapped middle bar ($combinedBarRect) in $playerCount-player mode',
          );
        }
        for (final lifeEl in find.text('40').evaluate()) {
          final lifeBox = lifeEl.renderObject! as RenderBox;
          final lifeRect =
              lifeBox.localToGlobal(Offset.zero) & lifeBox.size;
          expect(
            combinedBarRect.overlaps(lifeRect),
            isFalse,
            reason:
                'Life total ($lifeRect) overlapped middle bar ($combinedBarRect) in $playerCount-player mode',
          );
        }
      }

      for (final count in [4, 2, 3, 5, 6]) {
        if (count != 4) {
          await tester.tap(find.byIcon(Icons.casino));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Jogadores'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('$count jogadores'));
          await tester.pumpAndSettle();
        }
        await verifyBarNoOverlap(count);
      }

      // Change life and verify Reiniciar confirmation flow
      await tester.tap(find.byIcon(Icons.remove).first);
      await tester.pump();
      expect(find.text('39'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.restart_alt));
      await tester.pumpAndSettle();
      expect(find.text('Reiniciar mesa?'), findsOneWidget);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(find.text('39'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.restart_alt));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reiniciar'));
      await tester.pumpAndSettle();
      expect(find.text('39'), findsNothing);
      expect(find.text('40'), findsNWidgets(6));

      // Style button opens Deck / Cmdr (or commander picker when no decks)
      await tester.tap(find.byIcon(Icons.style_outlined));
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Definir Comandante'), findsOneWidget);
      await tester.tap(find.text('Fechar'));
      await tester.pumpAndSettle();

      // Wi-Fi tethering button opens Sala Multiplayer
      await tester.tap(find.byIcon(Icons.wifi_tethering));
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Sala Multiplayer'), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // Explore button animates 1º Jogador
      await tester.tap(find.byIcon(Icons.explore_outlined));
      for (var step = 0;
          step < 30 && find.text('COMEÇA').evaluate().isEmpty;
          step++) {
        await tester.pump(const Duration(milliseconds: 120));
      }
      expect(find.text('COMEÇA'), findsOneWidget);

      expect(tester.takeException(), isNull);
    },
  );

  test('applyRoomStatePatch handles release_seat and CachedActiveRoom enforces 6h TTL', () {
    final initial = <String, dynamic>{
      'player_count': 4,
      'starting_life': 40,
      'monarch_index': null,
      'players': [
        {'name': 'Host', 'claimed_by': 'host-1', 'life': 40},
        {
          'name': 'Carlos',
          'claimed_by': 'guest-stuck',
          'life': 27,
          'poison': 3,
          'commander_name': 'Atraxa',
          'commander_damage': {'0': 6},
        },
        {'name': 'Jogador 3', 'life': 40},
        {'name': 'Jogador 4', 'life': 40},
      ],
    };

    final released = applyRoomStatePatch(initial, {'release_seat': 1});
    final players = released['players'] as List;
    final seat1 = players[1] as Map<String, dynamic>;
    expect(seat1.containsKey('claimed_by'), isFalse);
    expect(seat1['name'], 'Jogador 2');
    expect(seat1['life'], 27);
    expect(seat1['poison'], 3);
    expect(seat1['commander_name'], 'Atraxa');
    expect((seat1['commander_damage'] as Map)['0'], 6);
    expect(((initial['players'] as List)[1] as Map)['claimed_by'], 'guest-stuck');

    expect(
      () => applyRoomStatePatch(initial, {'release_seat': 4}),
      throwsFormatException,
    );
    expect(
      () => applyRoomStatePatch(initial, {'release_seat': '1'}),
      throwsFormatException,
    );

    final now = DateTime.utc(2026, 12, 9, 12, 0);
    final fresh = CachedActiveRoom(
      roomCode: 'AB12CD',
      serverUrl: 'http://192.168.15.4:8090',
      token: 'tok-1',
      isRoomHost: true,
      mySeatIndex: 2,
      savedAt: now.subtract(const Duration(hours: 5, minutes: 59)),
    );
    final decodedFresh = CachedActiveRoom.tryDecode(
      jsonEncode(fresh.toJson()),
      now: now,
    );
    expect(decodedFresh, isNotNull);
    expect(decodedFresh!.roomCode, 'AB12CD');
    expect(decodedFresh.serverUrl, 'http://192.168.15.4:8090');
    expect(decodedFresh.token, 'tok-1');
    expect(decodedFresh.isRoomHost, isTrue);
    expect(decodedFresh.mySeatIndex, 2);
    expect(
      decodedFresh.toPayload(),
      const RoomQrPayload(
        serverUrl: 'http://192.168.15.4:8090',
        code: 'AB12CD',
        token: 'tok-1',
      ),
    );

    final expired = CachedActiveRoom(
      roomCode: 'AB12CD',
      serverUrl: 'http://192.168.15.4:8090',
      isRoomHost: false,
      mySeatIndex: 1,
      savedAt: now.subtract(const Duration(hours: 6, minutes: 1)),
    );
    expect(
      CachedActiveRoom.tryDecode(jsonEncode(expired.toJson()), now: now),
      isNull,
    );
    expect(CachedActiveRoom.tryDecode('', now: now), isNull);
  });

  testWidgets(
    'active room cache persists non-local room, offers 1-tap reconnect on fresh LifeCounterScreen restoring seat & host, and clears on _leaveRoom',
    (tester) async {
      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      addTearDown(() async => tester.runAsync(store.close));

      var version = 1;
      Map<String, dynamic> roomState = {
        'player_count': 4,
        'starting_life': 40,
        'monarch_index': null,
        'players': [
          {'name': 'HostMesa', 'claimed_by': 'host-id', 'life': 40},
          {'name': 'Jogador 2', 'life': 35},
          {'name': 'Jogador 3', 'life': 40},
          {'name': 'Jogador 4', 'life': 40},
        ],
      };

      final syncHttp = MockClient((req) async {
        if (req.method == 'POST' && req.url.path == '/rooms') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          roomState = (body['state'] as Map).cast<String, dynamic>();
          version = 1;
          return http.Response(
            jsonEncode({'code': 'REC999', 'version': version, 'state': roomState}),
            200,
          );
        }
        if (req.method == 'GET' && req.url.path == '/rooms/REC999') {
          return http.Response(
            jsonEncode({'code': 'REC999', 'version': version, 'state': roomState}),
            200,
          );
        }
        if (req.method == 'PATCH' && req.url.path == '/rooms/REC999') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          roomState = applyRoomStatePatch(roomState, body);
          version++;
          return http.Response(
            jsonEncode({'code': 'REC999', 'version': version, 'state': roomState}),
            200,
          );
        }
        return http.Response(jsonEncode({'error': 'Not found'}), 404);
      });

      Future<void> flushRealAsync([int ms = 80]) async {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(Duration(milliseconds: ms)),
        );
        await tester.pumpAndSettle();
      }

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      // 1. Host creates room REC999 -> active_room cache is saved
      await tester.pumpWidget(
        MaterialApp(
          home: LifeCounterScreen(store: store, syncHttpClient: syncHttp),
        ),
      );
      await flushRealAsync();

      await tester.tap(find.byIcon(Icons.wifi_tethering));
      await flushRealAsync();
      await tester.enterText(
        find.widgetWithText(TextField, 'Nome (Entrar como convidado)'),
        'HostMesa',
      );
      await tester.tap(find.text('Criar Sala'));
      await flushRealAsync();
      expect(find.text('AO VIVO • REC999'), findsOneWidget);

      final cachedEntry = await tester.runAsync(
        () => store.readCache(CachedActiveRoom.cacheKey),
      );
      final cached = CachedActiveRoom.tryDecode(cachedEntry?.body);
      expect(cached, isNotNull);
      expect(cached!.roomCode, 'REC999');
      expect(cached.isRoomHost, isTrue);
      expect(cached.mySeatIndex, 0);

      // Simulate accidental reload by mounting a fresh LifeCounterScreen with same store
      await tester.pumpWidget(const SizedBox());
      await flushRealAsync();
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: LifeCounterScreen(store: store, syncHttpClient: syncHttp),
        ),
      );
      await flushRealAsync();

      expect(find.text('Reconectar à sala REC999'), findsOneWidget);
      await tester.tap(find.text('Reconectar à sala REC999'));
      await flushRealAsync();

      expect(find.text('AO VIVO • REC999'), findsOneWidget);

      // Host role was restored (Gerenciar vagas visible in Room dialog)
      await tester.tap(find.text('AO VIVO • REC999'));
      await flushRealAsync();
      expect(find.text('Gerenciar vagas'), findsOneWidget);

      // Leaving room clears active_room cache
      await tester.tap(find.text('Sair da sala'));
      await flushRealAsync();

      final clearedEntry = await tester.runAsync(
        () => store.readCache(CachedActiveRoom.cacheKey),
      );
      expect(CachedActiveRoom.tryDecode(clearedEntry?.body), isNull);

      // Fresh screen after leaving does NOT offer reconnect
      await tester.pumpWidget(const SizedBox());
      await flushRealAsync();
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: LifeCounterScreen(store: store, syncHttpClient: syncHttp),
        ),
      );
      await flushRealAsync();
      expect(find.text('Reconectar à sala REC999'), findsNothing);

      // Expired cache (> 6h) also does NOT offer reconnect
      await tester.runAsync(
        () => store.writeCache(
          CachedActiveRoom.cacheKey,
          CacheEntry(
            jsonEncode(
              CachedActiveRoom(
                roomCode: 'OLD123',
                serverUrl: 'http://127.0.0.1:8090',
                isRoomHost: false,
                mySeatIndex: 1,
                savedAt: DateTime.now().toUtc().subtract(
                  const Duration(hours: 7),
                ),
              ).toJson(),
            ),
            DateTime.utc(2099),
          ),
        ),
      );
      await tester.pumpWidget(const SizedBox());
      await flushRealAsync();
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: LifeCounterScreen(store: store, syncHttpClient: syncHttp),
        ),
      );
      await flushRealAsync();
      expect(find.text('Reconectar à sala OLD123'), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await flushRealAsync();
      expect(tester.takeException(), isNull);
    },
  );
}
