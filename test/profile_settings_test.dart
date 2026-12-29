import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mtg_vault/core/app_theme.dart';
import 'package:mtg_vault/data/api_cache.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/data/local_catalog.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/data/sync_client.dart';
import 'package:mtg_vault/domain/collection_card.dart';
import 'package:mtg_vault/domain/deck.dart';
import 'package:mtg_vault/domain/match_record.dart';
import 'package:mtg_vault/features/home/profile_screen.dart';
import 'package:mtg_vault/features/home/settings_screen.dart';
import 'package:mtg_vault/features/scanner/catalog_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _settleAsync(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 40; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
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

  testWidgets(
    'ProfileScreen exibe contadores de cartas, pastas, decks, partidas e vitórias',
    (tester) async {
      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      final api = ScryfallClient(cache: store);
      try {
        await tester.runAsync(() async {
          final folder = await store.createCollection('Fichário');
          await store.add(
            CollectionCard(
              collectionId: 1,
              scryfallId: 'sol-ring',
              name: 'Sol Ring',
              setName: 'Commander Masters',
              setCode: 'cmm',
              collectorNumber: '410',
              language: 'en',
              finish: CardFinish.nonfoil,
              quantity: 3,
              dateAdded: DateTime.utc(2026),
            ),
          );
          await store.add(
            CollectionCard(
              collectionId: folder.id,
              scryfallId: 'arcane-signet',
              name: 'Arcane Signet',
              setName: 'Commander Masters',
              setCode: 'cmm',
              collectorNumber: '367',
              language: 'en',
              finish: CardFinish.nonfoil,
              quantity: 2,
              dateAdded: DateTime.utc(2026),
            ),
          );
          await store.createDeck(name: 'Atraxa', format: DeckFormat.commander);
          await store.saveMatch(
            MatchRecord(
              playedAt: DateTime.utc(2026, 11, 20),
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
              updatedAt: DateTime.utc(2026, 11, 20),
            ),
          );
        });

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

        expect(find.text('Perfil'), findsOneWidget);
        expect(find.text('5'), findsOneWidget);
        expect(find.text('2 pastas'), findsOneWidget);
        expect(find.text('5 cartas · 2 pastas'), findsOneWidget);
        expect(find.text('1 deck'), findsOneWidget);
        expect(find.text('1 partida'), findsOneWidget);
        expect(find.text('1 vitória'), findsOneWidget);
        expect(find.text('Minhas coleções'), findsOneWidget);
        expect(find.text('Meus decks'), findsOneWidget);
        expect(find.text('Histórico de partidas'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        api.close();
        await tester.runAsync(store.close);
      }
    },
  );

  testWidgets(
    'SettingsScreen verifica saúde v2, envia/baixa tudo e abre Catálogo offline',
    (tester) async {
      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      await tester.runAsync(() async {
        await store.writeCache(
          'mtg-local:sync_session',
          CacheEntry(
            jsonEncode({
              'server_url': 'http://192.168.15.4:8090',
              'username': 'skity',
              'token': 'token-abc',
            }),
            DateTime.utc(2099),
          ),
        );
        await store.createDeck(name: 'Deck Local');
      });

      final calls = <String>[];
      final mockHttp = MockClient((request) async {
        calls.add('${request.method} ${request.url.path}');
        if (request.url.path == '/health') {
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
        if (request.method == 'PUT' && request.url.path == '/sync/decks') {
          return http.Response(jsonEncode({'ok': true}), 200);
        }
        if (request.method == 'PUT' && request.url.path == '/sync/history') {
          return http.Response(jsonEncode({'ok': true}), 200);
        }
        if (request.method == 'PUT' && request.url.path == '/sync/collection') {
          return http.Response(jsonEncode({'ok': true}), 200);
        }
        if (request.method == 'GET' && request.url.path == '/sync/decks') {
          return http.Response(
            jsonEncode({
              'version': 1,
              'decks': [
                {
                  'name': 'Deck Remoto',
                  'format': 'commander',
                  'description': '',
                  'tags': const <String>[],
                  'custom_categories': const <String>[],
                  'created_at': 1000,
                  'updated_at': 2000,
                  'cards': const <Object>[],
                },
              ],
            }),
            200,
          );
        }
        if (request.method == 'GET' && request.url.path == '/sync/history') {
          return http.Response(
            jsonEncode({'version': 1, 'revisions': [], 'matches': []}),
            200,
          );
        }
        if (request.method == 'GET' && request.url.path == '/sync/collection') {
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
        return http.Response('{}', 404);
      });

      final syncClient = SyncClient(store: store, client: mockHttp);
      final api = ScryfallClient(cache: store, client: mockHttp);
      final catalog = LocalCatalog(store);

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: SettingsScreen(
              store: store,
              api: api,
              syncClient: syncClient,
              catalog: catalog,
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 80)),
        );
        await tester.pumpAndSettle();

        expect(find.text('Configurações'), findsOneWidget);
        expect(find.text('Conectado como skity'), findsOneWidget);
        expect(find.text('Servidor compatível (protocolo v2)'), findsOneWidget);
        expect(find.text('Enviar tudo'), findsOneWidget);
        expect(find.text('Baixar tudo'), findsOneWidget);

        await tester.tap(find.text('Enviar tudo'));
        await _settleAsync(tester);

        expect(calls, contains('PUT /sync/decks'));
        expect(calls, contains('PUT /sync/history'));
        expect(calls, contains('PUT /sync/collection'));

        await tester.tap(find.text('Baixar tudo'));
        await _settleAsync(tester);

        expect(calls, contains('GET /sync/decks'));
        expect(calls, contains('GET /sync/history'));
        expect(calls, contains('GET /sync/collection'));

        final decks = await tester.runAsync(store.decks);
        expect(decks!.any((d) => d.name == 'Deck Remoto'), isTrue);

        await tester.tap(find.text('Catálogo offline e referências'));
        await _settleAsync(tester);

        expect(find.byType(CatalogScreen), findsOneWidget);
      } finally {
        api.close();
        await tester.runAsync(store.close);
      }
    },
  );

  testWidgets(
    'SettingsScreen sem sessão exibe botão único Entrar na conta sem duplicatas',
    (tester) async {
      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      final mockHttp = MockClient((request) async {
        if (request.url.path == '/health') {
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
      final api = ScryfallClient(cache: store, client: mockHttp);
      final catalog = LocalCatalog(store);

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: SettingsScreen(
              store: store,
              api: api,
              syncClient: syncClient,
              catalog: catalog,
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 80)),
        );
        await tester.pumpAndSettle();

        expect(find.text('Nenhuma conta conectada'), findsOneWidget);
        expect(find.text('Entrar na conta'), findsOneWidget);
        expect(find.text('Entrar ou criar conta'), findsNothing);
        expect(
          find.text('Abrir tela de sincronização e listas compartilhadas'),
          findsNothing,
        );
        expect(find.text('Catálogo offline e referências'), findsOneWidget);
        expect(find.text('Preferências do Scanner'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        api.close();
        await tester.runAsync(store.close);
      }
    },
  );

  testWidgets(
    'SettingsScreen no modo Web oculta Preferências do Scanner mantendo Conta e Catálogo',
    (tester) async {
      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      final mockHttp = MockClient((request) async {
        if (request.url.path == '/health') {
          return http.Response(
            jsonEncode({
              'ok': true,
              'protocol_version': 2,
              'features': ['sync', 'sync_collection'],
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });
      final syncClient = SyncClient(store: store, client: mockHttp);
      final api = ScryfallClient(cache: store, client: mockHttp);
      final catalog = LocalCatalog(store);

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: SettingsScreen(
              store: store,
              api: api,
              syncClient: syncClient,
              catalog: catalog,
              isWebOverride: true,
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 80)),
        );
        await tester.pumpAndSettle();

        expect(find.text('Conta & Sincronização'), findsOneWidget);
        expect(find.text('Catálogo offline e referências'), findsOneWidget);
        expect(find.text('Preferências do Scanner'), findsNothing);
        expect(find.text('Perfil de leitura'), findsNothing);
        expect(find.text('Idioma de OCR'), findsNothing);
        expect(find.text('Biblioteca de edições offline'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        api.close();
        await tester.runAsync(store.close);
      }
    },
  );
}
