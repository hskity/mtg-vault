import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mtg_vault/core/app_theme.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/domain/collection_card.dart';
import 'package:mtg_vault/domain/deck.dart';
import 'package:mtg_vault/features/decks/deck_builder_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _settleAsync(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 60; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump(const Duration(milliseconds: 50));
    if (find.byType(LinearProgressIndicator).evaluate().isEmpty &&
        find.byType(CircularProgressIndicator).evaluate().isEmpty) {
      break;
    }
  }
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await tester.pumpAndSettle();
}

Map<String, dynamic> _printJson({
  required String id,
  required String name,
  required String setCode,
  required String setName,
  required String collectorNumber,
  String lang = 'en',
  List<String> finishes = const ['nonfoil', 'foil'],
}) => {
  'id': id,
  'name': name,
  'set': setCode,
  'set_name': setName,
  'collector_number': collectorNumber,
  'lang': lang,
  'type_line': 'Artifact',
  'oracle_text': '{T}: Add {C}{C}.',
  'mana_cost': '{1}',
  'cmc': 1.0,
  'games': ['paper'],
  'finishes': finishes,
};

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  testWidgets(
    'DeckBuilderScreen permite edição inline de idioma/acabamento e exibe badge na lista',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      final api = ScryfallClient(
        cache: store,
        client: MockClient((_) async => http.Response('{}', 404)),
      );

      try {
        final deck = (await tester.runAsync(() async {
          final created = await store.createDeck(
            name: 'Print Inline Deck',
            format: DeckFormat.commander,
          );
          await store.addCardToDeck(
            DeckCard(
              deckId: created.id!,
              scryfallId: 'sol-cmm-410',
              name: 'Sol Ring',
              setCode: 'cmm',
              collectorNumber: '410',
              primaryCategory: 'Ramp',
              categories: ['Ramp'],
              cardJson: jsonEncode(
                _printJson(
                  id: 'sol-cmm-410',
                  name: 'Sol Ring',
                  setCode: 'cmm',
                  setName: 'Commander Masters',
                  collectorNumber: '410',
                ),
              ),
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
        await _settleAsync(tester);

        // Carta padrão (en + nonfoil) não exibe badge de impressão na linha
        expect(find.text('Sol Ring'), findsOneWidget);
        expect(find.textContaining('CMM #410'), findsNothing);

        // Abre sheet de edição da carta
        await tester.tap(find.text('Sol Ring'));
        await tester.pumpAndSettle();

        expect(find.text('CMM #410 • EN • Comum'), findsOneWidget);
        expect(find.text('Escolher impressão exata'), findsOneWidget);

        // Altera idioma inline para Português
        await tester.tap(find.byKey(const ValueKey('edit_card_lang_en')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Português').last);
        await tester.pumpAndSettle();

        // Altera acabamento inline para Foil
        await tester.tap(find.widgetWithText(ChoiceChip, 'Foil'));
        await tester.pumpAndSettle();

        expect(find.text('CMM #410 • PT • Foil'), findsOneWidget);

        // Salva e valida persistência e badge na lista
        await tester.tap(find.widgetWithText(FilledButton, 'Salvar'));
        await _settleAsync(tester);

        expect(find.text('CMM #410 • PT • Foil'), findsOneWidget);
        final saved = (await tester.runAsync(
          () => store.deckCards(deck.id!),
        ))!.single;
        expect(saved.language, 'pt');
        expect(saved.finish, CardFinish.foil);
      } finally {
        api.close();
        await tester.runAsync(store.close);
      }
    },
  );

  testWidgets(
    'Escolher impressão exata busca printsOf, filtra acabamentos e persiste edição, idioma e acabamento',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      var calls = 0;
      final api = ScryfallClient(
        cache: store,
        client: MockClient((request) async {
          calls++;
          expect(request.url.path, '/cards/search');
          expect(request.url.queryParameters['q'], '(!"Sol Ring") game:paper');
          return http.Response(
            jsonEncode({
              'data': [
                _printJson(
                  id: 'sol-cmm-410',
                  name: 'Sol Ring',
                  setCode: 'cmm',
                  setName: 'Commander Masters',
                  collectorNumber: '410',
                  lang: 'en',
                  finishes: ['nonfoil', 'foil'],
                ),
                _printJson(
                  id: 'sol-cmr-332',
                  name: 'Sol Ring',
                  setCode: 'cmr',
                  setName: 'Commander Legends',
                  collectorNumber: '332',
                  lang: 'ja',
                  finishes: ['nonfoil', 'etched'],
                ),
              ],
              'has_more': false,
            }),
            200,
          );
        }),
      );

      try {
        final deck = (await tester.runAsync(() async {
          final created = await store.createDeck(
            name: 'Exact Print Deck',
            format: DeckFormat.commander,
          );
          await store.addCardToDeck(
            DeckCard(
              deckId: created.id!,
              scryfallId: 'sol-cmm-410',
              name: 'Sol Ring',
              setCode: 'cmm',
              collectorNumber: '410',
              primaryCategory: 'Ramp',
              categories: ['Ramp'],
              cardJson: jsonEncode(
                _printJson(
                  id: 'sol-cmm-410',
                  name: 'Sol Ring',
                  setCode: 'cmm',
                  setName: 'Commander Masters',
                  collectorNumber: '410',
                ),
              ),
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
        await _settleAsync(tester);

        await tester.tap(find.text('Sol Ring'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Escolher impressão exata'));
        await _settleAsync(tester);

        expect(calls, 1);
        expect(find.text('Commander Masters'), findsOneWidget);
        expect(find.text('Commander Legends'), findsOneWidget);

        // Seleciona a impressão CMR #332 (JA, nonfoil/etched)
        await tester.tap(find.text('Commander Legends'));
        await tester.pumpAndSettle();

        // Foil não está em print.finishes -> apenas Comum e Etched foil aparecem
        expect(find.widgetWithText(ChoiceChip, 'Comum'), findsOneWidget);
        expect(find.widgetWithText(ChoiceChip, 'Etched foil'), findsOneWidget);
        expect(find.widgetWithText(ChoiceChip, 'Foil'), findsNothing);

        await tester.tap(find.widgetWithText(ChoiceChip, 'Etched foil'));
        await tester.pumpAndSettle();

        expect(find.text('CMR #332 • JA • Etched foil'), findsOneWidget);

        // Aplica impressão exata
        await tester.tap(find.text('Aplicar impressão'));
        await _settleAsync(tester);

        // Bottom sheet reflete nova impressão imediatamente
        expect(find.text('CMR #332 • JA • Etched foil'), findsOneWidget);

        // Salva/fecha bottom sheet e valida lista + banco
        await tester.tap(find.widgetWithText(FilledButton, 'Salvar'));
        await _settleAsync(tester);

        expect(find.text('CMR #332 • JA • Etched foil'), findsOneWidget);
        final updated = (await tester.runAsync(
          () => store.deckCards(deck.id!),
        ))!.single;
        expect(updated.scryfallId, 'sol-cmr-332');
        expect(updated.setCode, 'cmr');
        expect(updated.collectorNumber, '332');
        expect(updated.language, 'ja');
        expect(updated.finish, CardFinish.etched);
      } finally {
        api.close();
        await tester.runAsync(store.close);
      }
    },
  );

  testWidgets(
    'Seletor de impressão exata trata erro do Scryfall com retry e fallback manual',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      var attempt = 0;
      final api = ScryfallClient(
        cache: store,
        client: MockClient((request) async {
          attempt++;
          if (attempt == 1) {
            return http.Response('{}', 503);
          }
          return http.Response(
            jsonEncode({
              'data': [
                _printJson(
                  id: 'sol-cmm-410',
                  name: 'Sol Ring',
                  setCode: 'cmm',
                  setName: 'Commander Masters',
                  collectorNumber: '410',
                  lang: 'en',
                  finishes: ['nonfoil', 'foil'],
                ),
              ],
              'has_more': false,
            }),
            200,
          );
        }),
      );

      try {
        final deck = (await tester.runAsync(() async {
          final created = await store.createDeck(name: 'Fallback Deck');
          await store.addCardToDeck(
            DeckCard(
              deckId: created.id!,
              scryfallId: 'sol-cmm-410',
              name: 'Sol Ring',
              setCode: 'cmm',
              collectorNumber: '410',
              primaryCategory: 'Ramp',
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
        await _settleAsync(tester);

        await tester.tap(find.text('Sol Ring'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Escolher impressão exata'));
        await _settleAsync(tester);

        // Mostra erro, botão de retry e fallback manual
        expect(find.textContaining('Scryfall retornou erro 503'), findsOneWidget);
        expect(find.text('Tentar novamente'), findsOneWidget);
        expect(find.text('Buscar manualmente'), findsWidgets);

        await tester.tap(find.text('Tentar novamente'));
        await _settleAsync(tester);

        expect(find.text('Commander Masters'), findsOneWidget);
      } finally {
        api.close();
        await tester.runAsync(store.close);
      }
    },
  );
}
