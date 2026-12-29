import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/core/app_theme.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/domain/deck.dart';
import 'package:mtg_vault/domain/deck_categorizer.dart';
import 'package:mtg_vault/features/decks/deck_builder_screen.dart';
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

Future<void> _settleSwipePersistence(WidgetTester tester) async {
  // Completa o fechamento do AlertDialog e a animação de resize do Dismissible
  // para disparar onDismissed antes de aguardar o SQLite/recarregamento.
  await tester.pumpAndSettle();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 60)),
  );
  await _settleAsync(tester);
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  testWidgets(
    'Gerenciador de categorias cria, renomeia, reordena e exclui categorias no DeckBuilderScreen',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      final api = ScryfallClient(cache: store);

      try {
        final deck = (await tester.runAsync(() async {
          final created = await store.createDeck(
            name: 'Atraxa Control',
            format: DeckFormat.commander,
          );
          await store.addCardToDeck(
            DeckCard(
              deckId: created.id!,
              scryfallId: 'sol-ring-1',
              name: 'Sol Ring',
              setCode: 'cmm',
              collectorNumber: '410',
              primaryCategory: 'Ramp',
              categories: ['Ramp'],
            ),
          );
          await store.addCardToDeck(
            DeckCard(
              deckId: created.id!,
              scryfallId: 'rhystic-1',
              name: 'Rhystic Study',
              setCode: 'woc',
              collectorNumber: '105',
              primaryCategory: 'Draw',
              categories: ['Draw'],
            ),
          );
          return created;
        }))!;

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
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 60)),
        );
        await tester.pumpAndSettle();

        // Inicialmente Ramp vem antes de Draw
        expect(
          tester.getTopLeft(find.text('Ramp').first).dy,
          lessThan(tester.getTopLeft(find.text('Draw').first).dy),
        );

        // Abre menu overflow -> Gerenciar categorias
        await tester.tap(find.byTooltip('Opções do deck'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Gerenciar categorias'));
        await tester.pumpAndSettle();

        expect(find.text('Gerenciar categorias'), findsOneWidget);
        expect(find.text('1 carta'), findsNWidgets(2));

        // 1. Criar categoria "Blink"
        await tester.tap(find.text('Nova categoria'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).last, 'Blink');
        await tester.tap(find.text('Criar'));
        await _settleAsync(tester);

        expect(find.text('Blink'), findsOneWidget);
        expect(find.text('0 cartas'), findsOneWidget);

        // 2. Renomear "Draw" -> "Compra"
        await tester.tap(find.byTooltip('Renomear Draw'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).last, 'Compra');
        await tester.tap(find.text('Renomear'));
        await _settleAsync(tester);

        expect(find.text('Compra'), findsWidgets);
        expect(find.text('Draw'), findsNothing);

        // 3. Reordenar "Compra" para cima (primeiro acima de "Blink", depois acima de "Ramp")
        await tester.tap(find.byTooltip('Subir Compra'));
        await _settleAsync(tester);
        await tester.tap(find.byTooltip('Subir Compra'));
        await _settleAsync(tester);

        final reorderedDeck = (await tester.runAsync(
          () => store.findDeck(deck.id!),
        ))!;
        expect(
          reorderedDeck.customCategories.indexOf('Compra'),
          lessThan(reorderedDeck.customCategories.indexOf('Ramp')),
        );

        // Fecha sheet e confere ordem dos grupos na visão do deck
        await tester.tapAt(const Offset(20, 40));
        await tester.pumpAndSettle();

        expect(
          tester.getTopLeft(find.text('Compra').first).dy,
          lessThan(tester.getTopLeft(find.text('Ramp').first).dy),
        );

        // Reabre e exclui "Compra" -> move carta para "Outros"
        await tester.tap(find.byTooltip('Opções do deck'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Gerenciar categorias'));
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Excluir Compra'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Excluir'));
        await _settleAsync(tester);

        expect(find.text('Compra'), findsNothing);
        final cardsAfter = await tester.runAsync(() => store.deckCards(deck.id!));
        final rhystic = cardsAfter!.firstWhere((c) => c.name == 'Rhystic Study');
        expect(rhystic.primaryCategory, 'Outros');
        expect(rhystic.categories, ['Outros']);
      } finally {
        api.close();
        await tester.runAsync(store.close);
      }
    },
  );

  test('DeckCategorizer.compareCategories sempre mantém Commander e Comandante no topo', () {
    const customOrder = ['Tokens', 'Ramp', 'Commander', 'Comandante'];
    expect(
      DeckCategorizer.compareCategories(
        'Commander',
        'Tokens',
        customOrder: customOrder,
      ),
      lessThan(0),
    );
    expect(
      DeckCategorizer.compareCategories(
        'Tokens',
        'Commander',
        customOrder: customOrder,
      ),
      greaterThan(0),
    );
    expect(
      DeckCategorizer.compareCategories(
        'Comandante',
        'Ramp',
        customOrder: customOrder,
      ),
      lessThan(0),
    );
    expect(
      DeckCategorizer.compareCategories(
        'Ramp',
        'Comandante',
        customOrder: customOrder,
      ),
      greaterThan(0),
    );
  });

  testWidgets(
    'DeckBuilderScreen fixa Commander no topo, mostra Side/Maybe no AppBar e move zonas/categorias não contáveis',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      final api = ScryfallClient(cache: store);

      try {
        final deck = (await tester.runAsync(() async {
          final created = await store.createDeck(
            name: 'Atraxa Top Pin',
            format: DeckFormat.commander,
            customCategories: ['Tokens', 'Ramp', 'Commander'],
          );
          await store.addCardToDeck(
            DeckCard(
              deckId: created.id!,
              scryfallId: 'atraxa-1',
              name: "Atraxa, Praetors' Voice",
              setCode: 'cmm',
              collectorNumber: '1',
              zone: DeckZone.commander,
              primaryCategory: 'Commander',
              categories: ['Commander', 'Creatures'],
            ),
          );
          await store.addCardToDeck(
            DeckCard(
              deckId: created.id!,
              scryfallId: 'token-1',
              name: 'Anointed Procession',
              setCode: 'akh',
              collectorNumber: '2',
              zone: DeckZone.mainboard,
              primaryCategory: 'Tokens',
              categories: ['Tokens'],
            ),
          );
          await store.addCardToDeck(
            DeckCard(
              deckId: created.id!,
              scryfallId: 'side-1',
              name: 'Rest in Peace',
              setCode: 'rtr',
              collectorNumber: '18',
              zone: DeckZone.sideboard,
              primaryCategory: 'Removal',
              categories: ['Removal'],
            ),
          );
          await store.addCardToDeck(
            DeckCard(
              deckId: created.id!,
              scryfallId: 'maybe-1',
              name: 'Doubling Season',
              setCode: 'cmm',
              collectorNumber: '283',
              zone: DeckZone.maybeboard,
              primaryCategory: 'Tokens',
              categories: ['Tokens'],
            ),
          );
          return created;
        }))!;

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
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 60)),
        );
        await tester.pumpAndSettle();

        // 1. Subtítulo mostra contagem ativa + Sideboard + Maybeboard
        expect(
          find.text('Commander / EDH · 2/100 (+1 Side · +1 Maybe)'),
          findsOneWidget,
        );

        // 2. Grupo Commander está destacado e fixado acima de Tokens (mesmo Tokens vindo antes em customCategories)
        final cmdHeader = find.byKey(const Key('deck-commander-group-header'));
        expect(cmdHeader, findsOneWidget);
        expect(
          find.descendant(
            of: cmdHeader,
            matching: find.byIcon(Icons.shield_outlined),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: cmdHeader, matching: find.text('Comandante')),
          findsOneWidget,
        );
        expect(
          tester.getTopLeft(cmdHeader).dy,
          lessThan(tester.getTopLeft(find.text('Tokens').first).dy),
        );

        // 3. Mover carta com 1 toque via chips de zona em _editCard
        await tester.tap(find.text('Anointed Procession'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('edit_card_zone_maybeboard')),
        );
        await tester.pumpAndSettle();
        expect(
          find.text('Fora da contagem principal (Maybeboard)'),
          findsOneWidget,
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Salvar'));
        await _settleAsync(tester);

        expect(
          find.text('Commander / EDH · 1/100 (+1 Side · +2 Maybe)'),
          findsOneWidget,
        );

        // 4. No gerenciador de categorias, alternar Tokens de volta para "Conta no deck"
        await tester.tap(find.byTooltip('Opções do deck'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Gerenciar categorias'));
        await tester.pumpAndSettle();

        expect(
          find.text('Contam no deck (1/100): Comandante 1 · Deck 0'),
          findsOneWidget,
        );
        expect(
          find.text('Não contam (3): Sideboard 1 · Maybeboard 2'),
          findsOneWidget,
        );
        expect(find.text('Fixada no topo · Conta no deck'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('category-count-toggle-Tokens')),
        );
        await _settleAsync(tester);

        expect(
          find.text('Contam no deck (3/100): Comandante 1 · Deck 2'),
          findsOneWidget,
        );
        expect(
          find.text('Não contam (1): Sideboard 1 · Maybeboard 0'),
          findsOneWidget,
        );

        // Fecha sheet e confirma atualização do AppBar
        await tester.tapAt(const Offset(20, 40));
        await tester.pumpAndSettle();
        expect(
          find.text('Commander / EDH · 3/100 (+1 Side)'),
          findsOneWidget,
        );
      } finally {
        api.close();
        await tester.runAsync(store.close);
      }
    },
  );

  testWidgets(
    'Filtro de cartas reseta busca pelo botão limpar e pelo estado vazio',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      final api = ScryfallClient(cache: store);

      try {
        final deck = (await tester.runAsync(() async {
          final created = await store.createDeck(
            name: 'Filter Reset Deck',
            format: DeckFormat.commander,
          );
          await store.addCardToDeck(
            DeckCard(
              deckId: created.id!,
              scryfallId: 'sol-ring-1',
              name: 'Sol Ring',
              setCode: 'cmm',
              collectorNumber: '410',
              primaryCategory: 'Ramp',
              categories: ['Ramp'],
            ),
          );
          await store.addCardToDeck(
            DeckCard(
              deckId: created.id!,
              scryfallId: 'rhystic-1',
              name: 'Rhystic Study',
              setCode: 'woc',
              collectorNumber: '105',
              primaryCategory: 'Draw',
              categories: ['Draw'],
            ),
          );
          return created;
        }))!;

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
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 60)),
        );
        await tester.pumpAndSettle();

        expect(find.text('Sol Ring'), findsOneWidget);
        expect(find.text('Rhystic Study'), findsOneWidget);
        expect(find.byKey(const Key('deck-filter-clear-button')), findsNothing);

        final filterField = find.widgetWithText(TextField, 'Filtrar cartas');
        await tester.enterText(filterField, 'Sol');
        await tester.pumpAndSettle();

        expect(find.text('Sol Ring'), findsOneWidget);
        expect(find.text('Rhystic Study'), findsNothing);
        expect(
          find.byKey(const Key('deck-filter-clear-button')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('deck-filter-clear-button')));
        await tester.pumpAndSettle();

        final fieldAfterIconClear = tester.widget<TextField>(filterField);
        expect(fieldAfterIconClear.controller?.text, isEmpty);
        expect(find.byKey(const Key('deck-filter-clear-button')), findsNothing);
        expect(find.text('Sol Ring'), findsOneWidget);
        expect(find.text('Rhystic Study'), findsOneWidget);

        await tester.enterText(filterField, 'Inexistente');
        await tester.pumpAndSettle();

        expect(
          find.text('Nenhuma carta encontrada para "Inexistente".'),
          findsOneWidget,
        );
        expect(find.text('Sol Ring'), findsNothing);
        expect(find.text('Rhystic Study'), findsNothing);

        await tester.tap(find.widgetWithText(OutlinedButton, 'Limpar filtro'));
        await tester.pumpAndSettle();

        final fieldAfterEmptyClear = tester.widget<TextField>(filterField);
        expect(fieldAfterEmptyClear.controller?.text, isEmpty);
        expect(find.text('Sol Ring'), findsOneWidget);
        expect(find.text('Rhystic Study'), findsOneWidget);
      } finally {
        api.close();
        await tester.runAsync(store.close);
      }
    },
  );

  testWidgets(
    'Swipe para direita confirma remoção da carta e atualiza contagens',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      final api = ScryfallClient(cache: store);

      try {
        final deck = (await tester.runAsync(() async {
          final created = await store.createDeck(
            name: 'Swipe Remove Deck',
            format: DeckFormat.standard,
          );
          await store.addCardToDeck(
            DeckCard(
              deckId: created.id!,
              scryfallId: 'bolt-1',
              name: 'Lightning Bolt',
              setCode: 'm11',
              collectorNumber: '149',
              quantity: 2,
              primaryCategory: 'Removal',
              categories: ['Removal'],
            ),
          );
          await store.addCardToDeck(
            DeckCard(
              deckId: created.id!,
              scryfallId: 'opt-1',
              name: 'Opt',
              setCode: 'xln',
              collectorNumber: '65',
              quantity: 1,
              primaryCategory: 'Draw',
              categories: ['Draw'],
            ),
          );
          return created;
        }))!;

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
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 60)),
        );
        await tester.pumpAndSettle();

        expect(find.text('Standard · 3/60'), findsOneWidget);

        // Cancela remoção
        await tester.drag(find.text('Lightning Bolt'), const Offset(500, 0));
        await tester.pumpAndSettle();

        expect(find.text('Remover carta?'), findsOneWidget);
        expect(find.textContaining('2x Lightning Bolt'), findsOneWidget);

        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Cancelar'),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Lightning Bolt'), findsOneWidget);
        expect(find.text('Standard · 3/60'), findsOneWidget);

        // Confirma remoção
        await tester.drag(find.text('Lightning Bolt'), const Offset(500, 0));
        await tester.pumpAndSettle();

        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Remover'),
          ),
        );
        await _settleSwipePersistence(tester);

        expect(find.text('Lightning Bolt'), findsNothing);
        expect(find.text('Opt'), findsOneWidget);
        expect(find.text('Standard · 1/60'), findsOneWidget);

        final persisted = await tester.runAsync(
          () => store.deckCards(deck.id!),
        );
        expect(persisted!.map((c) => c.name), ['Opt']);
      } finally {
        api.close();
        await tester.runAsync(store.close);
      }
    },
  );

  testWidgets(
    'Swipe para esquerda move carta para Maybeboard e aba Maybeboard bloqueia swipe para esquerda',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      final api = ScryfallClient(cache: store);

      try {
        final deck = (await tester.runAsync(() async {
          final created = await store.createDeck(
            name: 'Swipe Maybeboard Deck',
            format: DeckFormat.commander,
          );
          await store.addCardToDeck(
            DeckCard(
              deckId: created.id!,
              scryfallId: 'sol-ring-1',
              name: 'Sol Ring',
              setCode: 'cmm',
              collectorNumber: '410',
              primaryCategory: 'Ramp',
              categories: ['Ramp'],
            ),
          );
          await store.addCardToDeck(
            DeckCard(
              deckId: created.id!,
              scryfallId: 'rhystic-1',
              name: 'Rhystic Study',
              setCode: 'woc',
              collectorNumber: '105',
              primaryCategory: 'Draw',
              categories: ['Draw'],
            ),
          );
          return created;
        }))!;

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
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 60)),
        );
        await tester.pumpAndSettle();

        expect(find.text('Commander / EDH · 2/100'), findsOneWidget);

        // Cancela movimentação para Maybeboard
        await tester.drag(find.text('Rhystic Study'), const Offset(-500, 0));
        await tester.pumpAndSettle();

        expect(find.text('Mover para Maybeboard?'), findsOneWidget);
        expect(find.textContaining('1x Rhystic Study'), findsOneWidget);

        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Cancelar'),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Rhystic Study'), findsOneWidget);
        expect(find.text('Commander / EDH · 2/100'), findsOneWidget);

        // Confirma movimentação para Maybeboard
        await tester.drag(find.text('Rhystic Study'), const Offset(-500, 0));
        await tester.pumpAndSettle();

        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Mover'),
          ),
        );
        await _settleSwipePersistence(tester);

        expect(find.text('Rhystic Study'), findsNothing);
        expect(find.text('Sol Ring'), findsOneWidget);
        expect(
          find.text('Commander / EDH · 1/100 (+1 Maybe)'),
          findsOneWidget,
        );

        final persistedAfterMove = await tester.runAsync(
          () => store.deckCards(deck.id!),
        );
        final movedCard = persistedAfterMove!.firstWhere(
          (c) => c.name == 'Rhystic Study',
        );
        expect(movedCard.zone, DeckZone.maybeboard);

        // Vai para aba Maybeboard
        await tester.tap(find.text('Maybeboard'));
        await tester.pumpAndSettle();

        expect(find.text('Rhystic Study'), findsOneWidget);

        // Swipe para esquerda no Maybeboard não aciona mover para Maybeboard
        await tester.drag(find.text('Rhystic Study'), const Offset(-500, 0));
        await tester.pumpAndSettle();

        expect(find.text('Mover para Maybeboard?'), findsNothing);
        expect(find.text('Rhystic Study'), findsOneWidget);

        // Swipe para direita no Maybeboard ainda pergunta para remover
        await tester.drag(find.text('Rhystic Study'), const Offset(500, 0));
        await tester.pumpAndSettle();

        expect(find.text('Remover carta?'), findsOneWidget);
        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Remover'),
          ),
        );
        await _settleSwipePersistence(tester);

        expect(find.text('Rhystic Study'), findsNothing);
        expect(find.text('Commander / EDH · 1/100'), findsOneWidget);
      } finally {
        api.close();
        await tester.runAsync(store.close);
      }
    },
  );
}
