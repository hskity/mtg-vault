import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/domain/card_print.dart';
import 'package:mtg_vault/domain/collection_card.dart';
import 'package:mtg_vault/features/cards/confirmation_screen.dart';
import 'package:mtg_vault/features/shared/card_widgets.dart';

class RecordingStore implements CollectionStore {
  CollectionCard? saved;
  @override
  Future<CollectionCard> add(CollectionCard card) async {
    saved = card;
    return card;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

CardPrint card(List<String> finishes) => CardPrint({
  'id': 'test-print',
  'name': 'Lightning Bolt',
  'set': 'm11',
  'set_name': 'Magic 2011',
  'collector_number': '149',
  'lang': 'en',
  'games': ['paper'],
  'finishes': finishes,
});

void main() {
  testWidgets('Foil inicia desmarcado e grava a escolha explícita', (
    tester,
  ) async {
    final store = RecordingStore();
    await tester.pumpWidget(
      MaterialApp(
        home: ConfirmationScreen(card: card(['nonfoil', 'foil']), store: store),
      ),
    );
    final foil = find.byType(CheckboxListTile);
    await tester.ensureVisible(foil);
    expect(tester.widget<CheckboxListTile>(foil).value, isFalse);
    await tester.tap(foil);
    await tester.pump();
    expect(tester.widget<CheckboxListTile>(foil).value, isTrue);
    final save = find.text('Adicionar à coleção');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(store.saved?.finish, CardFinish.foil);
    expect(store.saved?.scryfallId, 'test-print');
  });

  testWidgets('Impressão somente foil não pode ser salva como nonfoil', (
    tester,
  ) async {
    final store = RecordingStore();
    await tester.pumpWidget(
      MaterialApp(
        home: ConfirmationScreen(card: card(['foil']), store: store),
      ),
    );
    expect(
      tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
      isFalse,
    );
    await tester.scrollUntilVisible(
      find.text('Adicionar à coleção'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await tester.scrollUntilVisible(
      find.byType(CheckboxListTile),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pump();
    await tester.scrollUntilVisible(
      find.text('Adicionar à coleção'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNotNull,
    );
  });

  testWidgets(
    'Lista de versões cabe em 320px e permite ampliar sem selecionar',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var selected = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                PrintOption(
                  card: card(['nonfoil']),
                  onSelect: () => selected = true,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.widget<CardPicture>(find.byType(CardPicture)).width, 100);
      await tester.tap(find.text('Ampliar'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      expect(selected, isFalse);
      await tester.tap(find.text('Fechar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Selecionar'));
      expect(selected, isTrue);
    },
  );
}
