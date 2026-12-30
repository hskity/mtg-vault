import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mtg_vault/core/app_theme.dart';
import 'package:mtg_vault/data/api_cache.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/data/sync_client.dart';
import 'package:mtg_vault/domain/achievements.dart';
import 'package:mtg_vault/domain/deck.dart';
import 'package:mtg_vault/domain/match_record.dart';
import 'package:mtg_vault/features/decks/decks_screen.dart';
import 'package:mtg_vault/features/home/profile_screen.dart';
import 'package:mtg_vault/features/matches/match_history_screen.dart';
import 'package:mtg_vault/features/sync/sync_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<CollectionStore> _openIsolatedStore() async {
  final dir = await Directory.systemTemp.createTemp('mtg_sync_test_');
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
    dir = await Directory.systemTemp.createTemp('mtg_sync_widget_test_');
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
  String serverUrl = 'http://127.0.0.1:8090',
  String username = 'skity',
  String token = 'tok-123',
  bool mustChangePassword = false,
}) {
  return store.writeCache(
    SyncClient.sessionCacheKey,
    CacheEntry(
      jsonEncode({
        'server_url': serverUrl,
        'username': username,
        'token': token,
        'must_change_password': mustChangePassword,
      }),
      DateTime.utc(2099),
    ),
  );
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() predicate, {
  int maxSteps = 120,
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

  group('Deck & Match Deletion Tombstones, Notes Merge, and Achievements Sync', () {
    test(
      'deleteDeck records tombstone and importDecksSnapshot prevents resurrection',
      () async {
        final storeA = await _openIsolatedStore();
        final storeB = await _openIsolatedStore();

        final deck = await storeA.createDeck(name: 'Atraxa Superfriends');
        await storeA.addCardToDeck(
          DeckCard(
            deckId: deck.id!,
            scryfallId: 'sol-ring',
            name: 'Sol Ring',
            setCode: 'cmm',
            collectorNumber: '410',
          ),
        );

        // Sync A -> B
        final initialSnap = await storeA.exportDecksSnapshot();
        expect((initialSnap['deleted_decks'] as Map), isEmpty);
        expect(await storeB.importDecksSnapshot(initialSnap), 1);
        expect((await storeB.decks()).map((d) => d.name), [
          'Atraxa Superfriends',
        ]);

        // A deletes the deck -> tombstone recorded
        await storeA.deleteDeck(deck.id!);
        expect(await storeA.decks(), isEmpty);

        final tombstoneEntry = await storeA.readCache(
          'mtg-local:deleted_decks',
        );
        expect(tombstoneEntry, isNotNull);
        final tombstones = (jsonDecode(tombstoneEntry!.body) as Map)
            .cast<String, dynamic>();
        expect(tombstones['atraxa superfriends'], isA<int>());
        final deletedAt = tombstones['atraxa superfriends'] as int;
        expect(
          deletedAt,
          greaterThan(deck.updatedAt.toUtc().millisecondsSinceEpoch),
        );

        // Even if B still exports the old deck, A refuses to re-create it
        final staleSnapFromB = await storeB.exportDecksSnapshot();
        expect(await storeA.importDecksSnapshot(staleSnapFromB), 0);
        expect(await storeA.decks(), isEmpty);

        // Exporting from A includes deleted_decks; importing into B deletes B's local deck
        final snapWithTombstone = await storeA.exportDecksSnapshot();
        expect(
          (snapWithTombstone['deleted_decks'] as Map)['atraxa superfriends'],
          deletedAt,
        );
        await storeB.importDecksSnapshot(snapWithTombstone);
        expect(await storeB.decks(), isEmpty);

        // A newer remote edit (updated_at > deleted_at) is NOT deleted and recreates cleanly
        final newerDeckSnap = {
          'version': 1,
          'decks': [
            {
              'name': 'Atraxa Superfriends',
              'format': 'commander',
              'description': 'Recriado depois',
              'tags': <String>[],
              'custom_categories': <String>[],
              'created_at': deletedAt + 100,
              'updated_at': deletedAt + 200,
              'cards': <Object>[],
            },
          ],
        };
        expect(await storeA.importDecksSnapshot(newerDeckSnap), 1);
        final recreated = await storeA.decks();
        expect(recreated, hasLength(1));
        expect(recreated.single.description, 'Recriado depois');
      },
    );

    test(
      'importDecksSnapshot preserves local deck when local.updatedAt >= remote deleted_at',
      () async {
        final store = await _openIsolatedStore();

        final deck = await store.createDeck(name: 'Goblins');
        final localUpdated = deck.updatedAt.toUtc().millisecondsSinceEpoch;

        await store.importDecksSnapshot({
          'version': 1,
          'decks': const <Object>[],
          'deleted_decks': {'goblins': localUpdated - 500},
        });
        expect(await store.decks(), hasLength(1));

        await store.importDecksSnapshot({
          'version': 1,
          'decks': const <Object>[],
          'deleted_decks': {'goblins': localUpdated + 500},
        });
        expect(await store.decks(), isEmpty);
      },
    );

    test(
      'match tombstones, personal notes merge, and achievements union earliest timestamp',
      () async {
        final storeA = await _openIsolatedStore();
        final storeB = await _openIsolatedStore();

        final playedAt1 = DateTime.utc(2026, 12, 1, 18, 0);
        final playedAt2 = DateTime.utc(2026, 12, 2, 18, 0);

        final m1 = await storeA.saveMatch(
          MatchRecord(
            playedAt: playedAt1,
            durationSeconds: 1800,
            winnerName: 'skity',
            winType: WinType.combat,
            playerCount: 4,
            participants: const [
              MatchParticipant(
                name: 'skity',
                commander: 'Anim Pakal, Thousandth Moon',
                isWinner: true,
                isSelf: true,
              ),
            ],
            notes: 'Nota inicial',
            updatedAt: playedAt1,
          ),
        );
        final m2 = await storeA.saveMatch(
          MatchRecord(
            playedAt: playedAt2,
            durationSeconds: 1200,
            winnerName: 'Alice',
            winType: WinType.combo,
            playerCount: 4,
            participants: const [
              MatchParticipant(name: 'Alice', isWinner: true),
            ],
            notes: 'Partida 2',
            updatedAt: playedAt2,
          ),
        );

        // Unlock pakal on A at tLater and on B at tEarlier
        final tEarlier = DateTime.utc(2026, 12, 1, 19, 0);
        final tLater = DateTime.utc(2026, 12, 3, 19, 0);
        await storeA.unlockAchievement('pakal', unlockedAt: tLater);
        await storeB.unlockAchievement('pakal', unlockedAt: tEarlier);
        await storeB.unlockAchievement('custom_badge', unlockedAt: tLater);

        // Sync A -> B
        final snapA1 = await storeA.exportHistorySnapshot();
        expect(await storeB.importHistorySnapshot(snapA1), 2);
        expect(await storeB.matches(), hasLength(2));

        // Achievement merge on B kept earliest timestamp for 'pakal'
        final achB = await storeB.loadUnlockedAchievements();
        expect(achB['pakal'], tEarlier);
        expect(achB['custom_badge'], tLater);

        // B edits notes on m1 -> syncs back to A
        final bMatches = await storeB.matches();
        final bM1 = bMatches.firstWhere((m) => m.playedAt == playedAt1);
        await storeB.updateMatchNotes(bM1.id!, 'Anotação editada no B');

        // A deletes m2 -> tombstone recorded
        await storeA.deleteMatch(m2.id!);
        final delMatchEntry = await storeA.readCache(
          'mtg-local:deleted_matches',
        );
        expect(delMatchEntry, isNotNull);
        final delMap = (jsonDecode(delMatchEntry!.body) as Map)
            .cast<String, dynamic>();
        expect(
          delMap[playedAt2.millisecondsSinceEpoch.toString()],
          greaterThan(m2.updatedAt.toUtc().millisecondsSinceEpoch),
        );

        // Sync B -> A: A updates m1 notes AND skips resurrecting m2 AND keeps earliest pakal + custom_badge
        final snapB2 = await storeB.exportHistorySnapshot();
        expect(await storeA.importHistorySnapshot(snapB2), 1);
        final aMatchesAfter = await storeA.matches();
        expect(aMatchesAfter, hasLength(1));
        expect(aMatchesAfter.single.id, m1.id);
        expect(aMatchesAfter.single.notes, 'Anotação editada no B');

        final achA = await storeA.loadUnlockedAchievements();
        expect(achA['pakal'], tEarlier);
        expect(achA['custom_badge'], tLater);

        // Sync A -> B: B deletes m2 via tombstone and keeps m1 with updated notes
        final snapA2 = await storeA.exportHistorySnapshot();
        await storeB.importHistorySnapshot(snapA2);
        final bMatchesAfter = await storeB.matches();
        expect(bMatchesAfter, hasLength(1));
        expect(bMatchesAfter.single.notes, 'Anotação editada no B');
      },
    );
  });

  group('SyncClient.tryAutoSync', () {
    test(
      'returns null without session, with mustChangePassword, or on server error',
      () async {
        final store = await _openIsolatedStore();

        var httpCalls = 0;
        final client = SyncClient(
          store: store,
          client: MockClient((req) async {
            httpCalls += 1;
            return http.Response(jsonEncode({'error': 'fail'}), 500);
          }),
        );

        // 1. No session -> returns null with 0 HTTP calls
        expect(await client.tryAutoSync(), isNull);
        expect(httpCalls, 0);

        // 2. mustChangePassword == true -> returns null with 0 HTTP calls
        await _writeSession(store, mustChangePassword: true);
        expect(await client.tryAutoSync(), isNull);
        expect(httpCalls, 0);

        // 3. Valid session but server 500 -> non-throwing, returns null
        await _writeSession(store, mustChangePassword: false);
        expect(await client.tryAutoSync(), isNull);
        expect(httpCalls, 1);
      },
    );

    test(
      'pulls then pushes, syncs achievements/notes/tombstones, and serializes concurrent calls',
      () async {
        final store = await _openIsolatedStore();
        await _writeSession(store);
        await store.createDeck(name: 'Deck Local');

        var activePullCount = 0;
        var maxConcurrentPulls = 0;
        final callLog = <String>[];

        Map<String, dynamic> serverDecks = {
          'version': 1,
          'decks': [
            {
              'name': 'Deck Remoto',
              'format': 'commander',
              'description': '',
              'tags': <String>[],
              'custom_categories': <String>[],
              'created_at': 1000,
              'updated_at': 2000,
              'cards': <Object>[],
            },
          ],
          'deleted_decks': <String, int>{},
        };
        Map<String, dynamic> serverHistory = {
          'version': 1,
          'revisions': <Object>[],
          'matches': <Object>[],
          'deleted_matches': <String, int>{},
          'achievements': {'pakal': 1733100000000},
        };
        Map<String, dynamic> serverCollection = {
          'version': 1,
          'collections': [
            {'name': 'Minha coleção'},
          ],
          'cards': <Object>[],
        };

        final clientA = SyncClient(
          store: store,
          client: MockClient((req) async {
            callLog.add('${req.method} ${req.url.path}');
            if (req.method == 'GET' && req.url.path == '/sync/decks') {
              activePullCount += 1;
              if (activePullCount > maxConcurrentPulls) {
                maxConcurrentPulls = activePullCount;
              }
              await Future<void>.delayed(const Duration(milliseconds: 25));
              activePullCount -= 1;
              return http.Response(jsonEncode(serverDecks), 200);
            }
            if (req.method == 'GET' && req.url.path == '/sync/history') {
              return http.Response(jsonEncode(serverHistory), 200);
            }
            if (req.method == 'GET' && req.url.path == '/sync/collection') {
              return http.Response(jsonEncode(serverCollection), 200);
            }
            if (req.method == 'PUT' && req.url.path == '/sync/decks') {
              serverDecks = jsonDecode(req.body) as Map<String, dynamic>;
              return http.Response(jsonEncode({'ok': true}), 200);
            }
            if (req.method == 'PUT' && req.url.path == '/sync/history') {
              serverHistory = jsonDecode(req.body) as Map<String, dynamic>;
              return http.Response(jsonEncode({'ok': true}), 200);
            }
            if (req.method == 'PUT' && req.url.path == '/sync/collection') {
              serverCollection = jsonDecode(req.body) as Map<String, dynamic>;
              return http.Response(jsonEncode({'ok': true}), 200);
            }
            return http.Response('{}', 404);
          }),
        );
        final clientB = SyncClient(
          store: store,
          client: MockClient((_) async => http.Response('{}', 500)),
        );

        // Simultaneous non-forced calls coalesce onto single run and never overlap
        final results = await Future.wait([
          clientA.tryAutoSync(),
          clientB.tryAutoSync(),
        ]);
        expect(maxConcurrentPulls, 1);
        expect(results[0], isNotNull);
        expect(results[1], isNotNull);
        expect(results[0]!.decks, 2);

        // Verify pull happened before push
        expect(
          callLog.indexOf('GET /sync/decks'),
          lessThan(callLog.indexOf('PUT /sync/decks')),
        );

        // Local received remote deck & pakal achievement; server received Deck Local
        expect(
          (await store.decks()).map((d) => d.name).toSet(),
          {'Deck Local', 'Deck Remoto'},
        );
        expect(await store.isUnlocked('pakal'), isTrue);
        expect(
          (serverDecks['decks'] as List).map((d) => (d as Map)['name']).toSet(),
          {'Deck Local', 'Deck Remoto'},
        );

        // Cooldown prevents unnecessary sync unless force=true
        callLog.clear();
        expect(
          await clientA.tryAutoSync(cooldown: const Duration(minutes: 5)),
          isNull,
        );
        expect(callLog, isEmpty);

        expect(
          await clientA.tryAutoSync(
            force: true,
            cooldown: const Duration(minutes: 5),
          ),
          isNotNull,
        );
        expect(callLog, isNotEmpty);
      },
    );
  });

  group('UI Auto-Sync Triggers', () {
    testWidgets('SyncScreen triggers auto-sync on sign-in', (tester) async {
      final store = await _openWidgetIsolatedStore(tester);

      var syncedAfterLogin = false;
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
        if (req.method == 'POST' && req.url.path == '/auth/login') {
          return http.Response(
            jsonEncode({
              'username': 'skity',
              'token': 'tok-login',
              'must_change_password': false,
            }),
            200,
          );
        }
        if (req.method == 'GET' && req.url.path == '/sync/decks') {
          return http.Response(
            jsonEncode({
              'version': 1,
              'decks': [
                {
                  'name': 'Deck Da Nuvem',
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
              'cards': [],
            }),
            200,
          );
        }
        if (req.method == 'PUT' && req.url.path == '/sync/collection') {
          syncedAfterLogin = true;
          return http.Response(jsonEncode({'ok': true}), 200);
        }
        if (req.method == 'PUT' && req.url.path.startsWith('/sync/')) {
          return http.Response(jsonEncode({'ok': true}), 200);
        }
        return http.Response('{}', 404);
      });

      final client = SyncClient(store: store, client: mockHttp);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: SyncScreen(store: store, syncClient: client),
        ),
      );
      await _pumpUntil(
        tester,
        () => find.text('Entrar na sua conta').evaluate().isNotEmpty,
      );

      await tester.enterText(
        find.widgetWithText(TextField, 'Usuário'),
        'skity',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Senha'),
        'senha123',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Entrar'));
      await _pumpUntil(tester, () => syncedAfterLogin);

      expect(find.text('Conectado como skity'), findsOneWidget);
      expect(syncedAfterLogin, isTrue);
      final decks = (await tester.runAsync(store.decks))!;
      expect(decks.any((d) => d.name == 'Deck Da Nuvem'), isTrue);
    });

    testWidgets(
      'DecksScreen auto-syncs on open, refreshes silently, and syncs on create & delete',
      (tester) async {
        final store = await _openWidgetIsolatedStore(tester);
        final api = ScryfallClient(cache: store);
        addTearDown(api.close);

        await tester.runAsync(() => _writeSession(store));

        Map<String, dynamic> serverDecks = {
          'version': 1,
          'decks': [
            {
              'name': 'Deck Remoto Inicial',
              'format': 'commander',
              'description': '',
              'tags': <String>[],
              'custom_categories': <String>[],
              'created_at': 1000,
              'updated_at': 2000,
              'cards': <Object>[],
            },
          ],
          'deleted_decks': <String, int>{},
        };
        var putDeckCalls = 0;

        final mockHttp = MockClient((req) async {
          if (req.method == 'GET' && req.url.path == '/sync/decks') {
            return http.Response(jsonEncode(serverDecks), 200);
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
                'cards': [],
              }),
              200,
            );
          }
          if (req.method == 'PUT' && req.url.path == '/sync/decks') {
            putDeckCalls += 1;
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            final incomingDecks = body['decks'] as List? ?? const [];
            if (incomingDecks.isNotEmpty) {
              serverDecks = body;
            } else {
              serverDecks = {
                ...serverDecks,
                'deleted_decks': body['deleted_decks'] ?? const {},
              };
            }
            return http.Response(jsonEncode({'ok': true}), 200);
          }
          if (req.method == 'PUT' && req.url.path.startsWith('/sync/')) {
            return http.Response(jsonEncode({'ok': true}), 200);
          }
          return http.Response('{}', 404);
        });

        final syncClient = SyncClient(store: store, client: mockHttp);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: DecksScreen(
              store: store,
              api: api,
              syncClient: syncClient,
            ),
          ),
        );
        await _pumpUntil(
          tester,
          () => find.byTooltip('Sincronizado').evaluate().isNotEmpty,
        );

        // Remote deck arrived silently on open
        expect(find.text('Deck Remoto Inicial'), findsOneWidget);
        expect(find.byTooltip('Sincronizado'), findsOneWidget);
        expect(putDeckCalls, 1);

        // Create a new deck -> triggers auto-sync push
        await tester.tap(find.text('Novo deck'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextField, 'Nome do deck'),
          'Deck Criado Local',
        );
        await tester.tap(find.text('Criar'));
        await _pumpUntil(
          tester,
          () =>
              find.text('Deck Criado Local').evaluate().isNotEmpty &&
              (serverDecks['decks'] as List).any(
                (d) => (d as Map)['name'] == 'Deck Criado Local',
              ),
        );

        // Pop DeckBuilderScreen back to DecksScreen
        await tester.pageBack();
        await _pumpUntil(
          tester,
          () => find.text('Deck Criado Local').evaluate().isNotEmpty,
        );

        expect(find.text('Deck Criado Local'), findsOneWidget);
        expect(
          (serverDecks['decks'] as List).any(
            (d) => (d as Map)['name'] == 'Deck Criado Local',
          ),
          isTrue,
        );

        // Delete Deck Remoto Inicial -> triggers auto-sync push with tombstone
        final deleteButtons = find.byTooltip('Excluir deck');
        expect(deleteButtons, findsNWidgets(2));
        await tester.tap(deleteButtons.last);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Excluir'));
        await _pumpUntil(
          tester,
          () =>
              find.text('Deck Remoto Inicial').evaluate().isEmpty &&
              (serverDecks['deleted_decks'] as Map).containsKey(
                'deck remoto inicial',
              ),
        );

        expect(find.text('Deck Remoto Inicial'), findsNothing);
        expect(
          (serverDecks['deleted_decks'] as Map).containsKey(
            'deck remoto inicial',
          ),
          isTrue,
        );
      },
    );

    testWidgets(
      'MatchHistoryScreen auto-syncs on open and syncs notes edits & match deletion',
      (tester) async {
        final store = await _openWidgetIsolatedStore(tester);

        final playedAt = DateTime.utc(2026, 12, 1, 20, 0);
        await tester.runAsync(() async {
          await _writeSession(store);
          await store.saveMatch(
            MatchRecord(
              playedAt: playedAt,
              durationSeconds: 1800,
              winnerName: 'skity',
              winType: WinType.combo,
              playerCount: 4,
              participants: const [
                MatchParticipant(
                  name: 'skity',
                  isWinner: true,
                  isSelf: true,
                ),
              ],
              notes: 'Nota local antiga',
              updatedAt: playedAt,
            ),
          );
        });

        final remoteUpdatedMs =
            DateTime.now().toUtc().millisecondsSinceEpoch + 500000;
        Map<String, dynamic> serverHistory = {
          'version': 1,
          'revisions': <Object>[],
          'matches': [
            {
              'played_at': playedAt.millisecondsSinceEpoch,
              'duration_seconds': 1800,
              'winner_name': 'skity',
              'win_type': 'combo',
              'player_count': 4,
              'participants': [
                {'name': 'skity', 'is_winner': true, 'is_self': true},
              ],
              'notes': 'Nota atualizada no servidor',
              'updated_at': remoteUpdatedMs,
            },
          ],
          'deleted_matches': <String, int>{},
          'achievements': <String, int>{},
        };

        final mockHttp = MockClient((req) async {
          if (req.method == 'GET' && req.url.path == '/sync/decks') {
            return http.Response(
              jsonEncode({'version': 1, 'decks': []}),
              200,
            );
          }
          if (req.method == 'GET' && req.url.path == '/sync/history') {
            return http.Response(jsonEncode(serverHistory), 200);
          }
          if (req.method == 'GET' && req.url.path == '/sync/collection') {
            return http.Response(
              jsonEncode({
                'version': 1,
                'collections': [
                  {'name': 'Minha coleção'},
                ],
                'cards': [],
              }),
              200,
            );
          }
          if (req.method == 'PUT' && req.url.path == '/sync/history') {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            final incomingMatches = body['matches'] as List? ?? const [];
            if (incomingMatches.isNotEmpty) {
              serverHistory = body;
            } else {
              serverHistory = {
                ...serverHistory,
                'deleted_matches': body['deleted_matches'] ?? const {},
              };
            }
            return http.Response(jsonEncode({'ok': true}), 200);
          }
          if (req.method == 'PUT' && req.url.path.startsWith('/sync/')) {
            return http.Response(jsonEncode({'ok': true}), 200);
          }
          return http.Response('{}', 404);
        });

        final syncClient = SyncClient(store: store, client: mockHttp);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: MatchHistoryScreen(store: store, syncClient: syncClient),
          ),
        );
        await _pumpUntil(
          tester,
          () => find.byTooltip('Sincronizado').evaluate().isNotEmpty,
        );

        // Remote updated notes appeared silently on open
        expect(find.text('Nota atualizada no servidor'), findsOneWidget);
        expect(find.byTooltip('Sincronizado'), findsOneWidget);

        // Edit personal notes -> triggers auto-sync push
        await tester.tap(find.text('Editar minhas anotações'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextField, 'Anotações pessoais da partida'),
          'Nota editada aqui',
        );
        await tester.tap(find.text('Salvar'));
        await _pumpUntil(
          tester,
          () =>
              ((serverHistory['matches'] as List).single as Map)['notes'] ==
              'Nota editada aqui',
        );

        expect(find.text('Nota editada aqui'), findsOneWidget);

        // Delete match -> triggers auto-sync push with deleted_matches tombstone
        await tester.tap(find.text('Vitória: skity'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Excluir'));
        await _pumpUntil(
          tester,
          () => (serverHistory['deleted_matches'] as Map).containsKey(
            playedAt.millisecondsSinceEpoch.toString(),
          ),
        );

        expect(find.text('Nenhuma partida salva ainda'), findsOneWidget);
      },
    );

    testWidgets(
      'ProfileScreen auto-syncs on open and updates stats & achievements',
      (tester) async {
        final store = await _openWidgetIsolatedStore(tester);
        final api = ScryfallClient(cache: store);
        addTearDown(api.close);

        await tester.runAsync(() => _writeSession(store));

        var pushCompleted = false;
        final mockHttp = MockClient((req) async {
          if (req.method == 'GET' && req.url.path == '/sync/decks') {
            return http.Response(
              jsonEncode({
                'version': 1,
                'decks': [
                  {
                    'name': 'Anim Pakal Boros',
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
              jsonEncode({
                'version': 1,
                'revisions': <Object>[],
                'matches': <Object>[],
                'achievements': {'pakal': 1733100000000},
              }),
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
                'cards': [],
              }),
              200,
            );
          }
          if (req.method == 'PUT' && req.url.path == '/sync/collection') {
            pushCompleted = true;
            return http.Response(jsonEncode({'ok': true}), 200);
          }
          if (req.method == 'PUT' && req.url.path.startsWith('/sync/')) {
            return http.Response(jsonEncode({'ok': true}), 200);
          }
          return http.Response('{}', 404);
        });

        final syncClient = SyncClient(store: store, client: mockHttp);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: ProfileScreen(store: store, api: api, syncClient: syncClient),
          ),
        );
        await _pumpUntil(
          tester,
          () =>
              pushCompleted &&
              find.byTooltip('Sincronizado').evaluate().isNotEmpty,
        );

        expect(find.text('1 deck'), findsOneWidget);
        expect(find.byTooltip('Sincronizado'), findsOneWidget);
        await tester.scrollUntilVisible(find.text('PAKAL!!!'), 200);
        expect(find.text('PAKAL!!!'), findsOneWidget);
        expect(find.text('1/${AchievementCatalog.all.length}'), findsOneWidget);
      },
    );
  });
}
