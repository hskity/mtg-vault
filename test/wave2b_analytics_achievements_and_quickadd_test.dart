import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mtg_vault/core/app_theme.dart';
import 'package:mtg_vault/data/api_cache.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/data/trade_client.dart';
import 'package:mtg_vault/domain/achievements.dart';
import 'package:mtg_vault/domain/card_print.dart';
import 'package:mtg_vault/domain/collection_card.dart';
import 'package:mtg_vault/domain/deck.dart';
import 'package:mtg_vault/domain/match_record.dart';
import 'package:mtg_vault/domain/named_collection.dart';
import 'package:mtg_vault/domain/scan_draft.dart';
import 'package:mtg_vault/domain/trade_models.dart';
import 'package:mtg_vault/features/decks/deck_builder_screen.dart';
import 'package:mtg_vault/features/home/profile_screen.dart';
import 'package:mtg_vault/features/life_counter/room_state_patch.dart';
import 'package:mtg_vault/features/matches/match_history_screen.dart';
import 'package:mtg_vault/features/scanner/session_review_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'recognition_test.dart' show FakeApi, fixture;

Future<void> _settleRealAsync(WidgetTester tester, {int ms = 60}) async {
  await tester.pump();
  for (var i = 0; i < 60; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(Duration(milliseconds: i == 0 ? ms : 25)),
    );
    await tester.pump(const Duration(milliseconds: 50));
    if (find.byType(LinearProgressIndicator).evaluate().isEmpty &&
        find.byType(CircularProgressIndicator).evaluate().isEmpty) {
      break;
    }
  }
  await tester.pumpAndSettle();
}

http.Response _jsonResponse(Object payload, [int statusCode = 200]) =>
    http.Response.bytes(
      utf8.encode(jsonEncode(payload)),
      statusCode,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

class _DelayedDraftStore implements CollectionStore {
  final Completer<void> saveGate = Completer<void>();
  int writes = 0;

  @override
  Future<void> saveScanDraft(ScanDraft d) async {
    writes++;
    await saveGate.future;
  }

  @override
  Future<List<NamedCollection>> collections() async => const [
    NamedCollection(1, 'Minha coleção'),
  ];

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('Wave 2B', () {
    test('16 conquistas, checkMatchAchievements e syncProgressAchievements', () async {
      final store = await CollectionStore.open(
        databasePath: inMemoryDatabasePath,
      );
      addTearDown(store.close);

      expect(AchievementCatalog.all.length, 16);
      expect(AchievementCatalog.pakal.secret, isTrue);

      // Conquistas de partida (self wins)
      final cmdDamageMatch = MatchRecord(
        playedAt: DateTime.utc(2026, 12, 10),
        durationSeconds: 900, // 15 min -> blitz_win
        winnerName: 'Você',
        winType: WinType.commanderDamage,
        playerCount: 4,
        participants: const [
          MatchParticipant(
            name: 'Você',
            commander: 'Slicer, Hired Muscle',
            isWinner: true,
            isSelf: true,
          ),
          MatchParticipant(name: 'Pod 2', isWinner: false, isSelf: false),
        ],
        updatedAt: DateTime.utc(2026, 12, 10),
      );
      expect(
        checkMatchAchievements(cmdDamageMatch).map((a) => a.id).toSet(),
        equals({'commander_lethal', 'blitz_win'}),
      );

      final comboMarathonMatch = MatchRecord(
        playedAt: DateTime.utc(2026, 12, 11),
        durationSeconds: 5600, // > 90 min -> marathon_pod
        winnerName: 'Você',
        winType: WinType.combo,
        playerCount: 4,
        participants: const [
          MatchParticipant(
            name: 'Você',
            commander: 'Kinnan, Bonder Prodigy',
            isWinner: true,
            isSelf: true,
          ),
        ],
        updatedAt: DateTime.utc(2026, 12, 11),
      );
      expect(
        checkMatchAchievements(comboMarathonMatch).map((a) => a.id).toSet(),
        equals({'combo_architect', 'marathon_pod'}),
      );

      // Oponente vencendo por combo não dá combo_architect para self
      final opponentComboWin = comboMarathonMatch.copyWith(
        durationSeconds: 1000,
        winnerName: 'Oponente',
        participants: const [
          MatchParticipant(name: 'Você', isWinner: false, isSelf: true),
          MatchParticipant(name: 'Oponente', isWinner: true, isSelf: false),
        ],
      );
      expect(checkMatchAchievements(opponentComboWin), isEmpty);

      // Progresso cumulativo: collector_100, foil_hunter, binder_published
      await store.add(
        CollectionCard(
          collectionId: 1,
          scryfallId: 'sol-ring-foil',
          name: 'Sol Ring',
          setName: 'Commander Masters',
          setCode: 'cmm',
          collectorNumber: '410',
          language: 'en',
          finish: CardFinish.foil,
          quantity: 100,
          dateAdded: DateTime.utc(2026, 12, 1),
        ),
      );

      final binder = TradeBinder(
        have: const [
          TradeItem(
            id: 'h1',
            name: 'Sol Ring',
            setCode: 'cmm',
            collectorNumber: '410',
            quantity: 1,
          ),
        ],
      );
      await store.writeCache(
        TradeClient.localBinderCacheKey,
        CacheEntry(jsonEncode(binder.toJson()), DateTime.utc(2099)),
      );

      final unlocked = await syncProgressAchievements(store);
      final unlockedIds = unlocked.map((a) => a.id).toSet();
      expect(
        unlockedIds,
        containsAll(['collector_100', 'foil_hunter', 'binder_published']),
      );
      expect(await store.isUnlocked('pakal'), isFalse);
      expect(await store.isUnlocked('collector_1000'), isFalse);

      // Segunda chamada é idempotente
      expect(await syncProgressAchievements(store), isEmpty);
    });

    testWidgets(
      'ProfileScreen sincroniza conquistas automaticamente mantendo PAKAL secreta',
      (tester) async {
        final store = (await tester.runAsync(
          () => CollectionStore.open(databasePath: inMemoryDatabasePath),
        ))!;
        final api = ScryfallClient(
          cache: store,
          client: MockClient((_) async => _jsonResponse({}, 404)),
        );
        addTearDown(() async {
          api.close();
          await tester.runAsync(store.close);
        });

        await tester.runAsync(() async {
          await store.add(
            CollectionCard(
              collectionId: 1,
              scryfallId: 'arcane-foil',
              name: 'Arcane Signet',
              setName: 'CMM',
              setCode: 'cmm',
              collectorNumber: '367',
              language: 'en',
              finish: CardFinish.foil,
              quantity: 105,
              dateAdded: DateTime.utc(2026, 12, 1),
            ),
          );
        });

        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: ProfileScreen(store: store, api: api),
          ),
        );
        await _settleRealAsync(tester);

        await tester.scrollUntilVisible(find.text('Conquistas'), 250);
        expect(find.text('2/16'), findsOneWidget);
        expect(find.text('Conquista Secreta'), findsOneWidget);
        expect(find.text('PAKAL!!!'), findsNothing);
        await tester.scrollUntilVisible(find.text('Primeira Centena'), 250);
        expect(find.text('Primeira Centena'), findsOneWidget);
        await tester.scrollUntilVisible(find.text('Caçador de Brilho'), 250);
        expect(find.text('Caçador de Brilho'), findsOneWidget);
      },
    );

    testWidgets(
      'MatchHistoryScreen alterna para Playgroup Analytics com winrates e tipos de vitória',
      (tester) async {
        final store = (await tester.runAsync(
          () => CollectionStore.open(databasePath: inMemoryDatabasePath),
        ))!;
        addTearDown(store.close);

        await tester.runAsync(() async {
          await store.saveMatch(
            MatchRecord(
              playedAt: DateTime.utc(2026, 12, 10),
              durationSeconds: 1800, // 30 min
              winnerName: 'Você',
              winType: WinType.commanderDamage,
              playerCount: 4,
              participants: const [
                MatchParticipant(
                  name: 'Você',
                  commander: 'Anim Pakal',
                  deckName: 'Boros Tokens',
                  isWinner: true,
                  isSelf: true,
                ),
                MatchParticipant(
                  name: 'P2',
                  commander: 'Atraxa',
                  deckName: 'Atraxa Control',
                  isWinner: false,
                  isSelf: false,
                ),
              ],
              updatedAt: DateTime.utc(2026, 12, 10),
            ),
          );
          await store.saveMatch(
            MatchRecord(
              playedAt: DateTime.utc(2026, 12, 12),
              durationSeconds: 3600, // 60 min
              winnerName: 'P2',
              winType: WinType.combo,
              playerCount: 4,
              participants: const [
                MatchParticipant(
                  name: 'Você',
                  commander: 'Anim Pakal',
                  deckName: 'Boros Tokens',
                  isWinner: false,
                  isSelf: true,
                ),
                MatchParticipant(
                  name: 'P2',
                  commander: 'Atraxa',
                  deckName: 'Atraxa Control',
                  isWinner: true,
                  isSelf: false,
                ),
              ],
              updatedAt: DateTime.utc(2026, 12, 12),
            ),
          );
        });

        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: MatchHistoryScreen(store: store),
          ),
        );
        await _settleRealAsync(tester);

        final toggle = find.byKey(const Key('match-history-mode-toggle'));
        expect(toggle, findsOneWidget);
        expect(
          find.byKey(const Key('match-history-analytics-view')),
          findsNothing,
        );

        await tester.tap(find.text('Estatísticas'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('match-history-analytics-view')),
          findsOneWidget,
        );
        expect(find.text('Resumo Geral'), findsOneWidget);
        expect(find.text('50%'), findsOneWidget); // Winrate geral 1/2
        expect(find.text('45 min'), findsOneWidget); // Média (30+60)/2
        expect(find.text('Winrate por Deck'), findsOneWidget);
        expect(find.text('Boros Tokens'), findsOneWidget);
        expect(find.text('Atraxa Control'), findsOneWidget);
        expect(find.text('Winrate por Comandante na Mesa'), findsOneWidget);
        expect(find.text('Anim Pakal'), findsOneWidget);
        expect(find.text('Atraxa'), findsOneWidget);
        expect(find.text('1 / 2 · 50%'), findsNWidgets(4));
        expect(find.text('Dano de Comandante'), findsOneWidget);
        expect(find.text('Combo'), findsOneWidget);
      },
    );

    test('room_state_patch sincroniza deck_name por assento', () {
      final initial = {
        'player_count': 2,
        'starting_life': 40,
        'players': [
          {'name': 'A', 'life': 40},
          {'name': 'B', 'life': 40},
        ],
      };
      final patched = applyRoomStatePatch(initial, {
        'player_index': 1,
        'player_patch': {'deck_name': 'Kinnan Big Mana'},
      });
      final players = patched['players'] as List;
      expect((players[1] as Map)['deck_name'], 'Kinnan Big Mana');
    });

    testWidgets(
      'DeckBuilderScreen: Quick Add contínuo (+1 sem fechar) e alternância para Grade Visual',
      (tester) async {
        final store = (await tester.runAsync(
          () => CollectionStore.open(databasePath: inMemoryDatabasePath),
        ))!;
        late final Deck deck;
        await tester.runAsync(() async {
          deck = await store.createDeck(
            name: 'Quick Test Deck',
            format: DeckFormat.commander,
          );
        });

        const solRingId = '11111111-1111-1111-1111-111111111111';
        final mockHttp = MockClient((req) async {
          if (req.url.host == 'api.scryfall.com' &&
              req.url.path == '/cards/search') {
            return _jsonResponse({
              'object': 'list',
              'has_more': false,
              'data': [
                {
                  'id': solRingId,
                  'oracle_id': '00000000-0000-0000-0000-000000000001',
                  'name': 'Sol Ring',
                  'set': 'cmm',
                  'set_name': 'Commander Masters',
                  'collector_number': '410',
                  'lang': 'en',
                  'type_line': 'Artifact',
                  'oracle_text': '{T}: Add {C}{C}.',
                  'mana_cost': '{1}',
                  'cmc': 1.0,
                  'games': ['paper'],
                  'finishes': ['nonfoil'],
                  'prices': {'usd': '1.50'},
                },
              ],
            });
          }
          return _jsonResponse({}, 404);
        });
        final api = ScryfallClient(cache: store, client: mockHttp);
        addTearDown(() async {
          api.close();
          await tester.runAsync(store.close);
        });

        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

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
        await _settleRealAsync(tester);

        await tester.tap(find.byKey(const Key('deck-quick-add-button')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('deck-quick-add-sheet')), findsOneWidget);

        await tester.enterText(
          find.descendant(
            of: find.byKey(const Key('deck-quick-add-sheet')),
            matching: find.byType(TextField),
          ),
          'Sol Ring',
        );
        await tester.tap(
          find.descendant(
            of: find.byKey(const Key('deck-quick-add-sheet')),
            matching: find.widgetWithText(FilledButton, 'Buscar'),
          ),
        );
        await _settleRealAsync(tester);

        final plusBtn = find.byKey(const Key('quick-add-plus-$solRingId'));
        expect(plusBtn, findsOneWidget);
        expect(find.text('0× no deck'), findsOneWidget);

        await tester.tap(plusBtn);
        await _settleRealAsync(tester);
        expect(find.byKey(const Key('deck-quick-add-sheet')), findsOneWidget);
        expect(find.text('1× no deck'), findsOneWidget);

        await tester.tap(plusBtn);
        await _settleRealAsync(tester);
        expect(find.byKey(const Key('deck-quick-add-sheet')), findsOneWidget);
        expect(find.text('2× no deck'), findsOneWidget);

        // Fecha o sheet e alterna para Grade Visual
        await tester.tap(
          find.descendant(
            of: find.byKey(const Key('deck-quick-add-sheet')),
            matching: find.byIcon(Icons.close),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Sol Ring'), findsOneWidget);
        expect(find.text('2×'), findsOneWidget);

        await tester.tap(find.byKey(const Key('deck-view-mode-toggle')));
        await tester.pumpAndSettle();

        expect(find.byType(SliverGrid), findsOneWidget);
        expect(find.text('Sol Ring'), findsOneWidget);
        expect(find.text('2×'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'SessionReviewScreen: edição otimista sem LinearProgressIndicator global e botão Resolver próxima',
      (tester) async {
        final store = _DelayedDraftStore();
        final api = FakeApi();
        addTearDown(api.close);

        final foilOnly = CardPrint({
          ...fixture('foil-bolt', 'm11').raw,
          'finishes': ['nonfoil', 'foil'],
        });
        final pendingInferred = ScanDraft(
          id: 'd-pending',
          candidates: [fixture('c1', 'm11'), fixture('c2', 'clb')],
          selected: fixture('c1', 'm11'),
          inferred: true,
          date: DateTime.utc(2026),
          identity: ['bolt'],
        );
        final readyDraft = ScanDraft(
          id: 'd-ready',
          candidates: [foilOnly],
          selected: foilOnly,
          date: DateTime.utc(2026),
          identity: ['bolt'],
        );

        tester.view.physicalSize = const Size(900, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: SessionReviewScreen(
              store: store,
              api: api,
              drafts: [pendingInferred, readyDraft],
            ),
          ),
        );
        await tester.pumpAndSettle();

        final nextPendingBtn = find.byKey(
          const Key('session-review-next-pending'),
        );
        expect(nextPendingBtn, findsOneWidget);

        // Dispara edição de acabamento no segundo item com saveScanDraft pendente
        final foilToggle = find.byKey(
          const Key('review-finish-toggle-d-ready'),
        );
        await tester.scrollUntilVisible(foilToggle, 200);
        await tester.tap(
          find.descendant(
            of: foilToggle,
            matching: find.text('Foil'),
          ),
        );
        await tester.pump();

        // Mudança imediata e sem LinearProgressIndicator global bloqueando a tela
        expect(readyDraft.foil, isTrue);
        expect(store.writes, 1);
        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(
          tester.widget<FilledButton>(nextPendingBtn).onPressed,
          isNotNull,
        );

        store.saveGate.complete();
        await tester.pumpAndSettle();

        // Aciona Resolver próxima -> abre a escolha da primeira pendência (d-pending)
        await tester.tap(nextPendingBtn);
        await tester.pumpAndSettle();

        expect(find.text('Escolher edição'), findsOneWidget);
        await tester.tap(find.text('Selecionar').first);
        await tester.pumpAndSettle();

        expect(pendingInferred.inferred, isFalse);
        expect(pendingInferred.ready, isTrue);
        expect(find.byKey(const Key('session-review-next-pending')), findsNothing);
      },
    );
  });
}
