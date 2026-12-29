import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/domain/card_print.dart';
import 'package:mtg_vault/domain/collection_card.dart';
import 'package:mtg_vault/domain/deck.dart';
import 'package:mtg_vault/domain/scan_draft.dart';
import 'package:mtg_vault/features/scanner/session_review_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'recognition_test.dart' show FakeApi, fixture;

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  ScanDraft readyDraft(String id, {String name = 'Sol Ring'}) => ScanDraft(
    id: id,
    candidates: [fixture(id, 'cmm')],
    selected: CardPrint({
      ...fixture(id, 'cmm').raw,
      'name': name,
      'type_line': 'Artifact',
      'oracle_text': '{T}: Add {C}{C}.',
      'finishes': ['nonfoil'],
    }),
    date: DateTime.utc(2026),
    identity: ['print:$id'],
    language: 'en',
    condition: CardCondition.nm,
  );

  testWidgets(
    'SessionReviewScreen allows creating a new deck directly from Salvar em Deck',
    (tester) async {
      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      addTearDown(() async => tester.runAsync(store.close));

      final draft = readyDraft('sol-1');
      await tester.runAsync(() => store.saveScanDraft(draft));

      final api = FakeApi();
      addTearDown(api.close);

      int? poppedCount;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    poppedCount = await Navigator.push<int>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => SessionReviewScreen(
                          store: store,
                          api: api,
                          drafts: [draft],
                        ),
                      ),
                    );
                  },
                  child: const Text('Abrir Revisão'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Abrir Revisão'));
      await tester.pumpAndSettle();

      expect(find.text('Salvar em Deck'), findsOneWidget);
      expect(find.text('Salvar na Coleção'), findsOneWidget);
      expect(find.text('Confirmar e adicionar 1 cartas'), findsNothing);

      await tester.tap(find.text('Salvar em Deck'));
      for (var i = 0;
          i < 30 &&
              find.text('Para qual deck deseja enviar?').evaluate().isEmpty;
          i++) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
      }
      await tester.pumpAndSettle();

      expect(find.text('Para qual deck deseja enviar?'), findsOneWidget);
      await tester.tap(find.text('Criar novo deck'));
      await tester.pumpAndSettle();

      expect(find.text('Novo Deck'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'Nome do deck'),
        'Artifact Ramp',
      );
      await tester.tap(find.text('Criar'));
      for (var i = 0; i < 40 && poppedCount == null; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
      }
      await tester.pumpAndSettle();

      expect(poppedCount, 1);

      final decks = await tester.runAsync(store.decks);
      expect(decks, hasLength(1));
      expect(decks!.single.name, 'Artifact Ramp');

      final deckCards = await tester.runAsync(
        () => store.deckCards(decks.single.id!),
      );
      expect(deckCards, hasLength(1));
      expect(deckCards!.single.name, 'Sol Ring');
    },
  );

  testWidgets(
    'SessionReviewScreen hides Salvar em Deck when targetDeckId is set and disables both buttons when pending',
    (tester) async {
      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      addTearDown(() async => tester.runAsync(store.close));
      final api = FakeApi();
      addTearDown(api.close);

      final pending = readyDraft('pending-1')..inferred = true;

      await tester.pumpWidget(
        MaterialApp(
          home: SessionReviewScreen(
            store: store,
            api: api,
            drafts: [pending],
          ),
        ),
      );
      await tester.pumpAndSettle();

      final deckBtn = find.widgetWithText(
        OutlinedButton,
        'Salvar em Deck',
      );
      expect(deckBtn, findsOneWidget);
      expect(tester.widget<OutlinedButton>(deckBtn).onPressed, isNull);
      final collectionBtn = find.widgetWithText(
        FilledButton,
        'Salvar na Coleção',
      );
      expect(collectionBtn, findsOneWidget);
      expect(tester.widget<FilledButton>(collectionBtn).onPressed, isNull);

      await tester.pumpWidget(
        MaterialApp(
          home: SessionReviewScreen(
            store: store,
            api: api,
            drafts: [readyDraft('ready-1')],
            targetDeckId: 42,
            targetDeckZone: DeckZone.mainboard,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Salvar em Deck'), findsNothing);
      expect(find.text('Salvar na Coleção'), findsNothing);
      expect(find.text('Confirmar e adicionar 1 cartas'), findsOneWidget);
    },
  );

  testWidgets(
    'SessionReviewScreen allows adding scanned cards to an existing deck via Salvar em Deck',
    (tester) async {
      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      addTearDown(() async => tester.runAsync(store.close));

      final existingDeck = (await tester.runAsync(
        () => store.createDeck(name: 'Eldrazi Ramp', format: DeckFormat.commander),
      ))!;
      final draft = readyDraft('sol-2');
      await tester.runAsync(() => store.saveScanDraft(draft));

      final api = FakeApi();
      addTearDown(api.close);

      int? poppedCount;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    poppedCount = await Navigator.push<int>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => SessionReviewScreen(
                          store: store,
                          api: api,
                          drafts: [draft],
                        ),
                      ),
                    );
                  },
                  child: const Text('Abrir Revisão'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Abrir Revisão'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Salvar em Deck'));
      for (var i = 0;
          i < 30 && find.text('Eldrazi Ramp').evaluate().isEmpty;
          i++) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
      }
      await tester.pumpAndSettle();

      await tester.tap(find.text('Eldrazi Ramp'));
      for (var i = 0; i < 40 && poppedCount == null; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
      }
      await tester.pumpAndSettle();

      expect(poppedCount, 1);
      final deckCards = await tester.runAsync(
        () => store.deckCards(existingDeck.id!),
      );
      expect(deckCards, hasLength(1));
      expect(deckCards!.single.name, 'Sol Ring');
    },
  );

  testWidgets(
    'SessionReviewScreen opens collection picker directly from Salvar na Coleção',
    (tester) async {
      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      addTearDown(() async => tester.runAsync(store.close));

      final folder = (await tester.runAsync(
        () => store.createCollection('Fichário Principal'),
      ))!;
      final draft = readyDraft('sol-3');
      await tester.runAsync(() => store.saveScanDraft(draft));

      final api = FakeApi();
      addTearDown(api.close);

      int? poppedCount;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    poppedCount = await Navigator.push<int>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => SessionReviewScreen(
                          store: store,
                          api: api,
                          drafts: [draft],
                        ),
                      ),
                    );
                  },
                  child: const Text('Abrir Revisão'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Abrir Revisão'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Salvar na Coleção'));
      for (var i = 0;
          i < 30 &&
              find.text('Em qual coleção deseja salvar?').evaluate().isEmpty;
          i++) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
      }
      await tester.pumpAndSettle();

      expect(find.text('Em qual coleção deseja salvar?'), findsOneWidget);
      expect(find.text('Salvar em uma Coleção'), findsNothing);
      await tester.tap(find.text('Fichário Principal'));
      for (var i = 0; i < 40 && poppedCount == null; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
      }
      await tester.pumpAndSettle();

      expect(poppedCount, 1);
      final cards = await tester.runAsync(
        () => store.list(collectionId: folder.id),
      );
      expect(cards, hasLength(1));
      expect(cards!.single.name, 'Sol Ring');
    },
  );
}
