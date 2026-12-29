import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/data/sync_client.dart';
import 'package:mtg_vault/features/life_counter/local_room_host.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test(
    'LocalMatchRoomHost enforces room token (401), exposes minimal /health + /rooms only, supports concurrent PATCH + SSE, and stops cleanly',
    () async {
      final host = LocalMatchRoomHost(
        bindHost: '127.0.0.1',
        sseKeepAliveInterval: const Duration(milliseconds: 200),
      );
      final initialState = {
        'player_count': 4,
        'starting_life': 40,
        'monarch_index': null,
        'players': [
          {'name': 'Jogador 1', 'life': 40, 'poison': 0},
          {'name': 'Jogador 2', 'life': 40, 'poison': 0},
          {'name': 'Jogador 3', 'life': 40, 'poison': 0},
          {'name': 'Jogador 4', 'life': 40, 'poison': 0},
        ],
      };

      final info = await host.start(initialState: initialState);
      addTearDown(host.stop);

      expect(LocalMatchRoomHost.isSupported, isTrue);
      expect(host.isRunning, isTrue);
      expect(info.code.length, 6);
      expect(info.token.length, greaterThanOrEqualTo(24));
      expect(info.port, greaterThan(0));
      expect(info.serverUrl, 'http://127.0.0.1:${info.port}');

      final httpClient = http.Client();
      addTearDown(httpClient.close);

      // 1. Minimal /health only
      final healthResp = await httpClient.get(
        Uri.parse('${info.serverUrl}/health'),
      );
      expect(healthResp.statusCode, 200);
      expect(jsonDecode(healthResp.body), {'ok': true, 'local_host': true});

      // 2. Unrelated routes return 404 (zero user DB / filesystem)
      for (final path in const [
        '/',
        '/auth/login',
        '/sync/decks',
        '/share/decks',
        '/etc/passwd',
      ]) {
        final r = await httpClient.get(Uri.parse('${info.serverUrl}$path'));
        expect(r.statusCode, 404, reason: 'Expected 404 for $path');
      }

      // 3. Missing or wrong token returns 401 on GET, PUT, PATCH, SSE (and wrong code)
      for (final headers in [
        <String, String>{},
        {'X-Room-Token': 'wrong-token'},
      ]) {
        final getRes = await httpClient.get(
          Uri.parse('${info.serverUrl}/rooms/${info.code}'),
          headers: headers,
        );
        expect(getRes.statusCode, 401);

        final putRes = await httpClient.put(
          Uri.parse('${info.serverUrl}/rooms/${info.code}'),
          headers: {'Content-Type': 'application/json', ...headers},
          body: jsonEncode({'state': initialState}),
        );
        expect(putRes.statusCode, 401);

        final patchRes = await httpClient.patch(
          Uri.parse('${info.serverUrl}/rooms/${info.code}'),
          headers: {'Content-Type': 'application/json', ...headers},
          body: jsonEncode({
            'player_index': 0,
            'player_patch': {'life_delta': -1},
          }),
        );
        expect(patchRes.statusCode, 401);

        final sseRes = await httpClient.get(
          Uri.parse('${info.serverUrl}/rooms/${info.code}/events'),
          headers: headers,
        );
        expect(sseRes.statusCode, 401);

        final probeWrongCode = await httpClient.get(
          Uri.parse('${info.serverUrl}/rooms/ZZZZZZ'),
          headers: headers,
        );
        expect(probeWrongCode.statusCode, 401);
      }

      // 4. Query param ?token= works as well as X-Room-Token header
      final queryAuthGet = await httpClient.get(
        Uri.parse('${info.serverUrl}/rooms/${info.code}?token=${info.token}'),
      );
      expect(queryAuthGet.statusCode, 200);

      // 5. SyncClient with roomToken subscribes to SSE and receives instant updates
      final store = await CollectionStore.open(
        databasePath: inMemoryDatabasePath,
      );
      addTearDown(store.close);
      final syncClient = SyncClient(store: store, client: httpClient);

      final receivedSnapshots = <MatchRoomSnapshot>[];
      final initialEventCompleter = Completer<void>();
      final patchEventCompleter = Completer<void>();

      final sseSub = syncClient
          .subscribeMatchRoomEvents(
            info.serverUrl,
            info.code,
            roomToken: info.token,
          )
          .listen((snap) {
            receivedSnapshots.add(snap);
            if (snap.version == 1 && !initialEventCompleter.isCompleted) {
              initialEventCompleter.complete();
            }
            if (snap.version >= 5 && !patchEventCompleter.isCompleted) {
              patchEventCompleter.complete();
            }
          });
      addTearDown(sseSub.cancel);

      await initialEventCompleter.future.timeout(const Duration(seconds: 3));
      expect(receivedSnapshots.first.version, 1);

      // Concurrent independent & same-seat PATCH calls via SyncClient
      await Future.wait([
        syncClient.patchMatchRoom(
          info.serverUrl,
          info.code,
          {
            'player_index': 0,
            'player_patch': {'life_delta': -1},
          },
          roomToken: info.token,
        ),
        syncClient.patchMatchRoom(
          info.serverUrl,
          info.code,
          {
            'player_index': 1,
            'player_patch': {'life_delta': -2},
          },
          roomToken: info.token,
        ),
        syncClient.patchMatchRoom(
          info.serverUrl,
          info.code,
          {
            'player_index': 0,
            'player_patch': {'life_delta': -3},
          },
          roomToken: info.token,
        ),
        syncClient.patchMatchRoom(
          info.serverUrl,
          info.code,
          {'monarch_index': 2},
          roomToken: info.token,
        ),
      ]);

      await patchEventCompleter.future.timeout(const Duration(seconds: 3));

      final finalSnap = await syncClient.fetchMatchRoom(
        info.serverUrl,
        info.code,
        roomToken: info.token,
      );
      expect(finalSnap.version, 5);
      expect(finalSnap.state['monarch_index'], 2);
      final players = finalSnap.state['players'] as List;
      expect((players[0] as Map)['life'], 36);
      expect((players[1] as Map)['life'], 38);
      expect(receivedSnapshots.last.version, 5);

      await sseSub.cancel();

      // 6. Stopping closes HttpServer and clears active clients cleanly
      await host.stop();
      expect(host.isRunning, isFalse);
      expect(host.activeSseClients, 0);

      final freshClient = http.Client();
      addTearDown(freshClient.close);
      await expectLater(
        freshClient.get(Uri.parse('${info.serverUrl}/health')),
        throwsA(anyOf(isA<http.ClientException>(), isA<SocketException>())),
      );
    },
  );

  test(
    'LocalMatchRoomHost with default bindHost binds ephemeral port and supports PUT + SSE keep-alive',
    () async {
      final host = LocalMatchRoomHost(
        sseKeepAliveInterval: const Duration(milliseconds: 120),
      );
      final info = await host.start(
        initialState: {
          'player_count': 2,
          'starting_life': 40,
          'monarch_index': null,
          'players': [
            {'name': 'A', 'life': 40},
            {'name': 'B', 'life': 40},
          ],
        },
      );
      addTearDown(host.stop);

      expect(host.isRunning, isTrue);
      expect(info.port, greaterThan(0));
      expect(info.hostAddress, isNotEmpty);

      final httpClient = http.Client();
      addTearDown(httpClient.close);
      final store = await CollectionStore.open(
        databasePath: inMemoryDatabasePath,
      );
      addTearDown(store.close);
      final syncClient = SyncClient(store: store, client: httpClient);

      final events = <MatchRoomSnapshot>[];
      final putSeen = Completer<void>();
      final sub = syncClient
          .subscribeMatchRoomEvents(
            'http://127.0.0.1:${info.port}',
            info.code,
            roomToken: info.token,
          )
          .listen((snap) {
            events.add(snap);
            if (snap.version == 2 && !putSeen.isCompleted) {
              putSeen.complete();
            }
          });
      addTearDown(sub.cancel);

      // Let at least one keep-alive comment cycle pass before PUT
      await Future<void>.delayed(const Duration(milliseconds: 220));
      final updated = await syncClient.updateMatchRoom(
        'http://127.0.0.1:${info.port}',
        info.code,
        {
          'player_count': 2,
          'starting_life': 20,
          'monarch_index': 1,
          'players': [
            {'name': 'A', 'life': 20},
            {'name': 'B', 'life': 20},
          ],
        },
        roomToken: info.token,
      );
      expect(updated.version, 2);
      await putSeen.future.timeout(const Duration(seconds: 2));
      expect(events.any((e) => e.version == 2), isTrue);
      await sub.cancel();
    },
  );

  test(
    'LocalMatchRoomHost supports atomic claim_seat, rejects occupied/full seats with 409, and syncs commander_art_uri',
    () async {
      final host = LocalMatchRoomHost(bindHost: '127.0.0.1');
      final info = await host.start(
        initialState: {
          'player_count': 4,
          'starting_life': 40,
          'monarch_index': null,
          'players': [
            {'name': 'Host', 'claimed_by': 'host-1', 'life': 40},
            {'name': 'Jogador 2', 'life': 40},
            {'name': 'Jogador 3', 'life': 40},
            {'name': 'Jogador 4', 'life': 40},
          ],
        },
      );
      addTearDown(host.stop);

      final httpClient = http.Client();
      addTearDown(httpClient.close);
      final store = await CollectionStore.open(
        databasePath: inMemoryDatabasePath,
      );
      addTearDown(store.close);
      final syncClient = SyncClient(store: store, client: httpClient);

      final claims = await Future.wait([
        syncClient.patchMatchRoom(
          info.serverUrl,
          info.code,
          {
            'claim_seat': {'client_id': 'c2', 'name': 'Bruno'},
          },
          roomToken: info.token,
        ),
        syncClient.patchMatchRoom(
          info.serverUrl,
          info.code,
          {
            'claim_seat': {'client_id': 'c3', 'name': 'Carla'},
          },
          roomToken: info.token,
        ),
        syncClient.patchMatchRoom(
          info.serverUrl,
          info.code,
          {
            'claim_seat': {'client_id': 'c4', 'name': 'Diego'},
          },
          roomToken: info.token,
        ),
      ]);
      expect(claims, hasLength(3));

      final afterClaims = await syncClient.fetchMatchRoom(
        info.serverUrl,
        info.code,
        roomToken: info.token,
      );
      final players = afterClaims.state['players'] as List;
      expect((players[0] as Map)['claimed_by'], 'host-1');
      expect((players[1] as Map)['claimed_by'], 'c2');
      expect((players[1] as Map)['name'], 'Bruno');
      expect((players[2] as Map)['claimed_by'], 'c3');
      expect((players[2] as Map)['name'], 'Carla');
      expect((players[3] as Map)['claimed_by'], 'c4');
      expect((players[3] as Map)['name'], 'Diego');

      await expectLater(
        syncClient.patchMatchRoom(
          info.serverUrl,
          info.code,
          {
            'claim_seat': {
              'client_id': 'c5',
              'name': 'Eva',
              'preferred_index': 1,
            },
          },
          roomToken: info.token,
        ),
        throwsA(
          isA<SyncException>().having((e) => e.statusCode, 'statusCode', 409),
        ),
      );

      await expectLater(
        syncClient.patchMatchRoom(
          info.serverUrl,
          info.code,
          {
            'claim_seat': {'client_id': 'c5', 'name': 'Eva'},
          },
          roomToken: info.token,
        ),
        throwsA(
          isA<SyncException>().having((e) => e.statusCode, 'statusCode', 409),
        ),
      );

      final artSnap = await syncClient.patchMatchRoom(
        info.serverUrl,
        info.code,
        {
          'player_index': 1,
          'player_patch': {
            'commander_name': 'Krenko',
            'commander_art_uri':
                'https://cards.scryfall.io/art_crop/front/a/b/aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa.jpg',
          },
        },
        roomToken: info.token,
      );
      expect(
        ((artSnap.state['players'] as List)[1] as Map)['commander_art_uri'],
        'https://cards.scryfall.io/art_crop/front/a/b/aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa.jpg',
      );

      final releasedSnap = await syncClient.patchMatchRoom(
        info.serverUrl,
        info.code,
        {'release_seat': 1},
        roomToken: info.token,
      );
      final releasedSeat1 =
          (releasedSnap.state['players'] as List)[1] as Map<String, dynamic>;
      expect(releasedSeat1.containsKey('claimed_by'), isFalse);
      expect(releasedSeat1['name'], 'Jogador 2');
    },
  );
}
