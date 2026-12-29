import 'dart:async';
import 'dart:convert';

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

  Map<String, dynamic> initialRoomState() => {
    'player_count': 4,
    'starting_life': 40,
    'monarch_index': null,
    'starting_player': null,
    'players': [
      {'name': 'Player1', 'life': 40, 'poison': 0},
      {'name': 'Lucas', 'life': 40, 'poison': 0},
      {'name': 'Jogador 3', 'life': 40, 'poison': 0},
      {'name': 'Jogador 4', 'life': 40, 'poison': 0},
    ],
  };

  testWidgets(
    'coalesces rapid life taps in Match Log and opens log sheet from quick button and tools menu',
    (tester) async {
      final store = await openNamedStore(tester, 'Player1');

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: LifeCounterScreen(store: store),
        ),
      );
      await tester.pumpAndSettle();

      // Tap -1 three times rapidly on Jogador 1
      final minusFinder = find.byIcon(Icons.remove).first;
      await tester.tap(minusFinder);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(minusFinder);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(minusFinder);
      await tester.pumpAndSettle();

      // Open Match Log via quick button
      await tester.tap(find.byKey(const Key('life-counter-match-log-button')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('life-counter-match-log-sheet')),
        findsOneWidget,
      );
      expect(find.text('1 eventos'), findsOneWidget);
      expect(find.textContaining('Jogador 1: -3 vida (40 → 37)'), findsOneWidget);
      expect(find.textContaining('-1 vida'), findsNothing);

      // Dismiss sheet and verify opening via Ferramentas da Mesa -> Log da Mesa
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.casino));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Log da Mesa'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('life-counter-match-log-sheet')),
        findsOneWidget,
      );
      expect(find.textContaining('Jogador 1: -3 vida (40 → 37)'), findsOneWidget);

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'broadcasts table_event on D20 / 1º Jogador and shows banner + logs remote table_event',
    (tester) async {
      final store = await openNamedStore(tester, 'Player1');
      var roomState = initialRoomState();
      // Pre-existing table_event on join must NOT trigger stale banner
      roomState['table_event'] = {
        'seq': 100,
        'kind': 'd20',
        'label': 'Evento antigo antes de entrar',
        'by': 'Lucas',
      };
      var version = 1;
      final patchPayloads = <Map<String, dynamic>>[];

      final mockClient = MockClient.streaming((req, bodyStream) async {
        final rawBody = await bodyStream.bytesToString();
        if (req.method == 'GET' && req.url.path == '/rooms/LOG123/events') {
          return http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode({'error': 'No SSE'}))),
            404,
          );
        }
        if (req.method == 'GET' && req.url.path == '/rooms/LOG123') {
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(
                jsonEncode({
                  'code': 'LOG123',
                  'version': version,
                  'state': roomState,
                }),
              ),
            ),
            200,
          );
        }
        if (req.method == 'PATCH' && req.url.path == '/rooms/LOG123') {
          final body = jsonDecode(rawBody) as Map<String, dynamic>;
          if (!body.containsKey('claim_seat')) {
            patchPayloads.add(body);
          }
          roomState = applyRoomStatePatch(roomState, body);
          version++;
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(
                jsonEncode({
                  'code': 'LOG123',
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
              code: 'LOG123',
            ),
          ),
        ),
      );
      await flushRealAsync(tester, 120);

      // Stale event from initial join must NOT show banner
      expect(find.text('Evento antigo antes de entrar'), findsNothing);

      // Trigger Rolar D20 via Ferramentas da mesa
      await tester.tap(find.byTooltip('Ferramentas da mesa'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rolar D20'));
      await flushRealAsync(tester, 80);

      expect(
        patchPayloads.any(
          (p) =>
              p['table_event'] is Map &&
              (p['table_event'] as Map)['kind'] == 'd20',
        ),
        isTrue,
      );

      // Trigger 1º Jogador and verify starting_player + table_event (kind: 'first')
      await tester.tap(find.byTooltip('Ferramentas da mesa'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1º Jogador'));
      await tester.pump(const Duration(seconds: 4));
      await flushRealAsync(tester, 100);

      final firstPatch = patchPayloads.lastWhere(
        (p) =>
            p['table_event'] is Map &&
            (p['table_event'] as Map)['kind'] == 'first',
      );
      expect(firstPatch['starting_player'], isA<int>());

      // Simulate remote table_event from Lucas via poll
      roomState = applyRoomStatePatch(roomState, {
        'table_event': {
          'seq': 9999999999999,
          'kind': 'd20',
          'label': 'Lucas rolou D20: 19',
          'by': 'Lucas',
        },
      });
      version++;

      await tester.pump(const Duration(seconds: 2));
      await flushRealAsync(tester, 80);

      // Banner should display remote event
      expect(find.text('Lucas rolou D20: 19'), findsOneWidget);

      // Open Match Log and confirm remote event was logged
      await tester.tap(find.byKey(const Key('life-counter-match-log-button')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('life-counter-match-log-sheet')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('life-counter-match-log-sheet')),
          matching: find.textContaining('Lucas rolou D20: 19'),
        ),
        findsOneWidget,
      );

      Navigator.of(
        tester.element(find.byKey(const Key('life-counter-match-log-sheet'))),
      ).pop();
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      await flushRealAsync(tester);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'displays attacker tag on commander damage badge in table mode without overflow on small screens',
    (tester) async {
      final store = await openNamedStore(tester, 'Player1');

      tester.view.physicalSize = const Size(320, 480);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: LifeCounterScreen(store: store),
        ),
      );
      await tester.pumpAndSettle();

      // Open counters sheet for Jogador 1
      await tester.tap(find.byIcon(Icons.tune).first);
      await tester.pumpAndSettle();

      // Tap +1 commander damage from Jogador 3 (3rd row in _CommanderDamageRow list)
      final addButtons = find.byIcon(Icons.add_circle_outline);
      await tester.ensureVisible(addButtons.at(2));
      await tester.tap(addButtons.at(2));
      await tester.pump();
      await tester.tap(addButtons.at(2));
      await tester.pumpAndSettle();

      // Dismiss counters sheet
      Navigator.of(
        tester.element(find.text('Dano de Comandante recebido (21 = letal)')),
      ).pop();
      await tester.pumpAndSettle();

      expect(find.text('Cmdr J3:2'), findsOneWidget);

      // Verify Match Log recorded commander damage with attacker name
      await tester.tap(find.byKey(const Key('life-counter-match-log-button')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const Key('life-counter-match-log-sheet')),
          matching: find.textContaining(
            'Jogador 1: +1 Dano Cmdr de Jogador 3 (total 2)',
          ),
        ),
        findsOneWidget,
      );

      Navigator.of(
        tester.element(find.byKey(const Key('life-counter-match-log-sheet'))),
      ).pop();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
