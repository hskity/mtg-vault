import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mtg_vault/core/achievement_audio.dart';
import 'package:mtg_vault/core/app_theme.dart';
import 'package:mtg_vault/data/api_cache.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/domain/achievements.dart';
import 'package:mtg_vault/domain/deck.dart';
import 'package:mtg_vault/domain/match_record.dart';
import 'package:mtg_vault/features/home/profile_screen.dart';
import 'package:mtg_vault/features/life_counter/life_counter_screen.dart';
import 'package:mtg_vault/features/life_counter/room_state_patch.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  tearDown(() async {
    await AchievementAudio.resetForTest();
  });

  test('AchievementCatalog, persistence, and checkMatchAchievements logic', () async {
    final store = await CollectionStore.open(databasePath: inMemoryDatabasePath);
    addTearDown(store.close);

    expect(AchievementCatalog.all.length, 16);
    expect(AchievementCatalog.pakal.id, 'pakal');
    expect(AchievementCatalog.pakal.title, 'PAKAL!!!');
    expect(
      AchievementCatalog.pakal.description,
      'Vença uma partida com Anim Pakal, Thousandth Moon como comandante.',
    );

    expect(await store.isUnlocked('pakal'), isFalse);
    expect(await store.loadUnlockedAchievements(), isEmpty);

    // Even with an active 'skity' sync session, 'pakal' remains secret & locked
    await store.writeCache(
      'mtg-local:sync_session',
      CacheEntry(
        jsonEncode({'username': 'skity', 'server_url': 'http://127.0.0.1:8090'}),
        DateTime.utc(2099),
      ),
    );
    expect(await store.isUnlocked('pakal'), isFalse);
    expect(await store.loadUnlockedAchievements(), isEmpty);

    // Non-matching match
    final atraxaWin = MatchRecord(
      playedAt: DateTime.utc(2026, 12, 1),
      winnerName: 'Jogador 1',
      winType: WinType.combat,
      playerCount: 4,
      participants: const [
        MatchParticipant(
          name: 'Jogador 1',
          commander: "Atraxa, Praetors' Voice",
          isWinner: true,
          isSelf: true,
        ),
      ],
      updatedAt: DateTime.utc(2026, 12, 1),
    );
    expect(checkMatchAchievements(atraxaWin), isEmpty);

    // Draw does not unlock even with Anim Pakal
    final pakalDraw = MatchRecord(
      playedAt: DateTime.utc(2026, 12, 1),
      winnerName: '',
      winType: WinType.draw,
      playerCount: 4,
      participants: const [
        MatchParticipant(
          name: 'Jogador 1',
          commander: 'Anim Pakal, Thousandth Moon',
          isWinner: false,
          isSelf: true,
        ),
      ],
      updatedAt: DateTime.utc(2026, 12, 1),
    );
    expect(checkMatchAchievements(pakalDraw), isEmpty);

    // Case-insensitive winner commander match
    final pakalWin = MatchRecord(
      playedAt: DateTime.utc(2026, 12, 1),
      winnerName: 'Jogador 1',
      winType: WinType.combat,
      playerCount: 4,
      participants: const [
        MatchParticipant(
          name: 'Jogador 1',
          commander: 'anim pakal, thousandth moon',
          isWinner: true,
          isSelf: true,
        ),
      ],
      updatedAt: DateTime.utc(2026, 12, 1),
    );
    expect(
      checkMatchAchievements(pakalWin).map((a) => a.id),
      equals(['pakal']),
    );

    // Linked deckCards commander zone match (even when participant commander text is blank)
    final deck = Deck(
      id: 7,
      name: 'Boros Tokens',
      createdAt: DateTime.utc(2026, 11, 1),
      updatedAt: DateTime.utc(2026, 11, 1),
    );
    final commanderCard = DeckCard(
      id: 1,
      deckId: 7,
      scryfallId: 'anim-pakal-id',
      name: 'Anim Pakal, Thousandth Moon',
      setCode: 'lci',
      collectorNumber: '223',
      zone: DeckZone.commander,
    );
    final mainboardCard = commanderCard.copyWith(zone: DeckZone.mainboard);

    final blankCmdrSelfWin = MatchRecord(
      deckId: 7,
      playedAt: DateTime.utc(2026, 12, 1),
      winnerName: 'Jogador 1',
      winType: WinType.combat,
      playerCount: 4,
      participants: const [
        MatchParticipant(
          name: 'Jogador 1',
          deckName: 'Boros Tokens',
          isWinner: true,
          isSelf: true,
        ),
        MatchParticipant(
          name: 'Jogador 2',
          commander: 'Krenko, Mob Boss',
          isWinner: false,
          isSelf: false,
        ),
      ],
      updatedAt: DateTime.utc(2026, 12, 1),
    );
    expect(
      checkMatchAchievements(
        blankCmdrSelfWin,
        deck: deck,
        deckCards: [commanderCard],
      ).map((a) => a.id),
      equals(['pakal']),
    );
    // Mainboard Anim Pakal is NOT commander -> does not unlock
    expect(
      checkMatchAchievements(
        blankCmdrSelfWin,
        deck: deck,
        deckCards: [mainboardCard],
      ),
      isEmpty,
    );

    // Losing with linked Anim Pakal deck when opponent wins does NOT unlock
    final selfLoss = MatchRecord(
      deckId: 7,
      playedAt: DateTime.utc(2026, 12, 1),
      winnerName: 'Jogador 2',
      winType: WinType.combo,
      playerCount: 4,
      participants: const [
        MatchParticipant(
          name: 'Jogador 1',
          deckName: 'Boros Tokens',
          isWinner: false,
          isSelf: true,
        ),
        MatchParticipant(
          name: 'Jogador 2',
          commander: 'Krenko, Mob Boss',
          isWinner: true,
          isSelf: false,
        ),
      ],
      updatedAt: DateTime.utc(2026, 12, 1),
    );
    expect(
      checkMatchAchievements(
        selfLoss,
        deck: deck,
        deckCards: [commanderCard],
      ),
      isEmpty,
    );

    // Persistence round-trip
    final t0 = DateTime.utc(2026, 12, 2, 1, 0, 0);
    expect(await store.unlockAchievement('pakal', unlockedAt: t0), isTrue);
    expect(await store.unlockAchievement('pakal'), isFalse);
    expect(await store.isUnlocked('pakal'), isTrue);
    final loaded = await store.loadUnlockedAchievements();
    expect(loaded['pakal'], t0);
  });

  test('room_state_patch validates and applies sound_event', () {
    final initial = {
      'player_count': 2,
      'starting_life': 40,
      'monarch_index': null,
      'players': [
        {'name': 'A', 'life': 40},
        {'name': 'B', 'life': 40},
      ],
    };

    final patched = applyRoomStatePatch(initial, {
      'sound_event': {'id': 'pakal', 'seq': 1733105111000, 'by': 'skity'},
    });
    expect(patched['sound_event'], {
      'id': 'pakal',
      'seq': 1733105111000,
      'by': 'skity',
    });

    expect(
      () => applyRoomStatePatch(initial, {
        'sound_event': {'id': '', 'seq': -1},
      }),
      throwsFormatException,
    );
  });

  testWidgets('AchievementAudio.playPakal never crashes in headless widget tests', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await AchievementAudio.playPakal();
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Saving a match with Anim Pakal unlocks PAKAL!!!, plays sound, and shows celebration dialog',
    (tester) async {
      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      addTearDown(() async => tester.runAsync(store.close));

      final playedAssets = <String>[];
      AchievementAudio.debugOnPlay = (asset) async {
        playedAssets.add(asset);
      };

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

      Future<void> flushRealAsync([int ms = 80]) async {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(Duration(milliseconds: ms)),
        );
        await tester.pumpAndSettle();
      }

      // Open Dice menu -> PAKAL is NOT visible yet while locked
      await tester.tap(find.byIcon(Icons.casino));
      await tester.pumpAndSettle();
      expect(find.text('PAKAL!!!'), findsNothing);

      // Open Save Match sheet
      await tester.tap(find.text('Salvar'));
      await flushRealAsync();

      await tester.enterText(
        find.widgetWithText(TextField, 'Comandante de Jogador 1 (opcional)'),
        'Anim Pakal, Thousandth Moon',
      );
      await tester.ensureVisible(find.text('Salvar partida'));
      await tester.tap(find.text('Salvar partida'));
      await flushRealAsync();

      expect(await tester.runAsync(() => store.isUnlocked('pakal')), isTrue);
      expect(playedAssets, hasLength(1));
      expect(playedAssets.single, isIn(AchievementAudio.pakalSoundAssets));
      expect(find.text('PAKAL!!!'), findsOneWidget);
      expect(
        find.text(
          'Você desbloqueou o botão PAKAL!!! no Contador de Vida multiplayer!',
        ),
        findsOneWidget,
      );
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is Image &&
              w.image is AssetImage &&
              (w.image as AssetImage).assetName ==
                  'assets/icons/achievements/pakal_medal.png',
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('Incrível!'));
      await tester.pumpAndSettle();

      // Now Dice menu displays the unlocked PAKAL!!! button
      await tester.tap(find.byIcon(Icons.casino));
      await tester.pumpAndSettle();
      expect(find.text('PAKAL!!!'), findsOneWidget);
      await tester.tap(find.text('PAKAL!!!'));
      await tester.pumpAndSettle();
      expect(playedAssets, hasLength(2));
      expect(playedAssets[0], isIn(AchievementAudio.pakalSoundAssets));
      expect(playedAssets[1], isIn(AchievementAudio.pakalSoundAssets));

      // Saving a second match with Anim Pakal does NOT re-trigger unlock celebration
      await tester.tap(find.byIcon(Icons.casino));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Salvar'));
      await flushRealAsync();
      await tester.enterText(
        find.widgetWithText(TextField, 'Comandante de Jogador 1 (opcional)'),
        'Anim Pakal, Thousandth Moon',
      );
      await tester.ensureVisible(find.text('Salvar partida'));
      await tester.tap(find.text('Salvar partida'));
      await flushRealAsync();

      expect(
        find.text(
          'Você desbloqueou o botão PAKAL!!! no Contador de Vida multiplayer!',
        ),
        findsNothing,
      );
      expect(playedAssets.length, 2);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ProfileScreen shows locked and unlocked PAKAL!!! medal and plays sound on tap',
    (tester) async {
      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      final api = ScryfallClient(cache: store);
      addTearDown(() async {
        api.close();
        await tester.runAsync(store.close);
      });

      final playedAssets = <String>[];
      AchievementAudio.debugOnPlay = (asset) async {
        playedAssets.add(asset);
      };

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      // 1. Locked state
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: ProfileScreen(store: store, api: api),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(find.text('Conquista Secreta'), 200);
      expect(find.text('Conquistas'), findsOneWidget);
      expect(find.text('0/16'), findsOneWidget);
      expect(find.text('Conquista Secreta'), findsOneWidget);
      expect(find.text('PAKAL!!!'), findsNothing);
      expect(find.text('Bloqueada'), findsWidgets);

      // 2. Unlocked state
      await tester.runAsync(
        () => store.unlockAchievement(
          'pakal',
          unlockedAt: DateTime.utc(2026, 12, 2),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          theme: AppTheme.dark,
          home: ProfileScreen(store: store, api: api),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(find.text('PAKAL!!!'), 200);
      expect(find.text('1/16'), findsOneWidget);
      expect(find.text('Desbloqueada · Toque para ouvir'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is Image &&
              w.image is AssetImage &&
              (w.image as AssetImage).assetName ==
                  'assets/icons/achievements/pakal_medal.png',
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('PAKAL!!!'));
      await tester.pumpAndSettle();
      expect(playedAssets, hasLength(1));
      expect(playedAssets.single, isIn(AchievementAudio.pakalSoundAssets));
      expect(find.text('Tocar som'), findsOneWidget);
      await tester.tap(find.text('Fechar'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Multiplayer CompanionView shows PAKAL!!! button only when unlocked, sends sound_event via PATCH, and plays remote SSE/polling sound events once per seq',
    (tester) async {
      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      addTearDown(() async => tester.runAsync(store.close));

      final playedAssets = <String>[];
      AchievementAudio.debugOnPlay = (asset) async {
        playedAssets.add(asset);
      };

      var version = 1;
      final patchCalls = <Map<String, dynamic>>[];
      StreamController<List<int>>? sseController;

      Map<String, dynamic> roomState = {
        'player_count': 4,
        'starting_life': 40,
        'monarch_index': null,
        // Pre-existing sound event on server before joining should NOT play on join
        'sound_event': {'id': 'pakal', 'seq': 1000, 'by': 'Jogador 2'},
        'players': [
          {'name': 'Jogador 1', 'life': 40, 'poison': 0},
          {'name': 'Jogador 2', 'life': 40, 'poison': 0},
          {'name': 'Jogador 3', 'life': 40, 'poison': 0},
          {'name': 'Jogador 4', 'life': 40, 'poison': 0},
        ],
      };

      final syncHttp = MockClient.streaming((req, bodyStream) async {
        final rawBody = await bodyStream.bytesToString();
        if (req.method == 'GET' && req.url.path == '/rooms/PKL123/events') {
          sseController = StreamController<List<int>>();
          sseController!.add(
            utf8.encode(
              'event: state\ndata: ${jsonEncode({'code': 'PKL123', 'version': version, 'state': roomState})}\n\n',
            ),
          );
          return http.StreamedResponse(
            sseController!.stream,
            200,
            headers: {'content-type': 'text/event-stream; charset=utf-8'},
          );
        }
        if (req.method == 'GET' && req.url.path == '/rooms/PKL123') {
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(
                jsonEncode({
                  'code': 'PKL123',
                  'version': version,
                  'state': roomState,
                }),
              ),
            ),
            200,
          );
        }
        if (req.method == 'PATCH' && req.url.path == '/rooms/PKL123') {
          final body = jsonDecode(rawBody) as Map<String, dynamic>;
          patchCalls.add(body);
          roomState = applyRoomStatePatch(roomState, body);
          version++;
          final snap = {
            'code': 'PKL123',
            'version': version,
            'state': roomState,
          };
          if (sseController != null && !sseController!.isClosed) {
            sseController!.add(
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

      // 1. Locked: button hidden, but remote sound_event still plays!
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: LifeCounterScreen(store: store, syncHttpClient: syncHttp),
        ),
      );
      await flushRealAsync();

      await tester.tap(find.byIcon(Icons.casino));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sala Ao Vivo'));
      await flushRealAsync();
      await tester.enterText(
        find.widgetWithText(TextField, 'Código da sala (para entrar)'),
        'PKL123',
      );
      await tester.tap(find.text('Entrar'));
      await flushRealAsync();

      expect(find.byKey(const ValueKey('companion_pakal_button')), findsNothing);
      expect(playedAssets, isEmpty); // Pre-existing seq 1000 did not play on join

      // Remote player sends new sound_event via SSE -> plays even when receiver hasn't unlocked
      version++;
      roomState = applyRoomStatePatch(roomState, {
        'sound_event': {'id': 'pakal', 'seq': 2000, 'by': 'Jogador 2'},
      });
      sseController!.add(
        utf8.encode(
          'event: state\ndata: ${jsonEncode({'code': 'PKL123', 'version': version, 'state': roomState})}\n\n',
        ),
      );
      await flushRealAsync(40);
      expect(playedAssets, hasLength(1));
      expect(playedAssets.single, isIn(AchievementAudio.pakalSoundAssets));

      // Unmount and unlock PAKAL, then mount a fresh LifeCounterScreen and join
      await sseController!.close();
      await tester.pumpWidget(const SizedBox());
      await flushRealAsync();

      await tester.runAsync(() => store.unlockAchievement('pakal'));
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          theme: AppTheme.dark,
          home: LifeCounterScreen(store: store, syncHttpClient: syncHttp),
        ),
      );
      await flushRealAsync();

      await tester.tap(find.byIcon(Icons.casino));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sala Ao Vivo'));
      await flushRealAsync();
      await tester.enterText(
        find.widgetWithText(TextField, 'Código da sala (para entrar)'),
        'PKL123',
      );
      await tester.tap(find.text('Entrar'));
      await flushRealAsync();

      // Dismiss join SnackBar
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();

      // Unlocked: round button visible in _PlayerQuadrant!
      final pakalBtn = find.byKey(const ValueKey('companion_pakal_button'));
      expect(pakalBtn, findsOneWidget);
      expect(find.text('PAKAL!!!'), findsOneWidget);

      // Tap button -> plays locally once (not duplicated by SSE echo) and sends PATCH sound_event
      await tester.tap(pakalBtn);
      await flushRealAsync(60);

      expect(playedAssets.length, 2); // 1 from earlier remote + 1 from local tap
      final soundPatches = patchCalls
          .where((p) => p.containsKey('sound_event'))
          .toList();
      expect(soundPatches.length, 1);
      final sentSound = soundPatches.single['sound_event'] as Map<String, dynamic>;
      expect(sentSound['id'], 'pakal');
      expect(sentSound['by'], 'Jogador 1');
      expect(sentSound['seq'], isA<int>());
      expect((sentSound['seq'] as int) > 2000, isTrue);

      // Remote player triggers another sound_event via SSE -> plays once
      final remoteSeq = (sentSound['seq'] as int) + 100;
      version++;
      roomState = applyRoomStatePatch(roomState, {
        'sound_event': {'id': 'pakal', 'seq': remoteSeq, 'by': 'Jogador 3'},
      });
      sseController!.add(
        utf8.encode(
          'event: state\ndata: ${jsonEncode({'code': 'PKL123', 'version': version, 'state': roomState})}\n\n',
        ),
      );
      await flushRealAsync(40);
      expect(playedAssets.length, 3);

      // Drop SSE -> 2s polling picks up next sound_event and plays once
      await sseController!.close();
      await flushRealAsync(40);

      version++;
      roomState = applyRoomStatePatch(roomState, {
        'sound_event': {'id': 'pakal', 'seq': remoteSeq + 200, 'by': 'Jogador 4'},
      });
      await tester.pump(const Duration(seconds: 2));
      await flushRealAsync();
      expect(playedAssets.length, 4);

      // Subsequent poll with same seq (after life change) does NOT replay sound
      version++;
      roomState = applyRoomStatePatch(roomState, {
        'player_index': 1,
        'player_patch': {'life_delta': -3},
      });
      await tester.pump(const Duration(seconds: 2));
      await flushRealAsync();
      expect(find.text('37'), findsOneWidget);
      expect(playedAssets.length, 4);

      if (sseController != null && !sseController!.isClosed) {
        await sseController!.close();
      }
      await tester.pumpWidget(const SizedBox());
      await flushRealAsync();
      expect(tester.takeException(), isNull);
    },
  );
}
