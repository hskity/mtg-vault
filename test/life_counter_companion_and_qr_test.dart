import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mtg_vault/app.dart';
import 'package:mtg_vault/core/app_theme.dart';
import 'package:mtg_vault/data/api_cache.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/data/sync_client.dart';
import 'package:mtg_vault/domain/deck.dart';
import 'package:mtg_vault/domain/match_record.dart';
import 'package:mtg_vault/features/life_counter/companion_models.dart';
import 'package:mtg_vault/features/life_counter/companion_view.dart';
import 'package:mtg_vault/features/life_counter/life_counter_screen.dart';
import 'package:mtg_vault/features/life_counter/local_room_host.dart';
import 'package:mtg_vault/features/life_counter/room_qr_scanner_screen.dart';
import 'package:mtg_vault/features/life_counter/room_state_patch.dart';
import 'package:mtg_vault/features/matches/match_history_screen.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test(
    'RoomQrCodec encodes HTTPS web links (mapping LAN CasaOS to external tunnel) and parses HTTPS, legacy, and plain codes',
    () {
      // LAN CasaOS server maps to SyncClient.externalTunnelServerUrl in HTTPS web link
      final encodedWeb = RoomQrCodec.encode(
        const RoomQrPayload(
          serverUrl: 'http://192.168.15.4:8090/',
          code: 'ab12cd',
        ),
      );
      expect(
        encodedWeb,
        '${RoomQrCodec.externalWebAppUrl}?room=AB12CD&server=${Uri.encodeQueryComponent(SyncClient.externalTunnelServerUrl)}',
      );
      expect(
        RoomQrCodec.tryParse(encodedWeb),
        const RoomQrPayload(
          serverUrl: SyncClient.externalTunnelServerUrl,
          code: 'AB12CD',
        ),
      );

      // Local Wi-Fi phone host keeps LAN serverUrl and embeds token
      final encodedLocalHost = RoomQrCodec.encode(
        const RoomQrPayload(
          serverUrl: 'http://192.168.15.22:45678',
          code: 'xy98zt',
          token: 'tok_Secret_99',
        ),
      );
      expect(
        encodedLocalHost,
        '${RoomQrCodec.externalWebAppUrl}?room=XY98ZT&server=http%3A%2F%2F192.168.15.22%3A45678&token=tok_Secret_99',
      );
      expect(
        RoomQrCodec.tryParse(encodedLocalHost),
        const RoomQrPayload(
          serverUrl: 'http://192.168.15.22:45678',
          code: 'XY98ZT',
          token: 'tok_Secret_99',
        ),
      );

      // preferWebLink: false generates legacy mtgvault:// URI
      final encodedLegacy = RoomQrCodec.encode(
        const RoomQrPayload(
          serverUrl: 'http://192.168.15.4:8090/',
          code: 'ab12cd',
        ),
        preferWebLink: false,
      );
      expect(
        encodedLegacy,
        'mtgvault://room?server=http%3A%2F%2F192.168.15.4%3A8090&code=AB12CD',
      );
      expect(
        RoomQrCodec.tryParse(encodedLegacy),
        const RoomQrPayload(
          serverUrl: 'http://192.168.15.4:8090',
          code: 'AB12CD',
        ),
      );

      // HTTP/HTTPS links with ?code= and without server= also parse cleanly
      expect(
        RoomQrCodec.tryParse(
          'http://192.168.15.4:8088/vault/?code=cd34ef&server=http%3A%2F%2F192.168.15.4%3A8090',
        ),
        const RoomQrPayload(
          serverUrl: 'http://192.168.15.4:8090',
          code: 'CD34EF',
        ),
      );
      expect(
        RoomQrCodec.tryParse(
          'https://cabinets-whats-craft-receiver.trycloudflare.com/vault/?room=gh56ij',
        ),
        const RoomQrPayload(code: 'GH56IJ'),
      );

      // Plain codes and legacy URI without server
      expect(
        RoomQrCodec.tryParse('  ab12cd  '),
        const RoomQrPayload(code: 'AB12CD'),
      );
      expect(
        RoomQrCodec.parse('mtgvault://room?code=xyz789'),
        const RoomQrPayload(code: 'XYZ789'),
      );

      // Invalid inputs
      expect(RoomQrCodec.tryParse(''), isNull);
      expect(RoomQrCodec.tryParse('https://example.com'), isNull);
      expect(RoomQrCodec.tryParse('https://example.com/?room=!!'), isNull);
      expect(RoomQrCodec.tryParse('mtgvault://other?code=AB12CD'), isNull);
      expect(RoomQrCodec.tryParse('mtgvault://room?code=!!'), isNull);
    },
  );

  testWidgets(
    'player names never overlap central dice FAB across 2, 4, and 6 players',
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
          theme: AppTheme.dark,
          home: LifeCounterScreen(store: store),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> verifyNoOverlapForCount(int count) async {
        final fabFinder = find.byIcon(Icons.casino);
        expect(fabFinder, findsOneWidget);
        final fabRect = tester.getRect(fabFinder);

        for (var i = 1; i <= count; i++) {
          final nameFinder = find.text('Jogador $i');
          expect(nameFinder, findsOneWidget);
          final nameRect = tester.getRect(nameFinder);
          expect(
            fabRect.overlaps(nameRect),
            isFalse,
            reason:
                'Jogador $i name ($nameRect) overlapped center FAB ($fabRect) in $count-player mode',
          );
        }
      }

      // Default 4 players
      await verifyNoOverlapForCount(4);

      // Switch to 2 players
      await tester.tap(find.byIcon(Icons.casino));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Jogadores'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('2 jogadores'));
      await tester.pumpAndSettle();
      await verifyNoOverlapForCount(2);

      // Switch to 6 players
      await tester.tap(find.byIcon(Icons.casino));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Jogadores'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('6 jogadores'));
      await tester.pumpAndSettle();
      await verifyNoOverlapForCount(6);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'room dialog shows QR code and scanner button, Companion View supports focus, hotkeys, triggers, notes, and hold-to-peek',
    (tester) async {
      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      addTearDown(() async => tester.runAsync(store.close));

      final pushedStates = <Map<String, dynamic>>[];
      Map<String, dynamic> serverRoomState = {
        'player_count': 4,
        'starting_life': 40,
        'monarch_index': null,
        'players': [
          {'name': 'Jogador 1', 'life': 40},
          {
            'name': 'Jogador 2',
            'life': 40,
            'commander_name': 'Krenko, Mob Boss',
            'commander_image_uri':
                'https://cards.scryfall.io/normal/front/krenko.jpg',
          },
          // Absent commander fields verify backwards compatibility
          {'name': 'Jogador 3', 'life': 40},
          {'name': 'Jogador 4', 'life': 40},
        ],
      };

      final syncHttp = MockClient((req) async {
        if (req.method == 'POST' && req.url.path == '/rooms') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          serverRoomState = (body['state'] as Map).cast<String, dynamic>();
          return http.Response(
            jsonEncode({
              'code': 'AB12CD',
              'version': 1,
              'state': serverRoomState,
            }),
            200,
          );
        }
        if (req.method == 'GET' && req.url.path == '/rooms/AB12CD') {
          return http.Response(
            jsonEncode({
              'code': 'AB12CD',
              'version': 2,
              'state': serverRoomState,
            }),
            200,
          );
        }
        if (req.method == 'PUT' && req.url.path == '/rooms/AB12CD') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          serverRoomState = (body['state'] as Map).cast<String, dynamic>();
          pushedStates.add(serverRoomState);
          return http.Response(
            jsonEncode({
              'code': 'AB12CD',
              'version': 2 + pushedStates.length,
              'state': serverRoomState,
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'error': 'Not found'}), 404);
      });

      final scryfallHttp = MockClient((req) async {
        if (req.url.path == '/cards/search') {
          return http.Response(
            jsonEncode({
              'object': 'list',
              'has_more': false,
              'data': [
                {
                  'id': '11111111-1111-1111-1111-111111111111',
                  'oracle_id': '22222222-2222-2222-2222-222222222222',
                  'name': "Atraxa, Praetors' Voice",
                  'set': 'cm2',
                  'set_name': 'Commander Anthology Volume II',
                  'collector_number': '10',
                  'lang': 'en',
                  'games': ['paper'],
                  'image_uris': {
                    'small':
                        'https://cards.scryfall.io/small/front/atraxa.jpg',
                    'normal':
                        'https://cards.scryfall.io/normal/front/atraxa.jpg',
                  },
                },
              ],
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'object': 'error'}), 404);
      });
      final api = ScryfallClient(cache: store, client: scryfallHttp);
      addTearDown(api.close);

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: LifeCounterScreen(
            store: store,
            api: api,
            syncHttpClient: syncHttp,
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> flushRealAsync([int ms = 120]) async {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(Duration(milliseconds: ms)),
        );
        await tester.pumpAndSettle();
      }

      // Open Sala Ao Vivo dialog (disconnected state)
      await tester.tap(find.byIcon(Icons.casino));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sala Ao Vivo'));
      await flushRealAsync();

      expect(find.text('Escanear QR Code'), findsOneWidget);

      // Join room AB12CD (which has commander info on Jogador 2)
      await tester.enterText(
        find.widgetWithText(TextField, 'Código da sala (para entrar)'),
        'AB12CD',
      );
      await tester.tap(find.text('Entrar'));
      await flushRealAsync();

      // Should default to Companion View with Mesa Geral toggle and Ferramentas da mesa icon button
      expect(find.byType(CompanionView), findsOneWidget);
      expect(find.text('Mesa Geral'), findsOneWidget);
      expect(find.text('Ferramentas'), findsNothing);
      expect(find.byTooltip('Ferramentas da mesa'), findsOneWidget);
      expect(find.byIcon(Icons.casino), findsOneWidget);
      expect(find.text('Mesa'), findsNothing);
      expect(
        tester
            .getSize(find.byKey(const ValueKey('companion_view_toggle')))
            .height,
        greaterThanOrEqualTo(38),
      );
      expect(find.text('Krenko, Mob Boss'), findsOneWidget);
      expect(find.text('Segurar: Cmdr'), findsNWidgets(2));

      // Re-open room dialog via AO VIVO header to verify QR Code rendering
      await tester.tap(find.text('AO VIVO • AB12CD'));
      await flushRealAsync();
      expect(find.text('Conectado à sala: AB12CD'), findsOneWidget);
      expect(find.byType(QrImageView), findsOneWidget);
      expect(find.text('Copiar código AB12CD'), findsOneWidget);
      await tester.tap(find.text('Fechar'));
      await tester.pumpAndSettle();

      // Hold-to-peek opponent commander on Jogador 2
      final opp2Finder = find.text('Jogador 2');
      final holdGesture = await tester.startGesture(tester.getCenter(opp2Finder));
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 80));
      expect(find.byType(CommanderPeekOverlay), findsOneWidget);
      expect(find.text('Comandante de Jogador 2'), findsOneWidget);
      expect(find.text('Solte para fechar'), findsOneWidget);

      // Release immediately dismisses overlay
      await holdGesture.up();
      await tester.pump();
      expect(find.byType(CommanderPeekOverlay), findsNothing);

      // Tap opponent card switches spotlight focus + shows Editando banner
      await tester.tap(opp2Finder);
      await tester.pumpAndSettle();
      expect(find.text('Editando: Jogador 2'), findsOneWidget);
      expect(find.text('Voltar para mim'), findsOneWidget);

      // Return to self
      await tester.tap(find.text('Voltar para mim'));
      await tester.pumpAndSettle();
      expect(find.text('Editando: Jogador 2'), findsNothing);

      // Let the join SnackBar auto-dismiss so the bottom hotkey bar is uncovered
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();

      // Trigger Hotkey 1 (Drenar -1/+1): self +3 (3 opponents * 1), opponents -1
      await tester.tap(find.text('Drenar (-1/+1)'));
      await tester.pump();
      // Wait for debounce (350ms) and verify single atomic push
      await tester.pump(const Duration(milliseconds: 450));
      await flushRealAsync();
      expect(pushedStates.length, 1);
      final afterDrain = pushedStates.single['players'] as List;
      expect((afterDrain[0] as Map)['life'], 43);
      expect((afterDrain[1] as Map)['life'], 39);
      expect((afterDrain[2] as Map)['life'], 39);
      expect((afterDrain[3] as Map)['life'], 39);

      // Customize Hotkey 2 via edit icon and verify persistence
      final editIcons = find.byIcon(Icons.edit_outlined);
      expect(editIcons, findsNWidgets(3));
      await tester.tap(editIcons.at(1));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Rótulo do atalho'),
        'Wrath Burn',
      );
      await tester.tap(find.text('Salvar'));
      await flushRealAsync();
      expect(find.text('Wrath Burn'), findsOneWidget);

      final cachedHotkeys = await tester.runAsync(
        () => store.readCache('mtg-local:life_counter:hotkeys'),
      );
      expect(cachedHotkeys, isNotNull);
      expect(cachedHotkeys!.body, contains('Wrath Burn'));

      // Toggle trigger flag and add custom flag — active flags appear inside life points area
      await tester.tap(find.text('Upkeep').first);
      await tester.pump();
      expect(
        find.descendant(
          of: find.byType(ActiveTriggerFlagsWrap),
          matching: find.text('Upkeep'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Trigger'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rhystic'));
      await flushRealAsync();
      expect(
        find.descendant(
          of: find.byType(ActiveTriggerFlagsWrap),
          matching: find.text('Rhystic'),
        ),
        findsOneWidget,
      );
      // Tapping life area over active flags still adjusts life (-1 / +1 not blocked)
      await tester.tapAt(
        tester.getCenter(find.byType(ActiveTriggerFlagsWrap)) -
            const Offset(40, 0),
      );
      await tester.pump();
      expect(find.text('42'), findsOneWidget);
      await tester.tapAt(
        tester.getCenter(find.byType(ActiveTriggerFlagsWrap)) +
            const Offset(40, 0),
      );
      await tester.pump();
      expect(find.text('43'), findsOneWidget);

      // Drag Monarch crown between spotlight quadrant and opponent cards in CompanionView
      await tester.tap(find.byTooltip('Puxar / alternar Monarca'));
      await tester.pumpAndSettle();
      expect(find.text('MONARCA'), findsOneWidget);

      Future<void> dragBetween(Offset from, Offset to) async {
        final gesture = await tester.startGesture(from);
        await tester.pump();
        await gesture.moveBy(const Offset(0, -28));
        await tester.pump();
        await gesture.moveTo(to);
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();
      }

      // Spotlight (Jogador 1) -> Jogador 2 card
      await dragBetween(
        tester.getCenter(find.text('MONARCA')),
        tester.getCenter(opp2Finder),
      );
      await tester.pump(const Duration(milliseconds: 450));
      await flushRealAsync();
      expect(find.text('MONARCA'), findsNothing);
      expect(pushedStates.last['monarch_index'], 1);

      // Jogador 2 card crown -> Jogador 3 card
      await dragBetween(
        tester.getCenter(find.byIcon(Icons.workspace_premium).first),
        tester.getCenter(find.text('Jogador 3')),
      );
      await tester.pump(const Duration(milliseconds: 450));
      await flushRealAsync();
      expect(pushedStates.last['monarch_index'], 2);

      // Jogador 3 card crown -> Spotlight (Jogador 1)
      await dragBetween(
        tester.getCenter(find.byIcon(Icons.workspace_premium).first),
        tester.getCenter(find.text('43')),
      );
      await tester.pump(const Duration(milliseconds: 450));
      await flushRealAsync();
      expect(pushedStates.last['monarch_index'], 0);
      expect(find.text('MONARCA'), findsOneWidget);

      // Set self commander via Deck / Cmdr button + ScryfallClient search
      await tester.tap(find.text('Deck / Cmdr'));
      await flushRealAsync();
      await tester.enterText(
        find.widgetWithText(TextField, 'Nome do comandante'),
        'Atraxa',
      );
      await tester.tap(find.text('Buscar'));
      for (var step = 0;
          step < 40 && find.text("Atraxa, Praetors' Voice").evaluate().isEmpty;
          step++) {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
      }
      await tester.pumpAndSettle();
      await tester.tap(find.text("Atraxa, Praetors' Voice"));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 450));
      await flushRealAsync();

      expect(
        (pushedStates.last['players'][0] as Map)['commander_name'],
        "Atraxa, Praetors' Voice",
      );
      expect(
        (pushedStates.last['players'][0] as Map)['commander_image_uri'],
        'https://cards.scryfall.io/normal/front/atraxa.jpg',
      );
      expect(
        (pushedStates.last['players'][0] as Map)['commander_art_uri'],
        'https://cards.scryfall.io/art_crop/front/1/1/11111111-1111-1111-1111-111111111111.jpg',
      );

      // Quick match notes pre-fill into Save Match sheet
      await tester.tap(find.text('Notas'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).last,
        'Oponente revelou Cyclonic Rift',
      );
      await tester.tap(find.text('Concluir'));
      await tester.pumpAndSettle();

      // Toggle to Mesa Geral, back to Companion, and back to Mesa Geral reliably
      // (including across room polling ticks)
      await tester.pump(const Duration(seconds: 2));
      await flushRealAsync();
      await tester.tap(find.byKey(const ValueKey('companion_view_toggle')));
      await tester.pumpAndSettle();
      expect(find.byType(CompanionView), findsNothing);
      expect(find.text('Companion'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('companion_view_toggle')));
      await tester.pumpAndSettle();
      expect(find.byType(CompanionView), findsOneWidget);
      expect(find.text('Mesa Geral'), findsOneWidget);

      await tester.tap(find.text('Mesa Geral'));
      await tester.pumpAndSettle();
      expect(find.byType(CompanionView), findsNothing);
      expect(find.text('Companion'), findsOneWidget);

      // Guest in room sees disabled "Aguardando host" tile instead of "Salvar"
      await tester.tap(find.byIcon(Icons.casino));
      await tester.pumpAndSettle();
      expect(find.text('Aguardando host'), findsOneWidget);
      expect(find.text('Salvar'), findsNothing);
      await tester.tap(find.text('Aguardando host'));
      await tester.pumpAndSettle();
      expect(find.text('Ferramentas da Mesa'), findsOneWidget);
      await tester.tap(find.byTooltip('Fechar'));
      await tester.pumpAndSettle();

      // Leave room to save offline and verify notes + commander pre-fill
      await tester.tap(find.text('AO VIVO • AB12CD'));
      await flushRealAsync();
      await tester.tap(find.text('Sair da sala'));
      await flushRealAsync();

      await tester.tap(find.byIcon(Icons.casino));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Salvar'));
      await flushRealAsync();

      expect(
        find.widgetWithText(TextField, 'Oponente revelou Cyclonic Rift'),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(TextField, "Atraxa, Praetors' Voice"),
        findsOneWidget,
      );

      await tester.ensureVisible(find.text('Salvar partida'));
      await tester.tap(find.text('Salvar partida'));
      await flushRealAsync();

      final savedMatches = await tester.runAsync(store.matches);
      expect(savedMatches!.length, 1);
      expect(savedMatches.single.notes, 'Oponente revelou Cyclonic Rift');
      expect(
        savedMatches.single.participants.first.commander,
        "Atraxa, Praetors' Voice",
      );

      // Unmount widget cleanly and wait for any pending timers before store.close()
      await tester.pumpWidget(const SizedBox());
      await flushRealAsync();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'hotkeys reload from CollectionStore cache and RoomQrScannerScreen manual fallback parses URI',
    (tester) async {
      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      addTearDown(() async => tester.runAsync(store.close));

      final customHotkeys = [
        const CompanionHotkey(
          label: 'Impact',
          selfDelta: 0,
          opponentsDelta: -2,
        ),
        CompanionHotkey.defaults[1],
        CompanionHotkey.defaults[2],
      ];
      await tester.runAsync(
        () => store.writeCache(
          'mtg-local:life_counter:hotkeys',
          CacheEntry(
            CompanionHotkey.encodeList(customHotkeys),
            DateTime.utc(2099),
          ),
        ),
      );

      final syncHttp = MockClient((req) async {
        if (req.method == 'POST' && req.url.path == '/rooms') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'code': 'QR99ZZ',
              'version': 1,
              'state': body['state'],
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'error': 'Not found'}), 404);
      });

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: LifeCounterScreen(store: store, syncHttpClient: syncHttp),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.casino));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sala Ao Vivo'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Criar Sala'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Impact'), findsOneWidget);

      // Verify RoomQrScannerScreen manual fallback returns parsed RoomQrPayload
      RoomQrPayload? scannedResult;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    scannedResult = await Navigator.push<RoomQrPayload>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const RoomQrScannerScreen(),
                      ),
                    );
                  },
                  child: const Text('Abrir Scanner'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Abrir Scanner'));
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byType(TextField),
        'mtgvault://room?server=http%3A%2F%2F10.0.0.5%3A8090&code=qr99zz',
      );
      await tester.tap(find.text('Conectar'));
      await tester.pumpAndSettle();

      expect(
        scannedResult,
        const RoomQrPayload(serverUrl: 'http://10.0.0.5:8090', code: 'QR99ZZ'),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'LifeCounterScreen uses PATCH for partial updates, PUT for full reset, SSE for instant updates, and falls back to 2s polling',
    (tester) async {
      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      addTearDown(() async => tester.runAsync(store.close));

      var version = 1;
      var pollGets = 0;
      final patchCalls = <Map<String, dynamic>>[];
      final putCalls = <Map<String, dynamic>>[];
      final sseTokens = <String?>[];
      StreamController<List<int>>? sseController;

      Map<String, dynamic> roomState = {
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

      final syncHttp = MockClient.streaming((req, bodyStream) async {
        final rawBody = await bodyStream.bytesToString();
        if (req.method == 'GET' && req.url.path == '/rooms/LIVE99/events') {
          sseTokens.add(req.headers['X-Room-Token']);
          sseController = StreamController<List<int>>();
          sseController!.add(
            utf8.encode(
              'event: state\ndata: ${jsonEncode({'code': 'LIVE99', 'version': version, 'state': roomState})}\n\n',
            ),
          );
          return http.StreamedResponse(
            sseController!.stream,
            200,
            headers: {'content-type': 'text/event-stream; charset=utf-8'},
          );
        }
        if (req.method == 'GET' && req.url.path == '/rooms/LIVE99') {
          pollGets++;
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(
                jsonEncode({
                  'code': 'LIVE99',
                  'version': version,
                  'state': roomState,
                }),
              ),
            ),
            200,
          );
        }
        if (req.method == 'PATCH' && req.url.path == '/rooms/LIVE99') {
          final body = jsonDecode(rawBody) as Map<String, dynamic>;
          patchCalls.add(body);
          roomState = applyRoomStatePatch(roomState, body);
          version++;
          final snap = {
            'code': 'LIVE99',
            'version': version,
            'state': roomState,
          };
          sseController?.add(
            utf8.encode('event: state\ndata: ${jsonEncode(snap)}\n\n'),
          );
          return http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode(snap))),
            200,
          );
        }
        if (req.method == 'PUT' && req.url.path == '/rooms/LIVE99') {
          final body = jsonDecode(rawBody) as Map<String, dynamic>;
          putCalls.add(body);
          roomState = (body['state'] as Map).cast<String, dynamic>();
          version++;
          final snap = {
            'code': 'LIVE99',
            'version': version,
            'state': roomState,
          };
          return http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode(snap))),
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
          home: LifeCounterScreen(store: store, syncHttpClient: syncHttp),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> flushRealAsync([int ms = 80]) async {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(Duration(milliseconds: ms)),
        );
        await tester.pumpAndSettle();
      }

      // Join room using mtgvault:// link with embedded token
      await tester.tap(find.byIcon(Icons.casino));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sala Ao Vivo'));
      await flushRealAsync();

      await tester.enterText(
        find.widgetWithText(TextField, 'Código da sala (para entrar)'),
        'mtgvault://room?server=http%3A%2F%2F192.168.15.9%3A9999&code=LIVE99&token=secretTok77',
      );
      await tester.tap(find.text('Entrar'));
      await flushRealAsync();
      expect(pollGets, 1); // Initial fetch only
      expect(sseTokens, ['secretTok77']);

      // Dismiss join SnackBar
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();

      // Push instant remote SSE update on Jogador 2 (life 40 -> 35) without any poll tick
      version++;
      roomState = applyRoomStatePatch(roomState, {
        'player_index': 1,
        'player_patch': {'life_delta': -5},
      });
      sseController!.add(
        utf8.encode(
          'event: state\ndata: ${jsonEncode({'code': 'LIVE99', 'version': version, 'state': roomState})}\n\n',
        ),
      );
      await flushRealAsync(30);
      expect(find.text('35'), findsOneWidget);
      expect(pollGets, 1); // Zero extra polling while SSE active!

      // Single-player tap sends PATCH (not PUT); join sent claim_seat PATCH
      await tester.tap(find.byIcon(Icons.remove).last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await flushRealAsync();
      expect(patchCalls.length, 2);
      expect(patchCalls.first.containsKey('claim_seat'), isTrue);
      final lifePatch = patchCalls[1];
      expect(lifePatch['player_index'], 0);
      expect(
        (lifePatch['player_patch'] as Map)['life_delta'],
        -1,
      );
      expect(putCalls, isEmpty);
      expect(find.text('39'), findsOneWidget);

      // Full-table reset sends PUT
      await tester.tap(find.byTooltip('Ferramentas da mesa'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reiniciar'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await flushRealAsync();
      expect(putCalls.length, 1);
      expect(find.text('40'), findsWidgets);

      // Simulate SSE stream drop -> automatic fallback to 2s polling picks up remote update
      await sseController!.close();
      await flushRealAsync(40);

      version++;
      roomState = applyRoomStatePatch(roomState, {
        'player_index': 2,
        'player_patch': {'life_delta': -7},
      });
      await tester.pump(const Duration(seconds: 2));
      await flushRealAsync();
      expect(pollGets, greaterThanOrEqualTo(2));
      expect(find.text('33'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await flushRealAsync();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'LifeCounterScreen Host local nesta Wi-Fi starts LocalMatchRoomHost, shows token badge + QR, and stops on Sair da sala',
    (tester) async {
      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      addTearDown(() async => tester.runAsync(store.close));

      LocalMatchRoomHost? createdHost;
      final syncHttp = MockClient((req) async {
        // Return 404 on mock HTTP client so TestWidgetsFlutterBinding doesn't block sockets
        return http.Response(jsonEncode({'error': 'Not found'}), 404);
      });

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: LifeCounterScreen(
            store: store,
            syncHttpClient: syncHttp,
            localRoomHostFactory: () {
              final host = LocalMatchRoomHost(bindHost: '127.0.0.1');
              createdHost = host;
              return host;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> flushRealAsync([int ms = 80]) async {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(Duration(milliseconds: ms)),
        );
        await tester.pumpAndSettle();
      }

      await tester.tap(find.byIcon(Icons.casino));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sala Ao Vivo'));
      await flushRealAsync();

      expect(find.text('Host local nesta Wi-Fi (sem CasaOS)'), findsOneWidget);
      await tester.tap(find.text('Host local nesta Wi-Fi (sem CasaOS)'));
      await tester.pumpAndSettle();

      expect(find.text('Criar Sala Local'), findsOneWidget);
      await tester.tap(find.text('Criar Sala Local'));
      await flushRealAsync();

      expect(createdHost, isNotNull);
      expect(createdHost!.isRunning, isTrue);
      final code = createdHost!.roomCode!;
      final token = createdHost!.roomToken!;
      expect(code.length, 6);
      expect(token, isNotEmpty);

      expect(find.text('Conectado à sala: $code'), findsOneWidget);
      expect(
        find.text('Sala protegida por token na Wi-Fi local'),
        findsOneWidget,
      );
      expect(find.byType(QrImageView), findsOneWidget);
      expect(find.text('Copiar link com token'), findsOneWidget);

      // Leaving room immediately stops the HttpServer
      await tester.tap(find.text('Sair da sala'));
      await flushRealAsync();
      expect(createdHost!.isRunning, isFalse);

      await tester.pumpWidget(const SizedBox());
      await flushRealAsync();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'MtgVaultApp startup URI and LifeCounterScreen initialRoomPayload auto-join live room',
    (tester) async {
      expect(
        MtgVaultApp.startupRoomPayloadFromUri(
          Uri.parse('https://cabinets-whats-craft-receiver.trycloudflare.com/vault/'),
        ),
        isNull,
      );
      expect(
        MtgVaultApp.startupRoomPayloadFromUri(
          Uri.parse(
            'https://cabinets-whats-craft-receiver.trycloudflare.com/vault/?room=AUTO77&server=http%3A%2F%2F10.0.0.8%3A8090&token=webTok',
          ),
        ),
        const RoomQrPayload(
          serverUrl: 'http://10.0.0.8:8090',
          code: 'AUTO77',
          token: 'webTok',
        ),
      );

      final seenTokens = <String, String?>{};
      final roomState = {
        'player_count': 4,
        'starting_life': 40,
        'monarch_index': null,
        'players': [
          {'name': 'Host', 'life': 40},
          {'name': 'Convidado', 'life': 38},
          {'name': 'Jogador 3', 'life': 40},
          {'name': 'Jogador 4', 'life': 40},
        ],
      };

      final syncHttp = MockClient((req) async {
        seenTokens['${req.method} ${req.url.path}'] =
            req.headers['X-Room-Token'];
        if (req.method == 'GET' && req.url.path == '/rooms/AUTO77') {
          return http.Response(
            jsonEncode({'code': 'AUTO77', 'version': 1, 'state': roomState}),
            200,
          );
        }
        return http.Response(jsonEncode({'error': 'Not found'}), 404);
      });

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MtgVaultApp(
          initialUri: Uri.parse(
            'https://cabinets-whats-craft-receiver.trycloudflare.com/vault/?room=AUTO77&server=http%3A%2F%2F10.0.0.8%3A8090&token=webTok',
          ),
          openStore: () =>
              CollectionStore.open(databasePath: inMemoryDatabasePath),
          syncHttpClient: syncHttp,
        ),
      );
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 120)),
      );
      await tester.pumpAndSettle();
      for (var i = 0;
          i < 20 &&
              find
                  .widgetWithText(TextField, 'Nome (Entrar como convidado)')
                  .evaluate()
                  .isEmpty;
          i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pumpAndSettle();
      }

      // Not logged in & no cached guest_name -> prompts for guest name before joining
      expect(find.byType(LifeCounterScreen), findsOneWidget);
      expect(
        find.widgetWithText(TextField, 'Nome (Entrar como convidado)'),
        findsOneWidget,
      );
      expect(find.text('Automático (próxima vaga livre)'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'Nome (Entrar como convidado)'),
        'Convidado Web',
      );
      await tester.tap(find.text('Entrar'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 120)),
      );
      await tester.pumpAndSettle();
      for (var i = 0;
          i < 30 &&
              (find.byType(CompanionView).evaluate().isEmpty ||
                  find.byType(Dialog).evaluate().isNotEmpty);
          i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pumpAndSettle();
      }

      expect(find.byType(CompanionView), findsOneWidget);
      expect(find.text('AO VIVO • AUTO77'), findsOneWidget);
      expect(find.text('Conectado à sala AUTO77'), findsOneWidget);
      expect(find.text('Host'), findsWidgets);
      expect(find.text('Convidado'), findsOneWidget);
      expect(seenTokens['GET /rooms/AUTO77'], 'webTok');

      await tester.tap(find.byTooltip('Voltar'));
      await tester.pumpAndSettle();
      expect(find.byType(LifeCounterScreen), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Host-only reporting broadcasts reported_match and guests auto-import deduplicated preserving personal notes',
    (tester) async {
      final tmpDir = Directory.systemTemp.createTempSync('mtg_room_report_');
      addTearDown(() async {
        if (tmpDir.existsSync()) {
          tmpDir.deleteSync(recursive: true);
        }
      });
      final hostStore = (await tester.runAsync(
        () => CollectionStore.open(databasePath: '${tmpDir.path}/host.db'),
      ))!;
      final guest1Store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: '${tmpDir.path}/guest1.db'),
      ))!;
      final guest2Store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: '${tmpDir.path}/guest2.db'),
      ))!;
      addTearDown(() async {
        await tester.runAsync(hostStore.close);
        await tester.runAsync(guest1Store.close);
        await tester.runAsync(guest2Store.close);
      });

      var version = 1;
      final patchCalls = <Map<String, dynamic>>[];
      StreamController<List<int>>? guest1Sse;
      Map<String, dynamic> roomState = {
        'player_count': 2,
        'starting_life': 40,
        'monarch_index': null,
        'players': [
          {'name': 'HostPlayer', 'life': 40, 'poison': 0},
          {'name': 'GuestPlayer', 'life': 40, 'poison': 0},
        ],
      };

      MockClient buildServerClient({
        required bool allowSse,
        void Function(StreamController<List<int>>)? onSse,
      }) => MockClient.streaming((req, bodyStream) async {
        final rawBody = await bodyStream.bytesToString();
        if (req.method == 'POST' && req.url.path == '/rooms') {
          final body = jsonDecode(rawBody) as Map<String, dynamic>;
          roomState = (body['state'] as Map).cast<String, dynamic>();
          version = 1;
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(
                jsonEncode({
                  'code': 'HOST01',
                  'version': version,
                  'state': roomState,
                }),
              ),
            ),
            201,
          );
        }
        if (req.method == 'GET' && req.url.path == '/rooms/HOST01/events') {
          if (!allowSse) {
            return http.StreamedResponse(
              Stream.value(
                utf8.encode(jsonEncode({'error': 'SSE not available'})),
              ),
              404,
            );
          }
          final ctrl = StreamController<List<int>>();
          onSse?.call(ctrl);
          ctrl.add(
            utf8.encode(
              'event: state\ndata: ${jsonEncode({'code': 'HOST01', 'version': version, 'state': roomState})}\n\n',
            ),
          );
          return http.StreamedResponse(
            ctrl.stream,
            200,
            headers: {'content-type': 'text/event-stream; charset=utf-8'},
          );
        }
        if (req.method == 'GET' && req.url.path == '/rooms/HOST01') {
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(
                jsonEncode({
                  'code': 'HOST01',
                  'version': version,
                  'state': roomState,
                }),
              ),
            ),
            200,
          );
        }
        if (req.method == 'PATCH' && req.url.path == '/rooms/HOST01') {
          final body = jsonDecode(rawBody) as Map<String, dynamic>;
          patchCalls.add(body);
          roomState = applyRoomStatePatch(roomState, body);
          version++;
          final snap = {
            'code': 'HOST01',
            'version': version,
            'state': roomState,
          };
          if (guest1Sse != null && !guest1Sse!.isClosed) {
            guest1Sse!.add(
              utf8.encode('event: state\ndata: ${jsonEncode(snap)}\n\n'),
            );
          }
          return http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode(snap))),
            200,
          );
        }
        return http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode({'error': 'Not found'}))),
          404,
        );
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

      // 1. Host creates room (with 2 players, second player at 1 life so -1 triggers auto-end)
      final hostClient = buildServerClient(allowSse: false);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: LifeCounterScreen(store: hostStore, syncHttpClient: hostClient),
        ),
      );
      await flushRealAsync();

      await tester.tap(find.byIcon(Icons.casino));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Jogadores'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('2 jogadores'));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.casino));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sala Ao Vivo'));
      await flushRealAsync();
      await tester.tap(find.text('Criar Sala'));
      await flushRealAsync();
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();

      // Host opens Save from Ferramentas da mesa -> enabled "Salvar", saves & broadcasts reported_match
      await tester.tap(find.byTooltip('Ferramentas da mesa'));
      await tester.pumpAndSettle();
      expect(find.text('Salvar'), findsOneWidget);
      expect(find.text('Aguardando host'), findsNothing);
      await tester.tap(find.text('Salvar'));
      await flushRealAsync();

      await tester.enterText(
        find.widgetWithText(TextField, 'Nota da partida (opcional)'),
        'Nota oficial do host',
      );
      await tester.ensureVisible(find.text('Salvar partida'));
      await tester.tap(find.text('Salvar partida'));
      await flushRealAsync();

      expect(
        patchCalls.any((p) => p.containsKey('reported_match')),
        isTrue,
      );
      final broadcastedMatch =
          roomState['reported_match'] as Map<String, dynamic>;
      expect(broadcastedMatch['notes'], 'Nota oficial do host');
      expect((await tester.runAsync(hostStore.matches))!.length, 1);

      // Reset roomState back to live game before testing guests (Host claims seat 0)
      final reportedPayload = Map<String, dynamic>.from(broadcastedMatch);
      roomState = {
        'player_count': 2,
        'starting_life': 40,
        'monarch_index': null,
        'players': [
          {
            'name': 'HostPlayer',
            'claimed_by': 'host-client-1',
            'life': 40,
            'poison': 0,
          },
          {'name': 'GuestPlayer', 'life': 1, 'poison': 0},
        ],
      };
      version = 1;

      await tester.runAsync(
        () => guest1Store.writeCache(
          'mtg-local:guest_name',
          CacheEntry('Guest1', DateTime.utc(2099)),
        ),
      );
      await tester.runAsync(
        () => guest2Store.writeCache(
          'mtg-local:guest_name',
          CacheEntry('Guest2', DateTime.utc(2099)),
        ),
      );

      // 2. Guest 1 joins via initialRoomPayload with SSE and writes personal notes
      final guest1Client = buildServerClient(
        allowSse: true,
        onSse: (c) => guest1Sse = c,
      );
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          theme: AppTheme.dark,
          home: LifeCounterScreen(
            store: guest1Store,
            syncHttpClient: guest1Client,
            initialRoomPayload: const RoomQrPayload(
              serverUrl: 'http://192.168.15.4:8090',
              code: 'HOST01',
            ),
          ),
        ),
      );
      await flushRealAsync();
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();

      // Guest checks Ferramentas da mesa -> "Aguardando host" disabled
      await tester.tap(find.byTooltip('Ferramentas da mesa'));
      await tester.pumpAndSettle();
      expect(find.text('Aguardando host'), findsOneWidget);
      expect(find.text('Salvar'), findsNothing);
      await tester.tap(find.byTooltip('Fechar'));
      await tester.pumpAndSettle();

      // Guest writes personal notes
      await tester.tap(find.text('Notas'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).last,
        'Minha anotação secreta',
      );
      await tester.tap(find.text('Concluir'));
      await tester.pumpAndSettle();

      // Guest deals lethal (-1 to their own claimed seat 1 at 1 life) -> shows waiting notice
      await tester.tap(find.byIcon(Icons.remove).last);
      await tester.pump();
      await tester.pump();
      expect(
        find.text('Partida finalizada! Aguardando o host reportar o resultado.'),
        findsOneWidget,
      );
      expect(find.text('Salvar partida'), findsNothing);
      await tester.pump(const Duration(seconds: 5));
      await flushRealAsync();

      // Host sends reported_match over SSE -> Guest 1 auto-imports preserving personal notes
      version++;
      roomState = applyRoomStatePatch(roomState, {
        'reported_match': reportedPayload,
      });
      guest1Sse!.add(
        utf8.encode(
          'event: state\ndata: ${jsonEncode({'code': 'HOST01', 'version': version, 'state': roomState})}\n\n',
        ),
      );
      for (var i = 0;
          i < 30 && find.text('Partida salva no seu histórico!').evaluate().isEmpty;
          i++) {
        await flushRealAsync(40);
      }

      expect(find.text('Partida salva no seu histórico!'), findsOneWidget);
      final g1Matches = await tester.runAsync(guest1Store.matches);
      expect(g1Matches!.length, 1);
      expect(g1Matches.single.notes, 'Minha anotação secreta');

      // Duplicate SSE event with same played_at does NOT duplicate match
      version++;
      roomState = applyRoomStatePatch(roomState, {
        'player_index': 0,
        'player_patch': {'life_delta': -1},
      });
      guest1Sse!.add(
        utf8.encode(
          'event: state\ndata: ${jsonEncode({'code': 'HOST01', 'version': version, 'state': roomState})}\n\n',
        ),
      );
      await flushRealAsync(80);
      expect((await tester.runAsync(guest1Store.matches))!.length, 1);

      await guest1Sse!.close();
      await tester.pumpWidget(const SizedBox());
      await flushRealAsync();

      // 3. Guest 2 (no personal notes) receives reported_match via polling and keeps host notes
      roomState = {
        'player_count': 2,
        'starting_life': 40,
        'monarch_index': null,
        'players': [
          {
            'name': 'HostPlayer',
            'claimed_by': 'host-client-1',
            'life': 40,
            'poison': 0,
          },
          {'name': 'GuestPlayer', 'life': 20, 'poison': 0},
        ],
      };
      version = 1;
      final guest2Client = buildServerClient(allowSse: false);
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          theme: AppTheme.dark,
          home: LifeCounterScreen(
            store: guest2Store,
            syncHttpClient: guest2Client,
            initialRoomPayload: const RoomQrPayload(
              serverUrl: 'http://192.168.15.4:8090',
              code: 'HOST01',
            ),
          ),
        ),
      );
      await flushRealAsync();
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();

      version++;
      roomState = applyRoomStatePatch(roomState, {
        'reported_match': reportedPayload,
      });
      await tester.pump(const Duration(seconds: 2));
      for (var i = 0;
          i < 30 && find.text('Partida salva no seu histórico!').evaluate().isEmpty;
          i++) {
        await flushRealAsync(40);
      }

      expect(find.text('Partida salva no seu histórico!'), findsOneWidget);
      final g2Matches = await tester.runAsync(guest2Store.matches);
      expect(g2Matches!.length, 1);
      expect(g2Matches.single.notes, 'Nota oficial do host');

      await tester.pumpWidget(const SizedBox());
      await flushRealAsync();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'CollectionStore.updateMatchNotes and MatchHistoryScreen allow editing personal notes',
    (tester) async {
      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      addTearDown(() async => tester.runAsync(store.close));

      final createdAt = DateTime.utc(2026, 12, 1, 20, 0);
      final saved = (await tester.runAsync(
        () => store.saveMatch(
          MatchRecord(
            playedAt: createdAt,
            durationSeconds: 1800,
            winnerName: 'Host',
            winType: WinType.combo,
            playerCount: 4,
            participants: const [
              MatchParticipant(name: 'Host', isWinner: true),
              MatchParticipant(name: 'Você', isSelf: true),
            ],
            notes: 'Nota inicial da sala',
            updatedAt: createdAt,
          ),
        ),
      ))!;

      await tester.runAsync(
        () => store.updateMatchNotes(saved.id!, 'Nota via store'),
      );
      final afterStoreUpdate = await tester.runAsync(store.matches);
      expect(afterStoreUpdate!.single.notes, 'Nota via store');

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: MatchHistoryScreen(store: store),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Nota via store'), findsOneWidget);
      expect(find.text('Editar minhas anotações'), findsOneWidget);

      await tester.tap(find.text('Editar minhas anotações'));
      await tester.pumpAndSettle();

      expect(find.text('Minhas anotações'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'Anotações pessoais da partida'),
        'Guardar interação para o turno 5',
      );
      await tester.tap(find.text('Salvar'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Guardar interação para o turno 5'), findsOneWidget);
      expect(find.text('Anotações atualizadas!'), findsOneWidget);

      final updatedList = await tester.runAsync(store.matches);
      expect(updatedList!.single.notes, 'Guardar interação para o turno 5');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Deck / Cmdr picker lets user choose a saved deck (partners + Scryfall image fallback), remembers linked deck for Save Match, syncs room, and falls back to manual commander picker',
    (tester) async {
      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      addTearDown(() async => tester.runAsync(store.close));

      late Deck deck1;
      late Deck deck2;
      await tester.runAsync(() async {
        deck1 = await store.createDeck(
          name: 'Atraxa Control',
          format: DeckFormat.commander,
        );
        await store.addCardToDeck(
          DeckCard(
            deckId: deck1.id!,
            scryfallId: 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
            name: "Atraxa, Praetors' Voice",
            setCode: 'cmm',
            collectorNumber: '1',
            zone: DeckZone.commander,
            imageUri: 'https://cards.scryfall.io/normal/front/atraxa.jpg',
          ),
        );

        deck2 = await store.createDeck(
          name: 'Tymna & Thrasios',
          format: DeckFormat.commander,
        );
        await store.addCardToDeck(
          DeckCard(
            deckId: deck2.id!,
            scryfallId: '12345678-1234-1234-1234-123456789abc',
            name: 'Tymna the Weaver',
            setCode: 'c16',
            collectorNumber: '48',
            zone: DeckZone.commander,
          ),
        );
        await store.addCardToDeck(
          DeckCard(
            deckId: deck2.id!,
            scryfallId: 'abcdef12-3456-7890-abcd-ef1234567890',
            name: 'Thrasios, Triton Hero',
            setCode: 'c16',
            collectorNumber: '46',
            zone: DeckZone.commander,
          ),
        );
      });

      var version = 1;
      final patchCalls = <Map<String, dynamic>>[];
      Map<String, dynamic> roomState = {
        'player_count': 4,
        'starting_life': 40,
        'monarch_index': null,
        'players': [
          {'name': 'Jogador 1', 'life': 40},
          {'name': 'Jogador 2', 'life': 40},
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
            jsonEncode({
              'code': 'DCK123',
              'version': version,
              'state': roomState,
            }),
            200,
          );
        }
        if (req.method == 'GET' && req.url.path == '/rooms/DCK123') {
          return http.Response(
            jsonEncode({
              'code': 'DCK123',
              'version': version,
              'state': roomState,
            }),
            200,
          );
        }
        if (req.method == 'PATCH' && req.url.path == '/rooms/DCK123') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          patchCalls.add(body);
          roomState = applyRoomStatePatch(roomState, body);
          version++;
          return http.Response(
            jsonEncode({
              'code': 'DCK123',
              'version': version,
              'state': roomState,
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'error': 'Not found'}), 404);
      });

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      Future<void> flushRealAsync([int ms = 80]) async {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(Duration(milliseconds: ms)),
        );
        await tester.pumpAndSettle();
      }

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: LifeCounterScreen(store: store, syncHttpClient: syncHttp),
        ),
      );
      await flushRealAsync();

      // Create live room so user is host in Companion View
      await tester.tap(find.byIcon(Icons.casino));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sala Ao Vivo'));
      await flushRealAsync();
      await tester.tap(find.text('Criar Sala'));
      await flushRealAsync();
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();

      // Check Player Counters sheet initially shows 'Deck / Cmdr' and opens the deck picker
      await tester.tap(find.byIcon(Icons.tune));
      await tester.pumpAndSettle();
      expect(find.text('Deck / Cmdr'), findsNWidgets(2));
      await tester.tap(find.text('Deck / Cmdr').last);
      await flushRealAsync();
      expect(find.text('Atraxa Control'), findsOneWidget);
      await tester.tap(find.text('Fechar'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // Tap Deck / Cmdr in Companion top bar
      expect(find.text('Deck / Cmdr'), findsOneWidget);
      await tester.tap(find.text('Deck / Cmdr'));
      await flushRealAsync();

      expect(find.text('Atraxa Control'), findsOneWidget);
      expect(find.text("Comandante: Atraxa, Praetors' Voice"), findsOneWidget);
      expect(find.text('Tymna & Thrasios'), findsOneWidget);
      expect(
        find.text('Parceiros: Tymna the Weaver & Thrasios, Triton Hero'),
        findsOneWidget,
      );
      expect(find.text('Escolher só o comandante (sem deck)'), findsOneWidget);

      // Select partner deck (deck2)
      await tester.tap(find.text('Tymna & Thrasios'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 450));
      await flushRealAsync();

      expect(patchCalls.length, 1);
      final playerPatch = patchCalls.single['player_patch'] as Map;
      expect(
        playerPatch['commander_name'],
        'Tymna the Weaver & Thrasios, Triton Hero',
      );
      expect(
        playerPatch['commander_image_uri'],
        'https://cards.scryfall.io/small/front/1/2/12345678-1234-1234-1234-123456789abc.jpg',
      );
      expect(
        playerPatch['commander_art_uri'],
        'https://cards.scryfall.io/art_crop/front/1/2/12345678-1234-1234-1234-123456789abc.jpg',
      );
      expect(playerPatch['has_partner'], isTrue);

      // Open Save Match sheet -> linked deck2 is pre-selected instead of deck1!
      await tester.tap(find.byTooltip('Ferramentas da mesa'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Salvar'));
      await flushRealAsync();

      expect(
        find.widgetWithText(
          TextField,
          'Tymna the Weaver & Thrasios, Triton Hero',
        ),
        findsOneWidget,
      );
      await tester.ensureVisible(find.text('Salvar partida'));
      await tester.tap(find.text('Salvar partida'));
      await flushRealAsync();

      final savedMatches = await tester.runAsync(store.matches);
      expect(savedMatches!.length, 1);
      expect(savedMatches.single.deckId, deck2.id);
      expect(savedMatches.single.participants.first.deckName, 'Tymna & Thrasios');
      expect(
        savedMatches.single.participants.first.commander,
        'Tymna the Weaver & Thrasios, Triton Hero',
      );

      // Also verify "Escolher só o comandante (sem deck)" opens manual commander picker
      await tester.tap(find.text('Deck / Cmdr'));
      await flushRealAsync();
      await tester.tap(find.text('Escolher só o comandante (sem deck)'));
      await tester.pumpAndSettle();
      expect(find.text('Definir Comandante'), findsOneWidget);
      await tester.tap(find.text('Fechar'));
      await tester.pumpAndSettle();

      await tester.pumpWidget(const SizedBox());
      await flushRealAsync();
      expect(tester.takeException(), isNull);
    },
  );

  test('deriveArtCropUri extracts art_crop from cardJson, builds UUID art_crop URL, or falls back', () {
    // 1. Direct image_uris.art_crop in cardJson
    expect(
      deriveArtCropUri(
        '11111111-1111-1111-1111-111111111111',
        cardJson: jsonEncode({
          'image_uris': {
            'art_crop': 'https://cards.scryfall.io/art_crop/custom/direct.jpg',
          },
        }),
      ),
      'https://cards.scryfall.io/art_crop/custom/direct.jpg',
    );

    // 2. Multi-faced card_faces[0].image_uris.art_crop
    expect(
      deriveArtCropUri(
        '11111111-1111-1111-1111-111111111111',
        cardJson: jsonEncode({
          'card_faces': [
            {
              'image_uris': {
                'art_crop': 'https://cards.scryfall.io/art_crop/custom/face0.jpg',
              },
            },
          ],
        }),
      ),
      'https://cards.scryfall.io/art_crop/custom/face0.jpg',
    );

    // 3. Valid Scryfall UUID without art_crop in cardJson
    expect(
      deriveArtCropUri('ABCDEF12-3456-7890-ABCD-EF1234567890'),
      'https://cards.scryfall.io/art_crop/front/a/b/abcdef12-3456-7890-abcd-ef1234567890.jpg',
    );

    // 4. Non-UUID fallback
    expect(
      deriveArtCropUri(
        'not-a-uuid',
        fallbackImageUri: 'https://example.com/fallback.jpg',
      ),
      'https://example.com/fallback.jpg',
    );
  });

  testWidgets(
    'Unique seat claiming assigns distinct seats for guests and logged-in users, handles 409 conflicts, switches seats in _pickMySeat, and renders commanderArtUri background',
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
          {
            'name': 'HostAlice',
            'claimed_by': 'host-alice',
            'life': 40,
            'commander_name': 'Krenko',
            'commander_image_uri':
                'https://cards.scryfall.io/normal/front/1/1/11111111-1111-1111-1111-111111111111.jpg',
          },
          {'name': 'Jogador 2', 'life': 40},
          {'name': 'Jogador 3', 'life': 40},
          {'name': 'Jogador 4', 'life': 40},
        ],
      };

      final syncHttp = MockClient((req) async {
        if (req.method == 'GET' && req.url.path == '/rooms/SEAT04') {
          return http.Response(
            jsonEncode({'code': 'SEAT04', 'version': version, 'state': roomState}),
            200,
          );
        }
        if (req.method == 'PATCH' && req.url.path == '/rooms/SEAT04') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          try {
            roomState = applyRoomStatePatch(roomState, body);
            version++;
            return http.Response(
              jsonEncode({
                'code': 'SEAT04',
                'version': version,
                'state': roomState,
              }),
              200,
            );
          } on RoomConflictException catch (e) {
            return http.Response(jsonEncode({'error': e.message}), 409);
          } on FormatException catch (e) {
            return http.Response(jsonEncode({'error': e.message}), 400);
          }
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

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: LifeCounterScreen(store: store, syncHttpClient: syncHttp),
        ),
      );
      await flushRealAsync();

      // Open Sala Ao Vivo via middle bar wifi button
      await tester.tap(find.byIcon(Icons.wifi_tethering));
      await flushRealAsync();

      expect(
        find.widgetWithText(TextField, 'Nome (Entrar como convidado)'),
        findsOneWidget,
      );
      expect(find.text('Automático (próxima vaga livre)'), findsOneWidget);

      // Attempting to claim occupied seat 0 (Jogador 1) shows 409 error in dialog
      await tester.enterText(
        find.widgetWithText(TextField, 'Nome (Entrar como convidado)'),
        'Lucas',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Código da sala (para entrar)'),
        'SEAT04',
      );
      await tester.tap(find.text('Automático (próxima vaga livre)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Jogador 1').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Entrar'));
      await flushRealAsync();

      expect(
        find.text('Esta vaga já está ocupada por outro jogador.'),
        findsOneWidget,
      );

      // Switch dropdown back to Automático -> claims seat 1 (index 1)
      await tester.tap(find.text('Jogador 1').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Automático (próxima vaga livre)').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Entrar'));
      await flushRealAsync();

      expect(find.byType(CompanionView), findsOneWidget);
      final cachedGuest = await tester.runAsync(
        () => store.readCache('mtg-local:guest_name'),
      );
      final cachedClientId = await tester.runAsync(
        () => store.readCache('mtg-local:client_id'),
      );
      expect(cachedGuest?.body, 'Lucas');
      expect(cachedClientId?.body, isNotEmpty);

      // Seat 1 is claimed by Lucas (not seat 0!), and seat 0 derived commanderArtUri on the fly
      final playersAfterJoin = roomState['players'] as List;
      expect((playersAfterJoin[1] as Map)['name'], 'Lucas');
      expect((playersAfterJoin[1] as Map)['claimed_by'], cachedClientId!.body);

      // Open _pickMySeat -> shows Ocupado por HostAlice, Ocupado por Lucas (Você), Livre
      await tester.tap(find.text('Lucas').first);
      await flushRealAsync();
      expect(find.text('Ocupado por HostAlice'), findsOneWidget);
      expect(find.text('Ocupado por Lucas (Você)'), findsOneWidget);
      expect(find.text('Livre'), findsNWidgets(2));

      // Claim free seat 2 (Jogador 3) via _pickMySeat
      await tester.tap(find.text('Jogador 3').last);
      await flushRealAsync();
      final playersAfterSwitch = roomState['players'] as List;
      expect((playersAfterSwitch[2] as Map)['claimed_by'], cachedClientId.body);
      expect((playersAfterSwitch[2] as Map)['name'], 'Lucas');
      expect((playersAfterSwitch[1] as Map).containsKey('claimed_by'), isFalse);

      // Focus HostAlice (seat 0) -> spotlight renders derived art_crop background Image.network
      await tester.tap(find.text('HostAlice'));
      await tester.pumpAndSettle();
      final spotlightArt = find.byWidgetPredicate(
        (w) =>
            w is Image &&
            w.image is NetworkImage &&
            (w.image as NetworkImage).url ==
                'https://cards.scryfall.io/art_crop/front/1/1/11111111-1111-1111-1111-111111111111.jpg',
      );
      expect(spotlightArt, findsOneWidget);

      // Switch to Mesa Geral -> middle bar wifi_tethering is highlighted green + art renders
      await tester.tap(find.byKey(const ValueKey('companion_view_toggle')));
      await tester.pumpAndSettle();
      final wifiIcon = tester.widget<Icon>(find.byIcon(Icons.wifi_tethering));
      expect(wifiIcon.color, Colors.greenAccent);
      expect(spotlightArt, findsOneWidget);

      // Also verify logged-in session pre-fills username when opening room dialog
      await tester.pumpWidget(const SizedBox());
      await flushRealAsync();
      await tester.runAsync(
        () => store.writeCache(
          'mtg-local:sync_session',
          CacheEntry(
            jsonEncode({
              'server_url': 'http://127.0.0.1:8090',
              'username': 'SkityAccount',
              'token': 'tok-123',
            }),
            DateTime.utc(2099),
          ),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          theme: AppTheme.dark,
          home: LifeCounterScreen(store: store, syncHttpClient: syncHttp),
        ),
      );
      await flushRealAsync();
      await tester.tap(find.byIcon(Icons.wifi_tethering));
      await flushRealAsync();
      expect(find.widgetWithText(TextField, 'SkityAccount'), findsOneWidget);
      expect(find.text('Seu nome na mesa'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await flushRealAsync();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Room dialog copies shareable link, Host releases stuck seats via Gerenciar vagas, and Companion View provides quick Dano Cmdr access & pill',
    (tester) async {
      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      addTearDown(() async => tester.runAsync(store.close));

      final copiedTexts = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          final args = call.arguments as Map?;
          final text = args?['text']?.toString();
          if (text != null) copiedTexts.add(text);
        }
        return null;
      });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );

      var version = 1;
      final patchCalls = <Map<String, dynamic>>[];
      Map<String, dynamic> roomState = {
        'player_count': 4,
        'starting_life': 40,
        'monarch_index': null,
        'players': [
          {'name': 'HostPlayer', 'claimed_by': 'host-id', 'life': 40},
          {
            'name': 'Carlos',
            'claimed_by': 'stuck-carlos',
            'life': 40,
            'commander_name': 'Krenko, Mob Boss',
          },
          {'name': 'Jogador 3', 'life': 40},
          {'name': 'Jogador 4', 'life': 40},
        ],
      };

      final syncHttp = MockClient((req) async {
        if (req.method == 'POST' && req.url.path == '/rooms') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final postedPlayers = body['state']['players'] as List;
          // Preserve stuck seat 1 from server fixture so Host can release it
          final hostSeat = (postedPlayers[0] as Map).cast<String, dynamic>();
          roomState = {
            ...roomState,
            'players': [
              hostSeat,
              roomState['players'][1],
              roomState['players'][2],
              roomState['players'][3],
            ],
          };
          version = 1;
          return http.Response(
            jsonEncode({'code': 'POLISH', 'version': version, 'state': roomState}),
            200,
          );
        }
        if (req.method == 'GET' && req.url.path == '/rooms/POLISH') {
          return http.Response(
            jsonEncode({'code': 'POLISH', 'version': version, 'state': roomState}),
            200,
          );
        }
        if (req.method == 'PATCH' && req.url.path == '/rooms/POLISH') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          patchCalls.add(body);
          roomState = applyRoomStatePatch(roomState, body);
          version++;
          return http.Response(
            jsonEncode({'code': 'POLISH', 'version': version, 'state': roomState}),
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

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: LifeCounterScreen(store: store, syncHttpClient: syncHttp),
        ),
      );
      await flushRealAsync();

      // Host creates online room
      await tester.tap(find.byIcon(Icons.wifi_tethering));
      await flushRealAsync();
      await tester.enterText(
        find.widgetWithText(TextField, 'Nome (Entrar como convidado)'),
        'HostPlayer',
      );
      await tester.tap(find.text('Criar Sala'));
      await flushRealAsync();

      // Dismiss join SnackBar
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();

      // Open Room dialog -> verify "Copiar link da sala" + live occupant status + "Gerenciar vagas"
      await tester.tap(find.text('AO VIVO • POLISH'));
      await flushRealAsync();

      expect(find.text('Copiar código POLISH'), findsOneWidget);
      expect(find.text('Copiar link da sala'), findsOneWidget);
      expect(find.text('Vagas (2/4 ocupadas)'), findsOneWidget);
      expect(find.text('Gerenciar vagas'), findsOneWidget);

      await tester.tap(find.text('Copiar link da sala'));
      await flushRealAsync();
      expect(copiedTexts, hasLength(1));
      expect(
        copiedTexts.single,
        startsWith('https://skity-midia.tail04bcb5.ts.net/vault/?room=POLISH'),
      );

      // Open "Gerenciar vagas" -> shows Sua vaga, Ocupado por Carlos, Livre, and "Liberar vaga"
      await tester.tap(find.text('Gerenciar vagas'));
      await flushRealAsync();

      expect(find.text('Ocupado por HostPlayer (Você)'), findsOneWidget);
      expect(find.text('Sua vaga'), findsOneWidget);
      expect(find.text('Ocupado por Carlos'), findsOneWidget);
      expect(find.text('Livre'), findsNWidgets(2));
      expect(find.text('Liberar vaga'), findsOneWidget);

      // Tap "Liberar vaga" -> sends release_seat: 1 and updates seat to Livre
      await tester.tap(find.text('Liberar vaga'));
      await flushRealAsync();

      expect(patchCalls.any((p) => p['release_seat'] == 1), isTrue);
      expect(find.text('Ocupado por Carlos'), findsNothing);
      expect(find.text('Livre'), findsNWidgets(3));
      final releasedSeat = (roomState['players'] as List)[1] as Map;
      expect(releasedSeat.containsKey('claimed_by'), isFalse);

      // Close seat dialog and room dialog
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fechar'));
      await tester.pumpAndSettle();

      // Quick Commander Damage access via "Dano Cmdr" button in Companion View
      expect(find.text('Dano Cmdr'), findsOneWidget);
      await tester.tap(find.text('Dano Cmdr'));
      await flushRealAsync();

      expect(find.text('Dano de Comandante em HostPlayer'), findsOneWidget);
      // Apply +5 commander damage from Jogador 2 (Krenko, Mob Boss)
      await tester.tap(find.text('+5').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await flushRealAsync();

      expect(find.text('35 vida'), findsOneWidget);
      await tester.tap(find.text('Fechar'));
      await tester.pumpAndSettle();

      // Opponent card for seat 1 now shows ⚔️ Cmdr 5 pill
      expect(find.text('⚔️ Cmdr 5'), findsOneWidget);

      // Tapping the ⚔️ Cmdr 5 pill opens quick commander damage directly (not focus switch)
      await tester.tap(find.text('⚔️ Cmdr 5'));
      await flushRealAsync();
      expect(find.text('Dano de Comandante em HostPlayer'), findsOneWidget);
      expect(find.text('Editando: Jogador 2'), findsNothing);

      // Adjust -1 -> damage drops to 4, self life rises to 36
      await tester.tap(find.text('-1').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await flushRealAsync();

      await tester.tap(find.text('Fechar'));
      await tester.pumpAndSettle();
      expect(find.text('⚔️ Cmdr 4'), findsOneWidget);
      expect(find.text('36'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await flushRealAsync();
      expect(tester.takeException(), isNull);
    },
  );
}
