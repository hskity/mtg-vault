import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mtg_vault/core/app_theme.dart';
import 'package:mtg_vault/data/api_cache.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/data/sync_client.dart';
import 'package:mtg_vault/data/trade_client.dart';
import 'package:mtg_vault/domain/collection_card.dart';
import 'package:mtg_vault/domain/deck.dart';
import 'package:mtg_vault/domain/price_service.dart';
import 'package:mtg_vault/features/decks/deck_stats_view.dart';
import 'package:mtg_vault/features/decks/decks_screen.dart';
import 'package:mtg_vault/features/trades/public_trade_binder_screen.dart';
import 'package:mtg_vault/features/trades/trade_hub_screen.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _drain(WidgetTester tester, [int ms = 30]) async {
  await tester.pump();
  for (var i = 0; i < 40; i++) {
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

Map<String, dynamic> _cardJson({
  required String id,
  required String name,
  required String setCode,
  required String collectorNumber,
  String typeLine = 'Artifact',
  String? usdPrice,
}) => {
  'id': id,
  'oracle_id':
      '00000000-0000-0000-0000-${id.replaceAll('-', '').padRight(12, '0').substring(0, 12)}',
  'name': name,
  'set': setCode,
  'set_name': setCode.toUpperCase(),
  'collector_number': collectorNumber,
  'lang': 'en',
  'type_line': typeLine,
  'oracle_text': '',
  'mana_cost': '{1}',
  'cmc': 1.0,
  'colors': const <String>[],
  'color_identity': const <String>[],
  'games': const ['paper'],
  'finishes': const ['nonfoil'],
  if (usdPrice != null) 'prices': {'usd': usdPrice},
};

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('Item 1.5 — Faltantes p/ LigaMagic, DeckStatsView e DecksScreen rica', () {
    test(
      'PriceService.formatMissingLigaMagicDeckList desconta coleção sem contar cópias duas vezes e ignora side/maybe',
      () {
        final cards = [
          DeckCard(
            deckId: 1,
            scryfallId: 'cmdr-1',
            name: "Atraxa, Praetors' Voice",
            setCode: 'cmm',
            collectorNumber: '1',
            zone: DeckZone.commander,
            quantity: 1,
          ),
          DeckCard(
            deckId: 1,
            scryfallId: 'bolt-1',
            name: 'Lightning Bolt',
            setCode: 'm11',
            collectorNumber: '149',
            zone: DeckZone.mainboard,
            quantity: 2,
          ),
          DeckCard(
            deckId: 1,
            scryfallId: 'bolt-2',
            name: 'Lightning Bolt',
            setCode: '2x2',
            collectorNumber: '117',
            zone: DeckZone.mainboard,
            quantity: 2,
          ),
          DeckCard(
            deckId: 1,
            scryfallId: 'sol-1',
            name: 'Sol Ring',
            setCode: 'cmm',
            collectorNumber: '410',
            zone: DeckZone.mainboard,
            quantity: 1,
          ),
          DeckCard(
            deckId: 1,
            scryfallId: 'rip-1',
            name: 'Rest in Peace',
            setCode: 'rtr',
            collectorNumber: '18',
            zone: DeckZone.sideboard,
            quantity: 2,
          ),
        ];

        final missingText = PriceService.formatMissingLigaMagicDeckList(
          cards,
          const {
            'lightning bolt': 3,
            'sol ring': 2,
          },
        );

        expect(
          missingText,
          "1 Atraxa, Praetors' Voice\n1 Lightning Bolt",
        );
      },
    );

    testWidgets(
      'DeckStatsView exibe custo das faltantes (US\$ e R\$) e copia apenas faltantes p/ LigaMagic',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        String? copiedText;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
              if (call.method == 'Clipboard.setData') {
                copiedText = (call.arguments as Map)['text'] as String?;
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });

        final now = DateTime.now().toUtc();
        final deck = Deck(
          id: 10,
          name: 'Missing Cost Deck',
          format: DeckFormat.commander,
          createdAt: now,
          updatedAt: now,
        );
        final cards = [
          DeckCard(
            id: 1,
            deckId: 10,
            scryfallId: '11111111-1111-1111-1111-111111111111',
            name: "Atraxa, Praetors' Voice",
            setCode: 'cmm',
            collectorNumber: '1',
            zone: DeckZone.commander,
            primaryCategory: 'Commander',
            quantity: 1,
            cardJson: jsonEncode(
              _cardJson(
                id: '11111111-1111-1111-1111-111111111111',
                name: "Atraxa, Praetors' Voice",
                setCode: 'cmm',
                collectorNumber: '1',
                typeLine: 'Legendary Creature',
                usdPrice: '12.00',
              ),
            ),
          ),
          DeckCard(
            id: 2,
            deckId: 10,
            scryfallId: '22222222-2222-2222-2222-222222222222',
            name: 'Arcane Signet',
            setCode: 'cmm',
            collectorNumber: '367',
            zone: DeckZone.mainboard,
            primaryCategory: 'Ramp',
            quantity: 2,
            cardJson: jsonEncode(
              _cardJson(
                id: '22222222-2222-2222-2222-222222222222',
                name: 'Arcane Signet',
                setCode: 'cmm',
                collectorNumber: '367',
                usdPrice: '1.50',
              ),
            ),
          ),
          DeckCard(
            id: 3,
            deckId: 10,
            scryfallId: '33333333-3333-3333-3333-333333333333',
            name: 'Sol Ring',
            setCode: 'cmm',
            collectorNumber: '410',
            zone: DeckZone.mainboard,
            primaryCategory: 'Ramp',
            quantity: 1,
            cardJson: jsonEncode(
              _cardJson(
                id: '33333333-3333-3333-3333-333333333333',
                name: 'Sol Ring',
                setCode: 'cmm',
                collectorNumber: '410',
                usdPrice: '2.00',
              ),
            ),
          ),
        ];

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: Scaffold(
              body: DeckStatsView(
                deck: deck,
                cards: cards,
                // Own 1 Sol Ring + 1 Arcane Signet -> missing 1 Atraxa ($12) + 1 Arcane Signet ($1.50) = $13.50 (R$ 67,50 at 5.00)
                ownedByName: const {'sol ring': 1, 'arcane signet': 1},
                fxRate: FxRateSnapshot(usdToBrl: 5.0, fetchedAt: now),
                currency: DisplayCurrency.usd,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final missingSection = find.byKey(
          const Key('deck-stats-missing-cost-section'),
        );
        expect(missingSection, findsOneWidget);
        expect(
          find.descendant(
            of: missingSection,
            matching: find.text('Custo para completar (2 faltantes)'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: missingSection,
            matching: find.textContaining('US\$ 13.50'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: missingSection,
            matching: find.textContaining('≈ R\$ 67,50'),
          ),
          findsOneWidget,
        );

        final copyMissingBtn = find.byKey(
          const Key('deck-stats-copy-missing-ligamagic'),
        );
        await tester.ensureVisible(copyMissingBtn);
        await tester.tap(copyMissingBtn);
        await tester.pumpAndSettle();

        expect(copiedText, "1 Atraxa, Praetors' Voice\n1 Arcane Signet");
        expect(
          find.text(
            'Lista de 2 cartas faltantes copiada no padrão LigaMagic!',
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'DecksScreen exibe posse na coleção, valor, busca por nome/comandante/tag e ordenação',
      (tester) async {
        tester.view.physicalSize = const Size(430, 932);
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

        try {
          await tester.runAsync(() async {
            await store.add(
              CollectionCard(
                scryfallId: 'sol-ring-1',
                name: 'Sol Ring',
                setName: 'CMM',
                setCode: 'cmm',
                collectorNumber: '410',
                language: 'en',
                finish: CardFinish.nonfoil,
                quantity: 1,
                dateAdded: DateTime.utc(2026, 1, 1),
              ),
            );
            await store.add(
              CollectionCard(
                scryfallId: 'atraxa-1',
                name: "Atraxa, Praetors' Voice",
                setName: 'CMM',
                setCode: 'cmm',
                collectorNumber: '1',
                language: 'en',
                finish: CardFinish.nonfoil,
                quantity: 1,
                dateAdded: DateTime.utc(2026, 1, 1),
              ),
            );

            // Deck 1: Alpha Burn -> 1/2 owned (50%), $10.00
            final alpha = await store.createDeck(
              name: 'Alpha Burn',
              format: DeckFormat.modern,
              tags: const ['Aggro'],
            );
            await store.addCardToDeck(
              DeckCard(
                deckId: alpha.id!,
                scryfallId: 'sol-ring-1',
                name: 'Sol Ring',
                setCode: 'cmm',
                collectorNumber: '410',
                quantity: 1,
                cardJson: jsonEncode(
                  _cardJson(
                    id: 'sol-ring-1',
                    name: 'Sol Ring',
                    setCode: 'cmm',
                    collectorNumber: '410',
                    usdPrice: '4.00',
                  ),
                ),
              ),
            );
            await store.addCardToDeck(
              DeckCard(
                deckId: alpha.id!,
                scryfallId: 'bolt-1',
                name: 'Lightning Bolt',
                setCode: 'm11',
                collectorNumber: '149',
                quantity: 1,
                cardJson: jsonEncode(
                  _cardJson(
                    id: 'bolt-1',
                    name: 'Lightning Bolt',
                    setCode: 'm11',
                    collectorNumber: '149',
                    usdPrice: '6.00',
                  ),
                ),
              ),
            );

            // Deck 2: Beta Atraxa -> 1/1 owned (100%), $40.00
            final beta = await store.createDeck(
              name: 'Beta List',
              format: DeckFormat.commander,
              tags: const ['Counters'],
            );
            await store.addCardToDeck(
              DeckCard(
                deckId: beta.id!,
                scryfallId: 'atraxa-1',
                name: "Atraxa, Praetors' Voice",
                setCode: 'cmm',
                collectorNumber: '1',
                zone: DeckZone.commander,
                primaryCategory: 'Commander',
                quantity: 1,
                cardJson: jsonEncode(
                  _cardJson(
                    id: 'atraxa-1',
                    name: "Atraxa, Praetors' Voice",
                    setCode: 'cmm',
                    collectorNumber: '1',
                    typeLine: 'Legendary Creature',
                    usdPrice: '40.00',
                  ),
                ),
              ),
            );

            // Deck 3: Gamma Budget -> 0/2 owned (0%), $2.00
            final gamma = await store.createDeck(
              name: 'Gamma Budget',
              format: DeckFormat.commander,
              tags: const ['Spellslinger'],
            );
            await store.addCardToDeck(
              DeckCard(
                deckId: gamma.id!,
                scryfallId: 'talrand-1',
                name: 'Talrand, Sky Summoner',
                setCode: 'c20',
                collectorNumber: '1',
                zone: DeckZone.commander,
                primaryCategory: 'Commander',
                quantity: 1,
                cardJson: jsonEncode(
                  _cardJson(
                    id: 'talrand-1',
                    name: 'Talrand, Sky Summoner',
                    setCode: 'c20',
                    collectorNumber: '1',
                    typeLine: 'Legendary Creature',
                    usdPrice: '1.00',
                  ),
                ),
              ),
            );
            await store.addCardToDeck(
              DeckCard(
                deckId: gamma.id!,
                scryfallId: 'opt-1',
                name: 'Opt',
                setCode: 'xln',
                collectorNumber: '65',
                quantity: 1,
                cardJson: jsonEncode(
                  _cardJson(
                    id: 'opt-1',
                    name: 'Opt',
                    setCode: 'xln',
                    collectorNumber: '65',
                    usdPrice: '1.00',
                  ),
                ),
              ),
            );
          });

          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.dark,
              home: DecksScreen(store: store, api: api),
            ),
          );
          await _drain(tester);

          expect(find.text('1/2 na coleção'), findsOneWidget);
          expect(find.text('100% na coleção'), findsOneWidget);
          expect(find.text('0/2 na coleção'), findsOneWidget);
          expect(find.text('US\$ 40.00'), findsOneWidget);

          // Sort by Maior valor -> Beta List ($40) -> Alpha Burn ($10) -> Gamma Budget ($2)
          await tester.tap(find.byKey(const Key('decks-sort-dropdown')));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Maior valor').last);
          await tester.pumpAndSettle();

          final yBetaVal = tester.getTopLeft(find.text('Beta List')).dy;
          final yAlphaVal = tester.getTopLeft(find.text('Alpha Burn')).dy;
          final yGammaVal = tester.getTopLeft(find.text('Gamma Budget')).dy;
          expect(yBetaVal, lessThan(yAlphaVal));
          expect(yAlphaVal, lessThan(yGammaVal));

          // Sort by Mais completos -> Beta List (100%) -> Alpha Burn (50%) -> Gamma Budget (0%)
          await tester.tap(find.byKey(const Key('decks-sort-dropdown')));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Mais completos').last);
          await tester.pumpAndSettle();
          expect(
            tester.getTopLeft(find.text('Beta List')).dy,
            lessThan(tester.getTopLeft(find.text('Alpha Burn')).dy),
          );

          // Sort by Nome -> Alpha Burn -> Beta List -> Gamma Budget
          await tester.tap(find.byKey(const Key('decks-sort-dropdown')));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Nome').last);
          await tester.pumpAndSettle();
          expect(
            tester.getTopLeft(find.text('Alpha Burn')).dy,
            lessThan(tester.getTopLeft(find.text('Beta List')).dy),
          );

          // Filter by commander name
          await tester.enterText(
            find.byKey(const Key('decks-search-field')),
            'Atraxa',
          );
          await tester.pumpAndSettle();
          expect(find.text('Beta List'), findsOneWidget);
          expect(find.text('Alpha Burn'), findsNothing);

          // Filter by tag
          await tester.enterText(
            find.byKey(const Key('decks-search-field')),
            'Spellslinger',
          );
          await tester.pumpAndSettle();
          expect(find.text('Gamma Budget'), findsOneWidget);
          expect(find.text('Beta List'), findsNothing);
        } finally {
          api.close();
          await tester.runAsync(store.close);
        }
      },
    );
  });

  group('Item 1.3 — Carrinho de Troca, Trade Balancer, QR Code e UI Otimista', () {
    testWidgets(
      'PublicTradeBinderScreen: carrinho multi-carta, Trade Balancer, persistência de visitante e ordenação',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        String? copiedSummary;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
              if (call.method == 'Clipboard.setData') {
                copiedSummary = (call.arguments as Map)['text'] as String?;
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });

        final store = (await tester.runAsync(
          () => CollectionStore.open(databasePath: inMemoryDatabasePath),
        ))!;

        final haveItems = [
          {
            'id': 'have-1',
            'scryfall_id': 'rhystic-1',
            'name': 'Rhystic Study',
            'set_code': 'pcy',
            'set_name': 'Prophecy',
            'collector_number': '45',
            'language': 'en',
            'finish': 'nonfoil',
            'quantity': 1,
            'unit_price_usd': 40.0,
          },
          {
            'id': 'have-2',
            'scryfall_id': 'sol-1',
            'name': 'Sol Ring',
            'set_code': 'cmm',
            'set_name': 'Commander Masters',
            'collector_number': '410',
            'language': 'en',
            'finish': 'nonfoil',
            'quantity': 2,
            'unit_price_usd': 2.5,
          },
        ];
        final wantItems = [
          {
            'id': 'want-1',
            'scryfall_id': 'tutor-1',
            'name': 'Demonic Tutor',
            'set_code': 'cmm',
            'set_name': 'Commander Masters',
            'collector_number': '150',
            'language': 'en',
            'finish': 'nonfoil',
            'quantity': 1,
            'unit_price_usd': 35.0,
          },
        ];

        final postedInterests = <Map<String, dynamic>>[];
        var nextId = 100;
        final mockHttp = MockClient((request) async {
          if (request.method == 'GET' &&
              request.url.path == '/trades/public/CART123') {
            return http.Response(
              jsonEncode({
                'owner_username': 'skity',
                'share_code': 'CART123',
                'display_name': 'Henrique',
                'bio': 'Trocas SP',
                'have': haveItems,
                'want': wantItems,
                'updated_at': 1000,
              }),
              200,
            );
          }
          if (request.method == 'POST' &&
              request.url.path == '/trades/public/CART123/interest') {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            postedInterests.add(body);
            final allItems = [...haveItems, ...wantItems];
            final card = allItems.firstWhere(
              (c) => c['id'] == body['item_id'],
            );
            return http.Response(
              jsonEncode({
                'ok': true,
                'interest': {
                  'id': nextId++,
                  'share_code': 'CART123',
                  'list_type': body['list_type'],
                  'item_id': body['item_id'],
                  'card': card,
                  'quantity': body['quantity'],
                  'requester_name': body['requester_name'],
                  'requester_username': null,
                  'contact': body['contact'] ?? '',
                  'message': body['message'] ?? '',
                  'status': 'pending',
                  'created_at': 1001,
                  'resolved_at': null,
                },
              }),
              201,
            );
          }
          return http.Response('{}', 404);
        });

        final tradeClient = TradeClient(store: store, client: mockHttp);
        final syncClient = SyncClient(store: store, client: mockHttp);

        try {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.dark,
              home: PublicTradeBinderScreen(
                store: store,
                shareCode: 'CART123',
                serverUrl: 'http://127.0.0.1:8090',
                tradeClient: tradeClient,
                syncClient: syncClient,
                httpClient: mockHttp,
              ),
            ),
          );
          await _drain(tester);

          // Search and sort selector always available
          expect(find.byKey(const Key('public-trade-sort')), findsOneWidget);

          // Add 2 cards from Have
          await tester.tap(
            find.byKey(const Key('public-trade-cart-toggle-have-have-1')),
          );
          await tester.tap(
            find.byKey(const Key('public-trade-cart-toggle-have-have-2')),
          );
          await tester.pumpAndSettle();

          // Switch to Want tab and add 1 card from Want
          await tester.tap(find.text('Want (1)'));
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const Key('public-trade-cart-toggle-want-want-1')),
          );
          await tester.pumpAndSettle();

          // Trade Balancer bar appears with ask $42.50, offer $35.00, diff -$7.50
          final balancerBar = find.byKey(
            const Key('public-trade-balancer-bar'),
          );
          expect(balancerBar, findsOneWidget);
          expect(
            find.descendant(
              of: balancerBar,
              matching: find.textContaining(
                'Você pede: US\$ 42.50 · Oferece: US\$ 35.00 · Dif: -US\$ 7.50',
              ),
            ),
            findsOneWidget,
          );
          expect(find.text('Enviar proposta (3)'), findsOneWidget);

          // Open proposal sheet
          await tester.tap(find.byKey(const Key('public-trade-cart-open')));
          await tester.pumpAndSettle();

          await tester.enterText(
            find.byKey(const Key('trade-cart-name')),
            'Marina',
          );
          await tester.enterText(
            find.byKey(const Key('trade-cart-contact')),
            'WhatsApp 11 99999-0000',
          );
          await tester.enterText(
            find.byKey(const Key('trade-cart-message')),
            'Fechamos sexta!',
          );

          // Copy WhatsApp summary
          await tester.tap(find.byKey(const Key('trade-cart-copy-whatsapp')));
          await tester.pumpAndSettle();
          expect(copiedSummary, contains('Rhystic Study'));
          expect(copiedSummary, contains('Demonic Tutor'));
          expect(copiedSummary, contains('Trade Balancer'));

          // Submit multi-card proposal
          await tester.tap(find.byKey(const Key('trade-cart-submit')));
          await _drain(tester);

          expect(postedInterests, hasLength(3));
          expect(
            postedInterests.every(
              (p) =>
                  p['requester_name'] == 'Marina' &&
                  p['contact'] == 'WhatsApp 11 99999-0000',
            ),
            isTrue,
          );
          expect(find.byKey(const Key('public-trade-balancer-bar')), findsNothing);
          expect(find.text('Enviado'), findsOneWidget);

          // Switch back to Have tab: both items marked 'Enviado' and profile pre-filled on single dialog
          await tester.tap(find.text('Have (2)'));
          await tester.pumpAndSettle();
          expect(find.text('Enviado'), findsNWidgets(2));

          await tester.tap(find.byKey(const Key('public-trade-action-have-1')));
          await tester.pumpAndSettle();
          final nameField = tester.widget<TextFormField>(
            find.byKey(const Key('trade-interest-name')),
          );
          final contactField = tester.widget<TextFormField>(
            find.byKey(const Key('trade-interest-contact')),
          );
          expect(nameField.initialValue, 'Marina');
          expect(contactField.initialValue, 'WhatsApp 11 99999-0000');
          expect(tester.takeException(), isNull);
        } finally {
          await tester.runAsync(store.close);
        }
      },
    );

    testWidgets(
      'TradeHubScreen: QR Code no compartilhamento, resumo WhatsApp e UI otimista no + / -',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        String? copiedSummary;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
              if (call.method == 'Clipboard.setData') {
                copiedSummary = (call.arguments as Map)['text'] as String?;
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });

        final store = (await tester.runAsync(
          () => CollectionStore.open(databasePath: inMemoryDatabasePath),
        ))!;
        final api = ScryfallClient(
          cache: store,
          client: MockClient((_) async => http.Response('{}', 404)),
        );

        final binderState = {
          'owner_username': 'skity',
          'share_code': 'QR777',
          'display_name': 'Henrique',
          'bio': 'Trocas SP',
          'have': [
            {
              'id': 'have-1',
              'scryfall_id': 'sol-1',
              'name': 'Sol Ring',
              'set_code': 'cmm',
              'set_name': 'Commander Masters',
              'collector_number': '410',
              'language': 'en',
              'finish': 'nonfoil',
              'quantity': 1,
              'unit_price_usd': 2.5,
            },
          ],
          'want': const <Map<String, dynamic>>[],
          'updated_at': 1000,
          'pending_count': 0,
        };

        Completer<void>? putGate;
        final putQuantities = <int>[];

        final mockHttp = MockClient((request) async {
          if (request.method == 'GET' && request.url.path == '/trades/me') {
            return http.Response(jsonEncode(binderState), 200);
          }
          if (request.method == 'GET' && request.url.path == '/trades/inbox') {
            return http.Response(
              jsonEncode({'interests': const [], 'pending_count': 0}),
              200,
            );
          }
          if (request.method == 'PUT' && request.url.path == '/trades/me') {
            final gate = putGate;
            if (gate != null && !gate.isCompleted) {
              await gate.future;
            }
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final have = (body['have'] as List).cast<Map<String, dynamic>>();
            putQuantities.add((have.first['quantity'] as num).toInt());
            binderState['have'] = have;
            return http.Response(jsonEncode(binderState), 200);
          }
          return http.Response('{}', 404);
        });

        try {
          await tester.runAsync(() async {
            await store.writeCache(
              SyncClient.sessionCacheKey,
              CacheEntry(
                jsonEncode(
                  const SyncSession(
                    serverUrl: 'http://127.0.0.1:8090',
                    username: 'skity',
                    token: 'tok-qr',
                  ).toJson(),
                ),
                DateTime.utc(2099),
              ),
            );
          });

          final syncClient = SyncClient(store: store, client: mockHttp);
          final tradeClient = TradeClient(store: store, client: mockHttp);

          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.dark,
              home: TradeHubScreen(
                store: store,
                api: api,
                syncClient: syncClient,
                tradeClient: tradeClient,
              ),
            ),
          );
          await _drain(tester);

          // 1. Open share sheet and verify QR code + WhatsApp summary
          await tester.tap(find.text('Compartilhar'));
          await tester.pumpAndSettle();

          expect(find.byKey(const Key('trade-share-qr')), findsOneWidget);
          expect(find.byType(QrImageView), findsOneWidget);

          await tester.tap(
            find.byKey(const Key('trade-share-whatsapp-summary')),
          );
          await tester.pumpAndSettle();
          expect(copiedSummary, contains('QR777'));
          expect(copiedSummary, contains('Sol Ring'));

          // 2. Optimistic UI on + / - while PUT /trades/me is still in flight
          putGate = Completer<void>();
          await tester.tap(find.byKey(const Key('trade-item-inc-have-have-1')));
          await tester.pump();

          // Immediately reflects 2× without blocking the UI with LinearProgressIndicator
          expect(find.text('2×'), findsOneWidget);
          expect(find.byType(LinearProgressIndicator), findsNothing);

          putGate.complete();
          await _drain(tester);
          expect(putQuantities, [2]);
          expect(find.text('2×'), findsOneWidget);

          // Decrement 2 -> 1 optimistically
          await tester.tap(find.byKey(const Key('trade-item-dec-have-have-1')));
          await tester.pump();
          expect(find.text('1×'), findsOneWidget);
          await _drain(tester);
          expect(putQuantities, [2, 1]);
          expect(tester.takeException(), isNull);
        } finally {
          api.close();
          await tester.runAsync(store.close);
        }
      },
    );
  });
}
