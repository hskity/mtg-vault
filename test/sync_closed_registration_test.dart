import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mtg_vault/core/app_theme.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/data/sync_client.dart';
import 'package:mtg_vault/features/life_counter/life_counter_screen.dart';
import 'package:mtg_vault/features/sync/sync_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  testWidgets(
    'SyncScreen exibe apenas login por usuário e senha sem opção de criar conta',
    (tester) async {
      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      addTearDown(() async => tester.runAsync(store.close));

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: SyncScreen(store: store),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Entrar na sua conta'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Usuário'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Senha'), findsOneWidget);
      expect(find.text('Entrar'), findsOneWidget);
      expect(
        find.text('Contas são criadas pelo administrador do servidor.'),
        findsOneWidget,
      );
      expect(find.text('Primeiro acesso — Criar conta'), findsNothing);
      expect(find.text('Criar conta'), findsNothing);
      expect(find.text('Criar conta pessoal'), findsNothing);
      expect(find.text('E-mail'), findsNothing);
      expect(find.text('Email'), findsNothing);
    },
  );

  testWidgets(
    'LifeCounterScreen polling ignora snapshots com mesmo estado mesmo se versão subir',
    (tester) async {
      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      addTearDown(() async => tester.runAsync(store.close));

      var version = 1;
      var getCount = 0;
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

      final mockHttp = MockClient((req) async {
        if (req.method == 'POST' && req.url.path == '/rooms') {
          return http.Response(
            jsonEncode({'code': 'PERF01', 'version': 1, 'state': roomState}),
            201,
          );
        }
        if (req.method == 'PUT' && req.url.path == '/rooms/PERF01') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          roomState = (body['state'] as Map).cast<String, dynamic>();
          version += 1;
          return http.Response(
            jsonEncode({
              'code': 'PERF01',
              'version': version,
              'state': roomState,
            }),
            200,
          );
        }
        if (req.method == 'GET' && req.url.path == '/rooms/PERF01') {
          getCount += 1;
          version += 1;
          return http.Response(
            jsonEncode({
              'code': 'PERF01',
              'version': version,
              'state': roomState,
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: LifeCounterScreen(store: store, syncHttpClient: mockHttp),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.casino));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sala Ao Vivo'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Criar Sala'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pumpAndSettle();

      // Dismiss join banner and adjust life locally via spotlight +1 icon
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.add).last);
      await tester.pump();
      expect(find.text('41'), findsOneWidget);
      expect(find.text('+1'), findsOneWidget);

      // Wait for debounced PUT, then poll tick returning higher version with identical state
      await tester.pump(const Duration(milliseconds: 450));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump();
      expect(getCount, greaterThanOrEqualTo(1));
      expect(find.text('41'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'SyncSession serializa mustChangePassword e changePassword limpa flag na sessão salva',
    () async {
      final legacy = SyncSession.fromJson({
        'server_url': 'http://127.0.0.1:8090',
        'username': 'legacy',
        'token': 'tok-0',
      });
      expect(legacy.mustChangePassword, isFalse);

      final store = await CollectionStore.open(
        databasePath: inMemoryDatabasePath,
      );
      addTearDown(store.close);

      var passwordUpdated = false;
      final mockHttp = MockClient((req) async {
        if (req.method == 'POST' && req.url.path == '/auth/login') {
          return http.Response(
            jsonEncode({
              'username': 'alice',
              'token': 'tok-alice',
              'must_change_password': !passwordUpdated,
            }),
            200,
          );
        }
        if (req.method == 'POST' && req.url.path == '/auth/password') {
          expect(req.headers['authorization'], 'Bearer tok-alice');
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          expect(body['current_password'], 'alice');
          expect(body['new_password'], 'novaSenha123');
          passwordUpdated = true;
          return http.Response(jsonEncode({'ok': true}), 200);
        }
        return http.Response('{}', 404);
      });

      final client = SyncClient(store: store, client: mockHttp);
      final firstSession = await client.login(
        serverUrl: 'http://127.0.0.1:8090',
        username: 'alice',
        password: 'alice',
      );
      expect(firstSession.mustChangePassword, isTrue);
      expect((await client.loadSession())?.mustChangePassword, isTrue);

      final updatedSession = await client.changePassword(
        firstSession,
        currentPassword: 'alice',
        newPassword: 'novaSenha123',
      );
      expect(updatedSession.mustChangePassword, isFalse);
      final persisted = await client.loadSession();
      expect(persisted, isNotNull);
      expect(persisted!.mustChangePassword, isFalse);
      expect(persisted.toJson()['must_change_password'], isFalse);
    },
  );

  testWidgets(
    'SyncScreen força definição de nova senha no primeiro acesso e atualiza sessão',
    (tester) async {
      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      addTearDown(() async => tester.runAsync(store.close));

      var changeCalls = 0;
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
              'username': 'alice',
              'token': 'tok-first',
              'must_change_password': true,
            }),
            200,
          );
        }
        if (req.method == 'POST' && req.url.path == '/auth/password') {
          changeCalls += 1;
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          expect(body['current_password'], 'alice');
          expect(body['new_password'], 'segredoNovo99');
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
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextField, 'Usuário'),
        'alice',
      );
      await tester.enterText(find.widgetWithText(TextField, 'Senha'), 'alice');
      await tester.tap(find.widgetWithText(FilledButton, 'Entrar'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Primeiro acesso — Defina sua nova senha'),
        findsOneWidget,
      );

      // Tapping outside barrier does not dismiss the dialog.
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(
        find.text('Primeiro acesso — Defina sua nova senha'),
        findsOneWidget,
      );

      // Mismatched confirmation shows validation error without calling server.
      await tester.enterText(
        find.widgetWithText(TextField, 'Nova senha'),
        'segredoNovo99',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Confirmar nova senha'),
        'outraCoisa',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Salvar nova senha'));
      await tester.pumpAndSettle();
      expect(find.text('As senhas não coincidem.'), findsOneWidget);
      expect(changeCalls, 0);

      // Valid matching password clears flag and enters connected view.
      await tester.enterText(
        find.widgetWithText(TextField, 'Confirmar nova senha'),
        'segredoNovo99',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Salvar nova senha'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pumpAndSettle();

      expect(changeCalls, 1);
      expect(
        find.text('Primeiro acesso — Defina sua nova senha'),
        findsNothing,
      );
      expect(find.text('Conectado como alice'), findsOneWidget);

      final saved = await tester.runAsync(client.loadSession);
      expect(saved, isNotNull);
      expect(saved!.mustChangePassword, isFalse);
    },
  );

  testWidgets(
    'SyncScreen faz logout se usuário cancelar troca obrigatória de senha',
    (tester) async {
      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      addTearDown(() async => tester.runAsync(store.close));

      final mockHttp = MockClient((req) async {
        if (req.method == 'GET' && req.url.path == '/health') {
          return http.Response(
            jsonEncode({
              'ok': true,
              'protocol_version': 2,
              'features': ['sync'],
            }),
            200,
          );
        }
        if (req.method == 'POST' && req.url.path == '/auth/login') {
          return http.Response(
            jsonEncode({
              'username': 'bob',
              'token': 'tok-bob',
              'must_change_password': true,
            }),
            200,
          );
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
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.widgetWithText(TextField, 'Usuário'), 'bob');
      await tester.enterText(find.widgetWithText(TextField, 'Senha'), 'bob');
      await tester.tap(find.widgetWithText(FilledButton, 'Entrar'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Primeiro acesso — Defina sua nova senha'),
        findsOneWidget,
      );

      await tester.tap(find.widgetWithText(TextButton, 'Cancelar'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Entrar na sua conta'), findsOneWidget);
      expect(find.text('Conectado como bob'), findsNothing);
      final saved = await tester.runAsync(client.loadSession);
      expect(saved, isNull);
    },
  );
}
