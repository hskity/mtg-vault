import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mtg_vault/core/app_theme.dart';
import 'package:mtg_vault/data/api_cache.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/features/life_counter/companion_models.dart';
import 'package:mtg_vault/features/life_counter/life_counter_screen.dart';
import 'package:mtg_vault/features/life_counter/room_state_patch.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Map<String, dynamic> initialRoomState() => {
    'player_count': 4,
    'starting_life': 40,
    'monarch_index': null,
    'players': [
      {'name': 'Player1', 'life': 40, 'poison': 0},
      {'name': 'Player2', 'life': 38, 'poison': 0},
      {'name': 'Player3', 'life': 37, 'poison': 0},
      {'name': 'Player4', 'life': 36, 'poison': 0},
    ],
  };

  Future<CollectionStore> openNamedStore(
    WidgetTester tester,
    String guestName,
  ) async {
    final store = (await tester.runAsync(
      () => CollectionStore.open(databasePath: inMemoryDatabasePath),
    ))!;
    addTearDown(() async => tester.runAsync(store.close));
    await tester.runAsync(
      () => store.writeCache(
        'mtg-local:guest_name',
        CacheEntry(guestName, DateTime.utc(2099)),
      ),
    );
    return store;
  }

  Future<void> flushRealAsync(WidgetTester tester, [int ms = 80]) async {
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(Duration(milliseconds: ms)),
    );
    await tester.pumpAndSettle();
  }

  Icon statusDotIcon(WidgetTester tester) => tester.widget<Icon>(
    find.byKey(const ValueKey('room_connection_status_dot')),
  );

  testWidgets(
    'preserves pending deltas on PATCH failure (503/SocketException), ignores stale poll revert, and retries with backoff',
    (tester) async {
      final store = await openNamedStore(tester, 'Player1');
      var roomState = initialRoomState();
      var version = 1;
      var failPatch = false;
      var throwSocket = false;
      final patchPayloads = <Map<String, dynamic>>[];

      final mockClient = MockClient.streaming((req, bodyStream) async {
        final rawBody = await bodyStream.bytesToString();
        if (req.method == 'GET' && req.url.path == '/rooms/RES001/events') {
          return http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode({'error': 'No SSE'}))),
            404,
          );
        }
        if (req.method == 'GET' && req.url.path == '/rooms/RES001') {
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(
                jsonEncode({
                  'code': 'RES001',
                  'version': version,
                  'state': roomState,
                }),
              ),
            ),
            200,
          );
        }
        if (req.method == 'PATCH' && req.url.path == '/rooms/RES001') {
          final body = jsonDecode(rawBody) as Map<String, dynamic>;
          final isClaimOnly = body.containsKey('claim_seat');
          if (!isClaimOnly && failPatch) {
            if (throwSocket) {
              throw const SocketException('Network unreachable');
            }
            return http.StreamedResponse(
              Stream.value(utf8.encode(jsonEncode({'error': 'Unavailable'}))),
              503,
            );
          }
          if (!isClaimOnly) {
            patchPayloads.add(body);
          }
          roomState = applyRoomStatePatch(roomState, body);
          version++;
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(
                jsonEncode({
                  'code': 'RES001',
                  'version': version,
                  'state': roomState,
                }),
              ),
            ),
            200,
          );
        }
        return http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode({'error': 'Not found'}))),
          404,
        );
      });

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: LifeCounterScreen(
            store: store,
            syncHttpClient: mockClient,
            initialRoomPayload: const RoomQrPayload(
              serverUrl: 'http://127.0.0.1:8090',
              code: 'RES001',
            ),
          ),
        ),
      );
      await flushRealAsync(tester, 120);

      expect(find.text('AO VIVO • RES001'), findsOneWidget);
      expect(find.text('40'), findsOneWidget);
      // SSE returned 404 -> polling mode (amber)
      expect(statusDotIcon(tester).color, Colors.amberAccent);

      // Simulate transient 503 failure on next PATCH
      failPatch = true;
      await tester.tap(find.byIcon(Icons.remove));
      await tester.pump();
      expect(find.text('39'), findsOneWidget);

      // Advance debounce (280ms) -> PATCH fails with 503
      await tester.pump(const Duration(milliseconds: 320));
      await flushRealAsync(tester, 60);

      // Life MUST stay 39 and dot MUST turn redAccent
      expect(find.text('39'), findsOneWidget);
      expect(statusDotIcon(tester).color, Colors.redAccent);
      expect(patchPayloads, isEmpty);

      // Bump server version externally while life on server is still 40 and trigger poll (2s)
      version++;
      throwSocket = true;
      await tester.pump(const Duration(seconds: 2));
      await flushRealAsync(tester, 60);

      // Overlay must keep local 39 instead of reverting to 40, and dot remains red while pending queue exists
      expect(find.text('39'), findsOneWidget);
      expect(find.text('40'), findsNothing);
      expect(statusDotIcon(tester).color, Colors.redAccent);

      // Restore network and advance backoff retry timer (1s)
      failPatch = false;
      throwSocket = false;
      await tester.pump(const Duration(seconds: 2));
      await flushRealAsync(tester, 80);

      expect(patchPayloads, hasLength(1));
      expect(patchPayloads.single['player_index'], 0);
      expect(patchPayloads.single['player_patch']['life_delta'], -1);
      expect((roomState['players'] as List).first['life'], 39);
      expect(find.text('39'), findsOneWidget);
      expect(statusDotIcon(tester).color, isNot(Colors.redAccent));

      await tester.pumpWidget(const SizedBox());
      await flushRealAsync(tester);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'accumulates multiple life deltas across failed PATCH and subsequent edits before retry',
    (tester) async {
      final store = await openNamedStore(tester, 'Player1');
      var roomState = initialRoomState();
      var version = 1;
      var failPatch = false;
      final patchPayloads = <Map<String, dynamic>>[];

      final mockClient = MockClient.streaming((req, bodyStream) async {
        final rawBody = await bodyStream.bytesToString();
        if (req.method == 'GET' && req.url.path == '/rooms/ACC002/events') {
          return http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode({'error': 'No SSE'}))),
            404,
          );
        }
        if (req.method == 'GET' && req.url.path == '/rooms/ACC002') {
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(
                jsonEncode({
                  'code': 'ACC002',
                  'version': version,
                  'state': roomState,
                }),
              ),
            ),
            200,
          );
        }
        if (req.method == 'PATCH' && req.url.path == '/rooms/ACC002') {
          final body = jsonDecode(rawBody) as Map<String, dynamic>;
          final isClaimOnly = body.containsKey('claim_seat');
          if (!isClaimOnly && failPatch) {
            return http.StreamedResponse(
              Stream.value(utf8.encode(jsonEncode({'error': 'Bad Gateway'}))),
              502,
            );
          }
          if (!isClaimOnly) {
            patchPayloads.add(body);
          }
          roomState = applyRoomStatePatch(roomState, body);
          version++;
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(
                jsonEncode({
                  'code': 'ACC002',
                  'version': version,
                  'state': roomState,
                }),
              ),
            ),
            200,
          );
        }
        return http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode({'error': 'Not found'}))),
          404,
        );
      });

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: LifeCounterScreen(
            store: store,
            syncHttpClient: mockClient,
            initialRoomPayload: const RoomQrPayload(
              serverUrl: 'http://127.0.0.1:8090',
              code: 'ACC002',
            ),
          ),
        ),
      );
      await flushRealAsync(tester, 120);

      // Fail first PATCH with -2 life
      failPatch = true;
      await tester.tap(find.byIcon(Icons.remove));
      await tester.tap(find.byIcon(Icons.remove));
      await tester.pump();
      // Player2 also starts at 38, so check that spotlight shows 38 (2 widgets with 38)
      expect(find.text('38'), findsNWidgets(2));

      await tester.pump(const Duration(milliseconds: 320));
      await flushRealAsync(tester, 60);
      expect(statusDotIcon(tester).color, Colors.redAccent);
      expect(patchPayloads, isEmpty);

      // While waiting for retry, apply -3 more life
      await tester.tap(find.byIcon(Icons.remove));
      await tester.tap(find.byIcon(Icons.remove));
      await tester.tap(find.byIcon(Icons.remove));
      await tester.pump();
      expect(find.text('35'), findsOneWidget);

      // Allow network recovery and flush accumulated -5
      failPatch = false;
      await tester.pump(const Duration(milliseconds: 320));
      await flushRealAsync(tester, 80);

      expect(patchPayloads, hasLength(1));
      expect(patchPayloads.single['player_index'], 0);
      expect(patchPayloads.single['player_patch']['life_delta'], -5);
      expect((roomState['players'] as List).first['life'], 35);
      expect(statusDotIcon(tester).color, isNot(Colors.redAccent));

      await tester.pumpWidget(const SizedBox());
      await flushRealAsync(tester);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'AppLifecycleState.resumed triggers immediate pending push, SSE reconnect, and state refresh without timer leaks',
    (tester) async {
      final store = await openNamedStore(tester, 'Player1');
      var roomState = initialRoomState();
      var version = 1;
      var failPatch = false;
      var allowSse = false;
      var getCount = 0;
      StreamController<List<int>>? sseController;
      addTearDown(() async => sseController?.close());
      final patchPayloads = <Map<String, dynamic>>[];

      final mockClient = MockClient.streaming((req, bodyStream) async {
        final rawBody = await bodyStream.bytesToString();
        if (req.method == 'GET' && req.url.path == '/rooms/LIF003/events') {
          if (!allowSse) {
            // 503 keeps _roomSupportsSse = true so SSE reconnect can be retried
            return http.StreamedResponse(
              Stream.value(utf8.encode(jsonEncode({'error': 'SSE down'}))),
              503,
            );
          }
          sseController = StreamController<List<int>>();
          final snap = {'code': 'LIF003', 'version': version, 'state': roomState};
          sseController!.add(
            utf8.encode('event: state\ndata: ${jsonEncode(snap)}\n\n'),
          );
          return http.StreamedResponse(
            sseController!.stream,
            200,
            headers: {'content-type': 'text/event-stream; charset=utf-8'},
          );
        }
        if (req.method == 'GET' && req.url.path == '/rooms/LIF003') {
          getCount++;
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(
                jsonEncode({
                  'code': 'LIF003',
                  'version': version,
                  'state': roomState,
                }),
              ),
            ),
            200,
          );
        }
        if (req.method == 'PATCH' && req.url.path == '/rooms/LIF003') {
          final body = jsonDecode(rawBody) as Map<String, dynamic>;
          final isClaimOnly = body.containsKey('claim_seat');
          if (!isClaimOnly && failPatch) {
            return http.StreamedResponse(
              Stream.value(utf8.encode(jsonEncode({'error': 'Timeout'}))),
              504,
            );
          }
          if (!isClaimOnly) {
            patchPayloads.add(body);
          }
          roomState = applyRoomStatePatch(roomState, body);
          version++;
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(
                jsonEncode({
                  'code': 'LIF003',
                  'version': version,
                  'state': roomState,
                }),
              ),
            ),
            200,
          );
        }
        return http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode({'error': 'Not found'}))),
          404,
        );
      });

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: LifeCounterScreen(
            store: store,
            syncHttpClient: mockClient,
            initialRoomPayload: const RoomQrPayload(
              serverUrl: 'http://127.0.0.1:8090',
              code: 'LIF003',
            ),
          ),
        ),
      );
      await flushRealAsync(tester, 120);

      // Fail a life delta so a pending retry timer is scheduled
      failPatch = true;
      await tester.tap(find.byIcon(Icons.remove));
      await tester.pump(const Duration(milliseconds: 320));
      await flushRealAsync(tester, 60);
      expect(statusDotIcon(tester).color, Colors.redAccent);
      expect(patchPayloads, isEmpty);

      // Recover server + enable SSE, then simulate screen waking up (resumed)
      failPatch = false;
      allowSse = true;
      final getsBeforeResume = getCount;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await flushRealAsync(tester, 120);

      // Immediate push flushed, GET refresh ran, and SSE connected -> greenAccent!
      expect(patchPayloads, hasLength(1));
      expect(patchPayloads.single['player_patch']['life_delta'], -1);
      expect(getCount, greaterThan(getsBeforeResume));
      expect(statusDotIcon(tester).color, Colors.greenAccent);

      await sseController?.close();
      await tester.pumpWidget(const SizedBox());
      await flushRealAsync(tester);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'retries failed PATCH with exponential backoff (1s then 2s) across consecutive failures',
    (tester) async {
      final store = await openNamedStore(tester, 'Player1');
      var roomState = initialRoomState();
      var version = 1;
      var remainingFailures = 0;
      var patchAttempts = 0;
      final succeededPayloads = <Map<String, dynamic>>[];

      final mockClient = MockClient.streaming((req, bodyStream) async {
        final rawBody = await bodyStream.bytesToString();
        if (req.method == 'GET' && req.url.path == '/rooms/BKO004/events') {
          return http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode({'error': 'No SSE'}))),
            404,
          );
        }
        if (req.method == 'GET' && req.url.path == '/rooms/BKO004') {
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(
                jsonEncode({
                  'code': 'BKO004',
                  'version': version,
                  'state': roomState,
                }),
              ),
            ),
            200,
          );
        }
        if (req.method == 'PATCH' && req.url.path == '/rooms/BKO004') {
          final body = jsonDecode(rawBody) as Map<String, dynamic>;
          final isClaimOnly = body.containsKey('claim_seat');
          if (!isClaimOnly) {
            patchAttempts++;
            if (remainingFailures > 0) {
              remainingFailures--;
              return http.StreamedResponse(
                Stream.value(utf8.encode(jsonEncode({'error': 'Retry later'}))),
                503,
              );
            }
            succeededPayloads.add(body);
          }
          roomState = applyRoomStatePatch(roomState, body);
          version++;
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(
                jsonEncode({
                  'code': 'BKO004',
                  'version': version,
                  'state': roomState,
                }),
              ),
            ),
            200,
          );
        }
        return http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode({'error': 'Not found'}))),
          404,
        );
      });

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: LifeCounterScreen(
            store: store,
            syncHttpClient: mockClient,
            initialRoomPayload: const RoomQrPayload(
              serverUrl: 'http://127.0.0.1:8090',
              code: 'BKO004',
            ),
          ),
        ),
      );
      await flushRealAsync(tester, 120);

      // Next 2 PATCH attempts fail; 3rd succeeds
      remainingFailures = 2;
      await tester.tap(find.byIcon(Icons.remove));
      await tester.pump(const Duration(milliseconds: 320));
      await flushRealAsync(tester, 60);
      expect(patchAttempts, 1);
      expect(statusDotIcon(tester).color, Colors.redAccent);

      // Backoff #1 is 1s: at 500ms still hasn't retried
      await tester.pump(const Duration(milliseconds: 500));
      await flushRealAsync(tester, 40);
      expect(patchAttempts, 1);

      // At 1.1s retry #1 fires and fails -> backoff #2 is 2s
      await tester.pump(const Duration(milliseconds: 600));
      await flushRealAsync(tester, 60);
      expect(patchAttempts, 2);
      expect(statusDotIcon(tester).color, Colors.redAccent);

      // At 1.0s into backoff #2, hasn't retried yet
      await tester.pump(const Duration(seconds: 1));
      await flushRealAsync(tester, 40);
      expect(patchAttempts, 2);

      // At 2.1s retry #2 fires and succeeds
      await tester.pump(const Duration(milliseconds: 1100));
      await flushRealAsync(tester, 80);
      expect(patchAttempts, 3);
      expect(succeededPayloads, hasLength(1));
      expect(succeededPayloads.single['player_patch']['life_delta'], -1);
      expect(statusDotIcon(tester).color, isNot(Colors.redAccent));

      await tester.pumpWidget(const SizedBox());
      await flushRealAsync(tester);
      expect(tester.takeException(), isNull);
    },
  );
}
