import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mtg_vault/core/app_theme.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/domain/collection_card.dart';
import 'package:mtg_vault/features/cards/search_screen.dart';
import 'package:mtg_vault/features/collection/collection_screen.dart';
import 'package:mtg_vault/features/decks/decks_screen.dart';
import 'package:mtg_vault/features/home/desktop_shell.dart';
import 'package:mtg_vault/features/home/home_screen.dart';
import 'package:mtg_vault/features/trades/trade_hub_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _loadMaterialTestFonts(WidgetTester tester) async {
  var folder = File(Platform.resolvedExecutable).parent;
  Directory? fonts;
  for (var i = 0; i < 7; i++) {
    final candidate = Directory('${folder.path}/artifacts/material_fonts');
    if (candidate.existsSync()) {
      fonts = candidate;
      break;
    }
    folder = folder.parent;
  }
  if (fonts != null) {
    await tester.runAsync(() async {
      final text = FontLoader('Roboto')
        ..addFont(
          File(
            '${fonts!.path}/Roboto-Regular.ttf',
          ).readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
        )
        ..addFont(
          File(
            '${fonts.path}/Roboto-Bold.ttf',
          ).readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
        );
      final icons = FontLoader('MaterialIcons')
        ..addFont(
          File(
            '${fonts.path}/MaterialIcons-Regular.otf',
          ).readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
        );
      await text.load();
      await icons.load();
    });
  }
}

Future<void> _drain(WidgetTester tester, [int ms = 60]) async {
  await tester.pump();
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(Duration(milliseconds: ms)),
    );
    await tester.pump();
    if (find.byType(LinearProgressIndicator).evaluate().isEmpty &&
        find.byType(CircularProgressIndicator).evaluate().isEmpty) {
      break;
    }
  }
  await tester.pumpAndSettle();
}

CollectionCard _sampleCard({
  int collectionId = 1,
  String scryfallId = 'bolt-m11',
  String name = 'Lightning Bolt',
  int quantity = 1,
  CardFinish finish = CardFinish.nonfoil,
  CardCondition condition = CardCondition.nm,
  String? cardJson,
  DateTime? priceDate,
}) => CollectionCard(
  collectionId: collectionId,
  scryfallId: scryfallId,
  name: name,
  setName: 'Magic 2011',
  setCode: 'm11',
  collectorNumber: '149',
  language: 'en',
  finish: finish,
  quantity: quantity,
  condition: condition,
  dateAdded: DateTime.utc(2026, 3, 1),
  cardJson: cardJson,
  priceDate: priceDate,
);

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('Item 1.1: Navegação 1-Toque na Home e atalho Desktop de Trocas', () {
    testWidgets(
      'Home mobile exibe barra 1-toque sem Scrollable e sem overflow em 390x844 e 320x480 e navega para todas as telas',
      (tester) async {
        await _loadMaterialTestFonts(tester);
        final store = (await tester.runAsync(
          () => CollectionStore.open(databasePath: inMemoryDatabasePath),
        ))!;
        final api = ScryfallClient(
          cache: store,
          client: MockClient((_) async => http.Response('{}', 404)),
        );
        addTearDown(() async {
          api.close();
          await tester.runAsync(store.close);
        });
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        for (final size in const [Size(390, 844), Size(320, 480)]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.dark,
              home: HomeScreen(store: store, api: api, isWebOverride: false),
            ),
          );
          await _drain(tester);

          expect(find.byType(Scrollable), findsNothing);
          expect(find.byKey(const Key('home-quick-collections')), findsOneWidget);
          expect(find.byKey(const Key('home-quick-decks')), findsOneWidget);
          expect(find.byKey(const Key('home-quick-trades')), findsOneWidget);
          expect(find.byKey(const Key('home-quick-search')), findsOneWidget);
          expect(tester.takeException(), isNull);

          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.dark,
              home: HomeScreen(store: store, api: api, isWebOverride: true),
            ),
          );
          await _drain(tester);

          expect(find.byType(Scrollable), findsNothing);
          expect(find.byKey(const Key('home-quick-collections')), findsOneWidget);
          expect(find.byKey(const Key('home-quick-decks')), findsOneWidget);
          expect(find.byKey(const Key('home-quick-trades')), findsOneWidget);
          expect(find.byKey(const Key('home-quick-search')), findsNothing);
          expect(find.text('Buscar carta'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }

        tester.view.physicalSize = const Size(390, 844);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: HomeScreen(store: store, api: api, isWebOverride: false),
          ),
        );
        await _drain(tester);

        Future<void> verifyQuickTap(Key key, Type screenType) async {
          await tester.tap(find.byKey(key));
          await _drain(tester);
          expect(find.byType(screenType), findsOneWidget);
          expect(tester.takeException(), isNull);
          Navigator.of(tester.element(find.byType(screenType))).pop();
          await _drain(tester);
          expect(find.byType(HomeScreen), findsOneWidget);
        }

        await verifyQuickTap(
          const Key('home-quick-collections'),
          CollectionScreen,
        );
        await verifyQuickTap(const Key('home-quick-decks'), DecksScreen);
        await verifyQuickTap(const Key('home-quick-trades'), TradeHubScreen);
        await verifyQuickTap(const Key('home-quick-search'), SearchScreen);
      },
    );

    testWidgets(
      'DesktopWorkspaceShell em 1280x800 exibe atalho Central de trocas e abre TradeHubScreen',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final store = (await tester.runAsync(
          () => CollectionStore.open(databasePath: inMemoryDatabasePath),
        ))!;
        final api = ScryfallClient(
          cache: store,
          client: MockClient((_) async => http.Response('{}', 404)),
        );
        addTearDown(() async {
          api.close();
          await tester.runAsync(store.close);
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: HomeScreen(store: store, api: api, isWebOverride: true),
          ),
        );
        await _drain(tester, 100);

        expect(find.byType(DesktopWorkspaceShell), findsOneWidget);
        final tradesTile = find.byKey(const Key('desktop-quick-jump-trades'));
        await tester.scrollUntilVisible(
          tradesTile,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(tradesTile, findsOneWidget);
        await tester.tap(tradesTile);
        await _drain(tester, 80);

        expect(find.byType(TradeHubScreen), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Item 1.4: CRUD de pastas e tombstones no CollectionStore', () {
    test(
      'renameCollection renomeia pasta, impede id == 1 e colisão, e grava tombstones',
      () async {
        final store = await CollectionStore.open(
          databasePath: inMemoryDatabasePath,
        );
        try {
          final trades = await store.createCollection('Trocas');
          await store.createCollection('Bulk');
          await store.add(
            _sampleCard(collectionId: trades.id, quantity: 2),
          );

          await expectLater(
            store.renameCollection(1, 'Outra'),
            throwsArgumentError,
          );
          await expectLater(
            store.renameCollection(trades.id, '   '),
            throwsArgumentError,
          );
          await expectLater(
            store.renameCollection(trades.id, 'bulk'),
            throwsArgumentError,
          );

          final renamed = await store.renameCollection(
            trades.id,
            '  Binder Foil ',
          );
          expect(renamed.id, trades.id);
          expect(renamed.name, 'Binder Foil');

          final cards = await store.list(collectionId: trades.id);
          expect(cards.single.quantity, 2);

          final snapshot = await store.exportCollectionSnapshot();
          final deletedCards = snapshot['deleted_cards'] as Map<String, dynamic>;
          expect(
            deletedCards.keys,
            contains('trocas|bolt-m11|en|nonfoil|nm'),
          );
          final exportedCards = snapshot['cards'] as List<dynamic>;
          expect(
            (exportedCards.single as Map<String, dynamic>)['collection_name'],
            'Binder Foil',
          );
        } finally {
          await store.close();
        }
      },
    );

    test(
      'moveCardToCollection move carta e soma quantidades quando já existe no destino',
      () async {
        final store = await CollectionStore.open(
          databasePath: inMemoryDatabasePath,
        );
        try {
          final binder = await store.createCollection('Binder');
          final inDefault = await store.add(
            _sampleCard(
              collectionId: 1,
              scryfallId: 'sol-ring',
              name: 'Sol Ring',
              quantity: 2,
              cardJson: jsonEncode({'name': 'Sol Ring'}),
              priceDate: DateTime.utc(2026, 3, 10),
            ),
          );
          final inBinder = await store.add(
            _sampleCard(
              collectionId: binder.id,
              scryfallId: 'sol-ring',
              name: 'Sol Ring',
              quantity: 3,
              cardJson: jsonEncode({
                'name': 'Sol Ring',
                'prices': {'usd': '2.50'},
              }),
              priceDate: DateTime.utc(2026, 3, 20),
            ),
          );
          final uniqueInBinder = await store.add(
            _sampleCard(
              collectionId: binder.id,
              scryfallId: 'mana-vault',
              name: 'Mana Vault',
              quantity: 1,
            ),
          );

          final merged = await store.moveCardToCollection(inBinder.id!, 1);
          expect(merged.id, inDefault.id);
          expect(merged.collectionId, 1);
          expect(merged.quantity, 5);
          expect(merged.unitPriceUsd, 2.50);

          final movedUnique = await store.moveCardToCollection(
            uniqueInBinder.id!,
            1,
          );
          expect(movedUnique.collectionId, 1);
          expect(movedUnique.quantity, 1);
          expect(await store.list(collectionId: binder.id), isEmpty);

          final snapshot = await store.exportCollectionSnapshot();
          final deletedCards = snapshot['deleted_cards'] as Map<String, dynamic>;
          expect(
            deletedCards.keys,
            containsAll([
              'binder|sol-ring|en|nonfoil|nm',
              'binder|mana-vault|en|nonfoil|nm',
            ]),
          );
        } finally {
          await store.close();
        }
      },
    );

    test(
      'deleteCollection impede id == 1, move/mescla cartas para Minha coleção e grava tombstones',
      () async {
        final store = await CollectionStore.open(
          databasePath: inMemoryDatabasePath,
        );
        try {
          await expectLater(store.deleteCollection(1), throwsArgumentError);

          final trades = await store.createCollection('Trocas');
          await store.add(
            _sampleCard(
              collectionId: 1,
              scryfallId: 'bolt-m11',
              name: 'Lightning Bolt',
              quantity: 1,
            ),
          );
          await store.add(
            _sampleCard(
              collectionId: trades.id,
              scryfallId: 'bolt-m11',
              name: 'Lightning Bolt',
              quantity: 3,
            ),
          );
          await store.add(
            _sampleCard(
              collectionId: trades.id,
              scryfallId: 'counterspell',
              name: 'Counterspell',
              quantity: 2,
            ),
          );

          final moved = await store.deleteCollection(trades.id);
          expect(moved, 5);

          final folders = await store.collections();
          expect(folders.map((f) => f.id).toList(), [1]);

          final defaultCards = await store.list(collectionId: 1);
          expect(defaultCards.length, 2);
          expect(
            defaultCards
                .firstWhere((c) => c.scryfallId == 'bolt-m11')
                .quantity,
            4,
          );
          expect(
            defaultCards
                .firstWhere((c) => c.scryfallId == 'counterspell')
                .quantity,
            2,
          );

          final snapshot = await store.exportCollectionSnapshot();
          final deletedCards = snapshot['deleted_cards'] as Map<String, dynamic>;
          expect(
            deletedCards.keys,
            containsAll([
              'trocas|bolt-m11|en|nonfoil|nm',
              'trocas|counterspell|en|nonfoil|nm',
            ]),
          );
        } finally {
          await store.close();
        }
      },
    );
  });

  group('Item 1.4: UI de pastas e FAB na CollectionScreen', () {
    testWidgets(
      'FAB fica ativo em Todas as coleções, permite mover carta de pasta, renomear e excluir pasta pelo menu',
      (tester) async {
        tester.view.physicalSize = const Size(500, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final store = (await tester.runAsync(
          () => CollectionStore.open(databasePath: inMemoryDatabasePath),
        ))!;
        final api = ScryfallClient(
          cache: store,
          client: MockClient((_) async => http.Response('{}', 404)),
        );
        addTearDown(() async {
          api.close();
          await tester.runAsync(store.close);
        });

        await tester.runAsync(() async {
          final trades = await store.createCollection('Trocas');
          await store.add(
            _sampleCard(
              collectionId: trades.id,
              scryfallId: 'bolt-m11',
              name: 'Lightning Bolt',
              quantity: 2,
            ),
          );
          await store.add(
            _sampleCard(
              collectionId: 1,
              scryfallId: 'sol-ring',
              name: 'Sol Ring',
              quantity: 1,
            ),
          );
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: CollectionScreen(store: store, api: api),
          ),
        );
        await _drain(tester);

        // 1. Switch to "Todas as coleções" and verify FAB is enabled and opens picker.
        await tester.tap(find.byType(DropdownButtonFormField<int>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Todas as coleções').last);
        await _drain(tester);

        final fab = tester.widget<FloatingActionButton>(
          find.byType(FloatingActionButton),
        );
        expect(fab.onPressed, isNotNull);

        await tester.tap(find.text('Adicionar carta'));
        await _drain(tester);
        expect(find.text('Em qual coleção deseja salvar?'), findsOneWidget);
        await tester.tap(find.text('Trocas').last);
        await _drain(tester);
        expect(find.byType(SearchScreen), findsOneWidget);
        Navigator.of(tester.element(find.byType(SearchScreen))).pop();
        await _drain(tester);

        // 2. Move "Sol Ring" from Minha coleção -> Trocas via detail modal.
        await tester.tap(find.text('Sol Ring'));
        await tester.pumpAndSettle();
        final moveBtn = find.byKey(const Key('collection-detail-move-folder'));
        await tester.ensureVisible(moveBtn);
        await tester.tap(moveBtn);
        await _drain(tester);
        await tester.tap(find.text('Trocas').last);
        await _drain(tester);

        // 3. Switch to "Trocas" folder and rename it via PopupMenu.
        await tester.tap(find.byType(DropdownButtonFormField<int>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Trocas').last);
        await _drain(tester);
        expect(find.text('Sol Ring'), findsOneWidget);
        expect(find.text('Lightning Bolt'), findsOneWidget);

        await tester.tap(find.byTooltip('Coleções e exportação'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('collection-menu-rename-folder')));
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextFormField).last, 'Binder Ouro');
        await tester.tap(find.text('Salvar'));
        await _drain(tester);

        expect(find.text('Binder Ouro'), findsWidgets);

        // 4. Delete "Binder Ouro" via PopupMenu and verify cards move to Minha coleção.
        await tester.tap(find.byTooltip('Coleções e exportação'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('collection-menu-delete-folder')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Excluir'));
        await _drain(tester);

        expect(find.text('Minha coleção'), findsWidgets);
        expect(find.text('Sol Ring'), findsOneWidget);
        expect(find.text('Lightning Bolt'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
