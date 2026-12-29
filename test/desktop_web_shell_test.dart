import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mtg_vault/app.dart';
import 'package:mtg_vault/core/app_theme.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/domain/card_print.dart';
import 'package:mtg_vault/domain/collection_card.dart';
import 'package:mtg_vault/domain/deck.dart';
import 'package:mtg_vault/domain/match_record.dart';
import 'package:mtg_vault/features/cards/confirmation_screen.dart';
import 'package:mtg_vault/features/cards/search_screen.dart';
import 'package:mtg_vault/features/collection/collection_screen.dart';
import 'package:mtg_vault/features/decks/decks_screen.dart';
import 'package:mtg_vault/features/home/desktop_shell.dart';
import 'package:mtg_vault/features/home/home_screen.dart';
import 'package:mtg_vault/features/home/profile_screen.dart';
import 'package:mtg_vault/features/home/settings_screen.dart';
import 'package:mtg_vault/features/life_counter/life_counter_screen.dart';
import 'package:mtg_vault/features/matches/match_history_screen.dart';
import 'package:mtg_vault/features/sync/sync_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _TestScryfallClient extends ScryfallClient {
  _TestScryfallClient(CollectionStore store)
    : super(
        cache: store,
        client: MockClient((_) async => http.Response('{}', 404)),
      );

  @override
  Future<ScryfallResult<List<CardPrint>>> searchPrints(
    String query, {
    int maxPages = 4,
  }) async {
    return ScryfallResult([
      for (var i = 0; i < 12; i++)
        CardPrint({
          'id': 'bolt-$i',
          'name': 'Lightning Bolt $i',
          'set_name': 'Magic 2011',
          'set': 'm11',
          'collector_number': '${149 + i}',
          'lang': 'en',
          'finishes': ['nonfoil', 'foil'],
          'games': ['paper'],
        }),
    ]);
  }
}

Future<void> _drainAsync(WidgetTester tester, [int ms = 80]) async {
  await tester.pump();
  await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
  await tester.pumpAndSettle();
}

Future<void> _seedSampleData(CollectionStore store) async {
  await store.add(
    CollectionCard(
      collectionId: 1,
      scryfallId: 'sol-ring-1',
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
      collectionId: 1,
      scryfallId: 'arcane-signet-1',
      name: 'Arcane Signet',
      setName: 'Commander Masters',
      setCode: 'cmm',
      collectorNumber: '367',
      language: 'en',
      finish: CardFinish.foil,
      quantity: 2,
      dateAdded: DateTime.utc(2026),
    ),
  );
  await store.createDeck(name: 'Atraxa', format: DeckFormat.commander);
  await store.saveMatch(
    MatchRecord(
      playedAt: DateTime.utc(2026, 11, 20),
      durationSeconds: 2400,
      winnerName: 'skity',
      winType: WinType.combo,
      playerCount: 4,
      notes: 'Combo no turno 6 com proteção.',
      participants: const [
        MatchParticipant(name: 'skity', isWinner: true, isSelf: true),
        MatchParticipant(name: 'Ana'),
      ],
      updatedAt: DateTime.utc(2026, 11, 20),
    ),
  );
  await store.saveMatch(
    MatchRecord(
      playedAt: DateTime.utc(2026, 11, 21),
      durationSeconds: 1800,
      winnerName: 'Ana',
      winType: WinType.combat,
      playerCount: 4,
      notes: 'Dano letal no combate.',
      participants: const [
        MatchParticipant(name: 'skity', isSelf: true),
        MatchParticipant(name: 'Ana', isWinner: true),
      ],
      updatedAt: DateTime.utc(2026, 11, 21),
    ),
  );
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  test('AppTheme and MtgVaultApp configure desktop scroll, dialogs, and modals', () {
    final theme = AppTheme.dark;
    expect(theme.bottomSheetTheme.constraints, const BoxConstraints(maxWidth: 680));
    expect(theme.dialogTheme.backgroundColor, AppTheme.surface);
    expect(theme.scrollbarTheme.thumbVisibility, isNotNull);
    expect(theme.scrollbarTheme.thickness?.resolve(const {}), 8);
    expect(theme.scrollbarTheme.radius, const Radius.circular(8));

    const app = MtgVaultApp();
    expect(app, isA<MtgVaultApp>());
  });

  testWidgets(
    'MtgVaultApp MaterialApp allows mouse drag scrolling',
    (tester) async {
      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      addTearDown(() async => tester.runAsync(store.close));

      await tester.pumpWidget(
        MtgVaultApp(openStore: () async => store),
      );
      await _drainAsync(tester);

      final materialApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(
        materialApp.scrollBehavior?.dragDevices,
        containsAll(const [
          PointerDeviceKind.touch,
          PointerDeviceKind.mouse,
          PointerDeviceKind.trackpad,
          PointerDeviceKind.stylus,
        ]),
      );
    },
  );

  for (final size in const [Size(1440, 900), Size(1280, 800)]) {
    testWidgets(
      'HomeScreen(isWebOverride: true) at ${size.width.toInt()}x${size.height.toInt()} shows DesktopWorkspaceShell and switches all tabs without overflow',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final store = (await tester.runAsync(
          () => CollectionStore.open(databasePath: inMemoryDatabasePath),
        ))!;
        await tester.runAsync(() => _seedSampleData(store));
        final api = _TestScryfallClient(store);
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
        await _drainAsync(tester, 120);

        expect(find.byType(DesktopWorkspaceShell), findsOneWidget);
        expect(find.byType(NavigationRail), findsOneWidget);
        expect(find.text('Cada carta. A edição certa.'), findsOneWidget);
        expect(find.text('Total de cartas'), findsOneWidget);
        expect(find.text('5'), findsOneWidget);
        expect(find.text('Vitórias'), findsOneWidget);
        expect(find.text('50% de aproveitamento'), findsOneWidget);
        expect(tester.takeException(), isNull);

        Future<void> tapRailLabel(String label) async {
          await tester.tap(
            find.descendant(
              of: find.byType(NavigationRail),
              matching: find.text(label),
            ),
          );
          await _drainAsync(tester, 120);
        }

        await tapRailLabel('Decks');
        expect(find.byType(DecksScreen), findsOneWidget);
        expect(find.text('Atraxa'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tapRailLabel('Coleções');
        expect(find.byType(CollectionScreen), findsOneWidget);
        expect(find.text('Sol Ring'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tapRailLabel('Buscar');
        expect(find.byType(SearchScreen), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Search and add a card while embedded in the shell (Navigator.canPop == false).
        await tester.enterText(
          find.widgetWithText(TextField, 'Nome da carta'),
          'Lightning Bolt',
        );
        await tester.tap(find.text('Buscar impressões'));
        await _drainAsync(tester, 80);
        expect(find.text('Lightning Bolt 0'), findsOneWidget);
        await tester.tap(find.text('Lightning Bolt 0'));
        await _drainAsync(tester, 80);
        final addButton = find.widgetWithText(
          FilledButton,
          'Adicionar à coleção',
        );
        await tester.scrollUntilVisible(
          addButton,
          200,
          scrollable: find
              .descendant(
                of: find.byType(ConfirmationScreen),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pumpAndSettle();
        await tester.tap(addButton);
        await _drainAsync(tester, 80);
        expect(find.byType(SearchScreen), findsOneWidget);
        expect(
          find.text('1× Lightning Bolt 0 adicionado à coleção.'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        await tapRailLabel('Histórico');
        expect(find.byType(MatchHistoryScreen), findsOneWidget);
        expect(find.text('Vitória: skity'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tapRailLabel('Perfil');
        expect(find.byType(ProfileScreen), findsOneWidget);
        expect(find.text('Conquistas'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tapRailLabel('Sincronia');
        expect(find.byType(SyncScreen), findsOneWidget);
        expect(find.text('Entrar na sua conta'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tapRailLabel('Ajustes');
        expect(find.byType(SettingsScreen), findsOneWidget);
        expect(find.text('Conta & Sincronização'), findsOneWidget);
        expect(find.text('Preferências do Scanner'), findsNothing);
        expect(tester.takeException(), isNull);

        await tapRailLabel('Início');
        expect(find.text('Total de cartas'), findsOneWidget);
        expect(find.text('6'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Collapse / expand rail cleanly.
        await tester.tap(find.byTooltip('Recolher menu'));
        await tester.pumpAndSettle();
        expect(find.byTooltip('Expandir menu'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Open full-screen LifeCounterScreen from rail quick action and pop back.
        await tester.tap(find.byKey(const Key('desktop-rail-life-counter')));
        await _drainAsync(tester, 100);
        expect(find.byType(LifeCounterScreen), findsOneWidget);
        expect(tester.takeException(), isNull);
        Navigator.of(tester.element(find.byType(LifeCounterScreen))).pop();
        await _drainAsync(tester, 80);
        expect(find.byType(DesktopWorkspaceShell), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'Mobile HomeScreen(isWebOverride: true) at 390x844 keeps mobile cards without NavigationRail',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      final api = _TestScryfallClient(store);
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
      await _drainAsync(tester);

      expect(find.byType(DesktopWorkspaceShell), findsNothing);
      expect(find.byType(NavigationRail), findsNothing);
      expect(find.byKey(const Key('home-hero-search-card')), findsOneWidget);
      expect(find.text('Perfil'), findsOneWidget);
      expect(find.text('Contador de vida'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'SearchScreen, CollectionScreen, ProfileScreen, MatchHistoryScreen, SyncScreen, and SettingsScreen render cleanly at 1440x900',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      await tester.runAsync(() => _seedSampleData(store));
      final api = _TestScryfallClient(store);
      addTearDown(() async {
        api.close();
        await tester.runAsync(store.close);
      });

      // 1. SearchScreen desktop grid
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: SearchScreen(store: store, api: api, selectOnly: true),
        ),
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Nome da carta'),
        'Lightning',
      );
      await tester.tap(find.text('Buscar impressões'));
      await _drainAsync(tester);
      expect(find.byType(SliverGrid), findsOneWidget);
      expect(find.text('Lightning Bolt 0'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 2. CollectionScreen defaults to desktop grid and toggles to list + constrained bottom sheet
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: CollectionScreen(store: store, api: api),
        ),
      );
      await _drainAsync(tester);
      expect(find.byType(SliverGrid), findsOneWidget);
      expect(find.text('Sol Ring'), findsOneWidget);
      await tester.tap(find.byTooltip('Mostrar lista'));
      await tester.pumpAndSettle();
      expect(find.byType(SliverList), findsOneWidget);
      await tester.tap(find.byTooltip('Filtros'));
      await tester.pumpAndSettle();
      expect(find.text('Filtros'), findsOneWidget);
      final sheetBox = tester.getSize(
        find
            .descendant(
              of: find.byType(BottomSheet),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(sheetBox.width, lessThanOrEqualTo(680));
      await tester.tap(find.text('Limpar filtros'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // 3. ProfileScreen desktop grids
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: ProfileScreen(store: store, api: api),
        ),
      );
      await _drainAsync(tester);
      expect(find.byType(SliverGrid), findsNWidgets(2));
      expect(find.text('Minhas coleções'), findsOneWidget);
      expect(find.text('Sincronização'), findsOneWidget);
      expect(find.text('Configurações'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 4. MatchHistoryScreen 2-column desktop grid
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: MatchHistoryScreen(store: store),
        ),
      );
      await _drainAsync(tester);
      expect(find.byType(SliverGrid), findsOneWidget);
      expect(find.text('Vitória: skity'), findsOneWidget);
      expect(find.text('Vitória: Ana'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 5. SyncScreen and SettingsScreen constrained at 780px
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: SyncScreen(store: store),
        ),
      );
      await _drainAsync(tester);
      expect(
        tester.getSize(find.byType(TextField).first).width,
        lessThanOrEqualTo(780),
      );
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: SettingsScreen(store: store, api: api, isWebOverride: true),
        ),
      );
      await _drainAsync(tester);
      expect(
        tester.getSize(find.byType(Card).first).width,
        lessThanOrEqualTo(780),
      );
      expect(tester.takeException(), isNull);
    },
  );
}
