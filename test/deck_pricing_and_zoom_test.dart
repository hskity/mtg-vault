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
import 'package:mtg_vault/domain/deck.dart';
import 'package:mtg_vault/domain/deck_external_sync.dart';
import 'package:mtg_vault/domain/edhrec_service.dart';
import 'package:mtg_vault/domain/price_service.dart';
import 'package:mtg_vault/features/decks/deck_builder_screen.dart';
import 'package:mtg_vault/features/decks/deck_stats_view.dart';
import 'package:mtg_vault/features/decks/edhrec_recommendations_tab.dart';
import 'package:mtg_vault/features/shared/card_widgets.dart';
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

http.Response _jsonResponse(Object payload, [int statusCode = 200]) =>
    http.Response.bytes(
      utf8.encode(jsonEncode(payload)),
      statusCode,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

Map<String, dynamic> _cardJson({
  required String id,
  required String name,
  required String setCode,
  required String collectorNumber,
  String typeLine = 'Artifact',
  String oracleText = '',
  String manaCost = '{1}',
  double cmc = 1.0,
  String? usdPrice,
  String? smallUri,
  String? normalUri,
  String? backNormalUri,
}) {
  final map = <String, dynamic>{
    'id': id,
    'oracle_id': '00000000-0000-0000-0000-${id.padRight(12, '0').substring(0, 12)}',
    'name': name,
    'set': setCode,
    'set_name': setCode.toUpperCase(),
    'collector_number': collectorNumber,
    'lang': 'en',
    'type_line': typeLine,
    'oracle_text': oracleText,
    'mana_cost': manaCost,
    'cmc': cmc,
    'colors': const <String>[],
    'color_identity': const <String>[],
    'games': const ['paper'],
    'finishes': const ['nonfoil', 'foil'],
    if (usdPrice != null) 'prices': {'usd': usdPrice},
  };
  if (backNormalUri != null) {
    map['card_faces'] = [
      {
        'name': name.split(' // ').first,
        'oracle_text': oracleText,
        'image_uris': {
          'small': smallUri ?? 'https://example.com/small/$id-front.jpg',
          'normal': normalUri ?? 'https://example.com/normal/$id-front.jpg',
        },
      },
      {
        'name': name.contains(' // ') ? name.split(' // ').last : '$name Back',
        'oracle_text': '',
        'image_uris': {'normal': backNormalUri},
      },
    ];
  } else if (smallUri != null || normalUri != null) {
    map['image_uris'] = {
      if (smallUri != null) 'small': smallUri,
      if (normalUri != null) 'normal': normalUri,
    };
  }
  return map;
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('Pacote 3 — Card Zoom, Pricing, LigaMagic, External Sync & Export', () {
    testWidgets(
      'DeckBuilderScreen mobile thumbnail zoom opens dialog without opening _editCard; row tap opens _editCard with prices & LigaMagic',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        const filesChannel = MethodChannel('br.com.henrique.mtg_vault/files');
        final openedUrls = <String>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(filesChannel, (call) async {
              if (call.method == 'openUrl') {
                openedUrls.add((call.arguments as Map)['url'] as String);
                return true;
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(filesChannel, null);
        });

        final store = (await tester.runAsync(
          () => CollectionStore.open(databasePath: inMemoryDatabasePath),
        ))!;
        final api = ScryfallClient(
          cache: store,
          client: MockClient((_) async => _jsonResponse({}, 404)),
        );

        try {
          final deck = (await tester.runAsync(() async {
            final now = DateTime.now().toUtc();
            await store.writeCache(
              PriceService.fxCacheKey,
              CacheEntry(
                jsonEncode({
                  'usd_to_brl': 5.50,
                  'fetched_at': now.millisecondsSinceEpoch,
                }),
                now.add(const Duration(hours: 24)),
              ),
            );
            final created = await store.createDeck(
              name: 'Zoom & Price Deck',
              format: DeckFormat.commander,
            );
            await store.addCardToDeck(
              DeckCard(
                deckId: created.id!,
                scryfallId: '11111111-1111-1111-1111-111111111111',
                name: 'Delver of Secrets // Insectile Aberration',
                setCode: 'isd',
                collectorNumber: '51',
                zone: DeckZone.mainboard,
                primaryCategory: 'Creatures',
                categories: const ['Creatures'],
                imageUri: 'https://example.com/normal/delver-front.jpg',
                cardJson: jsonEncode(
                  _cardJson(
                    id: '11111111-1111-1111-1111-111111111111',
                    name: 'Delver of Secrets // Insectile Aberration',
                    setCode: 'isd',
                    collectorNumber: '51',
                    typeLine: 'Creature — Human Wizard',
                    usdPrice: '2.50',
                    smallUri: 'https://example.com/small/delver-front.jpg',
                    normalUri: 'https://example.com/normal/delver-front.jpg',
                    backNormalUri: 'https://example.com/normal/delver-back.jpg',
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

          // Tapping thumbnail opens CardZoomDialog WITHOUT opening _editCard sheet.
          await tester.tap(find.byType(ZoomableCardPicture).first);
          await tester.pumpAndSettle();

          expect(find.byKey(const Key('card-zoom-dialog')), findsOneWidget);
          expect(find.byKey(const Key('card-zoom-flip')), findsOneWidget);
          expect(find.text('ISD · #51'), findsOneWidget);
          expect(
            find.text('US\$ 2.50 (TCGplayer) · ≈ R\$ 13,75'),
            findsOneWidget,
          );
          expect(find.text('Escolher impressão exata'), findsNothing);

          // Flip to back face and verify image URI updates.
          await tester.tap(find.byKey(const Key('card-zoom-flip')));
          await tester.pumpAndSettle();
          final backPicture = tester.widget<CardPicture>(
            find.descendant(
              of: find.byKey(const Key('card-zoom-dialog')),
              matching: find.byType(CardPicture),
            ),
          );
          expect(backPicture.uri, 'https://example.com/normal/delver-back.jpg');

          await tester.tap(find.byKey(const Key('card-zoom-close')));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('card-zoom-dialog')), findsNothing);

          // Tapping the card name still opens _editCard bottom sheet.
          await tester.tap(
            find.text('Delver of Secrets // Insectile Aberration'),
          );
          await tester.pumpAndSettle();

          expect(find.text('Escolher impressão exata'), findsOneWidget);
          expect(
            find.text('US\$ 2.50 (TCGplayer) · ≈ R\$ 13,75'),
            findsOneWidget,
          );

          final ligaBtn = find.byKey(const Key('edit-card-open-ligamagic'));
          expect(ligaBtn, findsOneWidget);
          await tester.tap(ligaBtn);
          await tester.pumpAndSettle();
          expect(
            openedUrls,
            [
              PriceService.ligaMagicCardSearchUrl(
                'Delver of Secrets // Insectile Aberration',
              ),
            ],
          );

          // Preview inside _editCard is also zoomable.
          final sheetPreview = find.descendant(
            of: find.byType(BottomSheet),
            matching: find.byType(ZoomableCardPicture),
          );
          expect(sheetPreview, findsOneWidget);
          await tester.tap(sheetPreview);
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('card-zoom-dialog')), findsOneWidget);
          await tester.tap(find.byKey(const Key('card-zoom-close')));
          await tester.pumpAndSettle();
        } finally {
          api.close();
          await tester.runAsync(store.close);
        }
      },
    );

    testWidgets(
      'EdhrecRecommendationsTab opens CardZoomDialog with high-res Scryfall URL on thumbnail tap (mobile and desktop)',
      (tester) async {
        final store = (await tester.runAsync(
          () => CollectionStore.open(databasePath: inMemoryDatabasePath),
        ))!;
        final api = ScryfallClient(
          cache: store,
          client: MockClient((_) async => _jsonResponse({}, 404)),
        );
        final edhrecService = EdhrecService(
          useWebProxy: false,
          client: MockClient(
            (_) async => _jsonResponse({
              'header': "Atraxa, Praetors' Voice",
              'tag_counts': const [],
              'container': {
                'json_dict': {
                  'cardlists': [
                    {
                      'header': 'High Synergy Cards',
                      'tag': 'highsynergycards',
                      'cardviews': [
                        {
                          'name': 'Doubling Season',
                          'sanitized': 'doubling-season',
                          'id': '11111111-1111-1111-1111-111111111111',
                          'synergy': 0.65,
                          'num_decks': 790,
                          'potential_decks': 1000,
                        },
                      ],
                    },
                  ],
                },
              },
            }),
          ),
        );

        try {
          final deck = (await tester.runAsync(() async {
            final created = await store.createDeck(
              name: 'EDHREC Zoom Deck',
              format: DeckFormat.commander,
            );
            await store.addCardToDeck(
              DeckCard(
                deckId: created.id!,
                scryfallId: '00000000-0000-0000-0000-000000000001',
                name: "Atraxa, Praetors' Voice",
                setCode: 'cmm',
                collectorNumber: '1',
                zone: DeckZone.commander,
                primaryCategory: 'Commander',
              ),
            );
            return created;
          }))!;
          final cards = (await tester.runAsync(
            () => store.deckCards(deck.id!),
          ))!;

          // 1. Mobile list
          tester.view.physicalSize = const Size(390, 844);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.dark,
              home: Scaffold(
                body: EdhrecRecommendationsTab(
                  deck: deck,
                  cards: cards,
                  ownedByName: const {},
                  store: store,
                  api: api,
                  edhrecService: edhrecService,
                  onCardAdded: () async {},
                ),
              ),
            ),
          );
          await _settleAsync(tester);

          await tester.tap(find.byType(ZoomableCardPicture).first);
          await _settleAsync(tester);

          expect(find.byKey(const Key('card-zoom-dialog')), findsOneWidget);
          final mobileZoomPicture = tester.widget<CardPicture>(
            find.descendant(
              of: find.byKey(const Key('card-zoom-dialog')),
              matching: find.byType(CardPicture),
            ),
          );
          expect(
            mobileZoomPicture.uri,
            'https://cards.scryfall.io/normal/front/1/1/11111111-1111-1111-1111-111111111111.jpg',
          );
          await tester.tap(find.byKey(const Key('card-zoom-close')));
          await _settleAsync(tester);

          // 2. Desktop grid
          tester.view.physicalSize = const Size(1280, 800);
          await _settleAsync(tester);

          expect(find.byType(SliverGrid), findsOneWidget);
          await tester.tap(find.byType(ZoomableCardPicture).first);
          await _settleAsync(tester);
          expect(find.byKey(const Key('card-zoom-dialog')), findsOneWidget);
          await tester.tap(find.byKey(const Key('card-zoom-close')));
          await _settleAsync(tester);
          expect(tester.takeException(), isNull);
        } finally {
          api.close();
          await tester.runAsync(store.close);
        }
      },
    );

    testWidgets(
      'DeckStatsView exibe US TCGplayer + BRL, calibra fator, copia lista em Cotar na LigaMagic e salva cotação da Liga',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        String? copiedClipboardText;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
              if (call.method == 'Clipboard.setData') {
                copiedClipboardText =
                    (call.arguments as Map)['text'] as String?;
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });

        const filesChannel = MethodChannel('br.com.henrique.mtg_vault/files');
        final openedUrls = <String>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(filesChannel, (call) async {
              if (call.method == 'openUrl') {
                openedUrls.add((call.arguments as Map)['url'] as String);
                return true;
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(filesChannel, null);
        });

        final store = (await tester.runAsync(
          () => CollectionStore.open(databasePath: inMemoryDatabasePath),
        ))!;

        try {
          final now = DateTime.now().toUtc();
          final deck = (await tester.runAsync(() async {
            await store.writeCache(
              PriceService.fxCacheKey,
              CacheEntry(
                jsonEncode({
                  'usd_to_brl': 5.50,
                  'fetched_at': now.millisecondsSinceEpoch,
                }),
                now.add(const Duration(hours: 24)),
              ),
            );
            return store.createDeck(
              name: 'Stats Pricing Deck',
              format: DeckFormat.commander,
            );
          }))!;

          final cards = [
            DeckCard(
              id: 1,
              deckId: deck.id!,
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
                  usdPrice: '10.00',
                ),
              ),
            ),
            DeckCard(
              id: 2,
              deckId: deck.id!,
              scryfallId: '22222222-2222-2222-2222-222222222222',
              name: 'Sol Ring',
              setCode: 'cmm',
              collectorNumber: '410',
              zone: DeckZone.mainboard,
              primaryCategory: 'Ramp',
              quantity: 2,
              cardJson: jsonEncode(
                _cardJson(
                  id: '22222222-2222-2222-2222-222222222222',
                  name: 'Sol Ring',
                  setCode: 'cmm',
                  collectorNumber: '410',
                  usdPrice: '1.25',
                ),
              ),
            ),
            // Sideboard não deve contar no total ativo nem na lista da LigaMagic
            DeckCard(
              id: 3,
              deckId: deck.id!,
              scryfallId: '33333333-3333-3333-3333-333333333333',
              name: 'Rest in Peace',
              setCode: 'rtr',
              collectorNumber: '18',
              zone: DeckZone.sideboard,
              primaryCategory: 'Removal',
              quantity: 1,
              cardJson: jsonEncode(
                _cardJson(
                  id: '33333333-3333-3333-3333-333333333333',
                  name: 'Rest in Peace',
                  setCode: 'rtr',
                  collectorNumber: '18',
                  usdPrice: '99.00',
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
                  ownedByName: const {'sol ring': 2},
                  store: store,
                  fxRate: FxRateSnapshot(usdToBrl: 5.50, fetchedAt: now),
                ),
              ),
            ),
          );
          await _settleAsync(tester);

          final pricingCard = find.byKey(const Key('deck-stats-pricing-card'));
          expect(pricingCard, findsOneWidget);
          expect(
            find.descendant(of: pricingCard, matching: find.text('US\$ 12.50')),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: pricingCard,
              matching: find.text('3 / 3 cartas com preço'),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: pricingCard,
              matching: find.text('≈ R\$ 68,75'),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: pricingCard,
              matching: find.text('Nenhuma cotação salva ainda'),
            ),
            findsOneWidget,
          );

          // Calibrar fator BR (Slider para máximo 2.0x -> ≈ R$ 137,50)
          final calibrateBtn = find.byKey(
            const Key('deck-calibrate-brl-button'),
          );
          await tester.ensureVisible(calibrateBtn);
          await tester.tap(calibrateBtn);
          await tester.pumpAndSettle();

          final slider = find.byType(Slider);
          expect(slider, findsOneWidget);
          await tester.drag(slider, const Offset(500, 0));
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(FilledButton, 'Salvar'));
          await _settleAsync(tester);

          final savedMult = (await tester.runAsync(
            () => PriceService.loadBrlMultiplier(store),
          ))!;
          expect(savedMult, closeTo(2.0, 0.05));
          expect(
            find.descendant(
              of: pricingCard,
              matching: find.text('≈ R\$ 137,50'),
            ),
            findsOneWidget,
          );

          // Cotar na LigaMagic -> copia lista + abre URL + mostra SnackBar
          final quoteBtn = find.byKey(
            const Key('deck-quote-ligamagic-button'),
          );
          await tester.ensureVisible(quoteBtn);
          await tester.tap(quoteBtn);
          await tester.pumpAndSettle();

          expect(
            copiedClipboardText,
            "1 Atraxa, Praetors' Voice\n2 Sol Ring",
          );
          expect(openedUrls, [PriceService.ligaMagicDeckCreateUrl()]);
          expect(
            find.text(
              'Lista copiada no padrão da LigaMagic! Cole no site para ver o preço real.',
            ),
            findsOneWidget,
          );

          // Salvar cotação da Liga -> persiste e atualiza UI imediatamente
          final saveQuoteBtn = find.byKey(
            const Key('deck-save-ligamagic-quote-button'),
          );
          await tester.ensureVisible(saveQuoteBtn);
          await tester.tap(saveQuoteBtn);
          await tester.pumpAndSettle();

          await tester.enterText(
            find.byKey(const Key('ligamagic-quote-value-field')),
            '642,50',
          );
          await tester.enterText(
            find.byKey(const Key('ligamagic-quote-note-field')),
            'Menor preço LigaMagic',
          );
          await tester.tap(
            find.byKey(const Key('ligamagic-quote-save-confirm')),
          );
          await _settleAsync(tester);

          final persistedQuote = await tester.runAsync(
            () => PriceService.loadLigaMagicQuote(store, deck.id!),
          );
          expect(persistedQuote, isNotNull);
          expect(persistedQuote!.brlTotal, closeTo(642.50, 0.001));
          expect(persistedQuote.note, 'Menor preço LigaMagic');

          expect(
            find.descendant(
              of: pricingCard,
              matching: find.textContaining('R\$ 642,50 · salva em '),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: pricingCard,
              matching: find.text('Menor preço LigaMagic'),
            ),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        } finally {
          await tester.runAsync(store.close);
        }
      },
    );

    testWidgets(
      'DeckBuilderScreen sincroniza com URL externa exibindo diff (+1, -1, ~1) e exporta para múltiplas plataformas',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        String? copiedExportText;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
              if (call.method == 'Clipboard.setData') {
                copiedExportText = (call.arguments as Map)['text'] as String?;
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

        final rhysticCard = _cardJson(
          id: '44444444-4444-4444-4444-444444444444',
          name: 'Rhystic Study',
          setCode: 'woc',
          collectorNumber: '105',
          typeLine: 'Enchantment',
          oracleText: 'Whenever an opponent casts a spell, you may draw a card.',
          usdPrice: '35.00',
        );

        final api = ScryfallClient(
          cache: store,
          client: MockClient((request) async {
            if (request.url.path.startsWith('/cards/44444444-4444-4444-4444-444444444444')) {
              return _jsonResponse(rhysticCard);
            }
            if (request.url.path == '/cards/search') {
              return _jsonResponse({'data': [rhysticCard], 'has_more': false});
            }
            if (request.url.path == '/cards/named') {
              return _jsonResponse(rhysticCard);
            }
            return _jsonResponse({}, 404);
          }),
        );

        final httpClient = MockClient((request) async {
          if (request.url.host == 'archidekt.com' &&
              request.url.path == '/api/decks/12345/') {
            return _jsonResponse({
              'name': 'Atraxa Sync',
              'deckFormat': {'name': 'Commander / EDH'},
              'categories': [
                {'name': 'Commander', 'includedInDeck': true, 'isPremier': true},
                {'name': 'Ramp', 'includedInDeck': true, 'isPremier': false},
                {'name': 'Draw', 'includedInDeck': true, 'isPremier': false},
                {'name': 'Sideboard', 'includedInDeck': false, 'isPremier': false},
              ],
              'cards': [
                {
                  'quantity': 1,
                  'categories': ['Commander'],
                  'card': {
                    'uid': '11111111-1111-1111-1111-111111111111',
                    'collectorNumber': '1',
                    'edition': {'editioncode': 'cmm'},
                    'oracleCard': {'name': "Atraxa, Praetors' Voice"},
                  },
                },
                {
                  'quantity': 2,
                  'categories': ['Ramp'],
                  'card': {
                    'uid': '22222222-2222-2222-2222-222222222222',
                    'collectorNumber': '410',
                    'edition': {'editioncode': 'cmm'},
                    'oracleCard': {'name': 'Sol Ring'},
                  },
                },
                {
                  'quantity': 1,
                  'categories': ['Draw'],
                  'card': {
                    'uid': '44444444-4444-4444-4444-444444444444',
                    'collectorNumber': '105',
                    'edition': {'editioncode': 'woc'},
                    'oracleCard': {'name': 'Rhystic Study'},
                  },
                },
                {
                  'quantity': 1,
                  'categories': ['Sideboard'],
                  'card': {
                    'uid': '55555555-5555-5555-5555-555555555555',
                    'collectorNumber': '62',
                    'edition': {'editioncode': 'cmm'},
                    'oracleCard': {'name': 'Swords to Plowshares'},
                  },
                },
              ],
            });
          }
          return _jsonResponse({}, 404);
        });

        try {
          final deck = (await tester.runAsync(() async {
            final created = await store.createDeck(
              name: 'Sync & Export Deck',
              format: DeckFormat.commander,
            );
            await store.addCardToDeck(
              DeckCard(
                deckId: created.id!,
                scryfallId: '11111111-1111-1111-1111-111111111111',
                name: "Atraxa, Praetors' Voice",
                setCode: 'cmm',
                collectorNumber: '1',
                zone: DeckZone.commander,
                primaryCategory: 'Commander',
                categories: const ['Commander'],
              ),
            );
            await store.addCardToDeck(
              DeckCard(
                deckId: created.id!,
                scryfallId: '22222222-2222-2222-2222-222222222222',
                name: 'Sol Ring',
                setCode: 'cmm',
                collectorNumber: '410',
                zone: DeckZone.mainboard,
                primaryCategory: 'Ramp',
                categories: const ['Ramp'],
                quantity: 1,
              ),
            );
            await store.addCardToDeck(
              DeckCard(
                deckId: created.id!,
                scryfallId: '33333333-3333-3333-3333-333333333333',
                name: 'Arcane Signet',
                setCode: 'cmm',
                collectorNumber: '367',
                zone: DeckZone.mainboard,
                primaryCategory: 'Ramp',
                categories: const ['Ramp'],
                quantity: 1,
              ),
            );
            await store.addCardToDeck(
              DeckCard(
                deckId: created.id!,
                scryfallId: '55555555-5555-5555-5555-555555555555',
                name: 'Swords to Plowshares',
                setCode: 'cmm',
                collectorNumber: '62',
                zone: DeckZone.sideboard,
                primaryCategory: 'Removal',
                categories: const ['Removal'],
                quantity: 1,
              ),
            );
            await DeckExternalSync.saveSourceLink(
              store,
              created.id!,
              DeckSourceLink(
                url: 'https://archidekt.com/decks/12345/atraxa',
                source: 'Archidekt',
                lastSyncedAt: DateTime.utc(2026, 12, 1),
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
                httpClient: httpClient,
                initialFxRate: FxRateSnapshot(
                  usdToBrl: 5.50,
                  fetchedAt: DateTime.now().toUtc(),
                ),
              ),
            ),
          );
          await _settleAsync(tester);

          // Abre Importar / Exportar -> verifica vínculo Archidekt e abre Sincronizar
          await tester.tap(find.byTooltip('Importar / Exportar'));
          await tester.pumpAndSettle();

          final syncTile = find.byKey(const Key('deck-sync-external-action'));
          expect(syncTile, findsOneWidget);
          expect(
            find.descendant(
              of: syncTile,
              matching: find.textContaining('Archidekt · sincronizado em '),
            ),
            findsOneWidget,
          );

          await tester.tap(syncTile);
          await tester.pumpAndSettle();

          // URL já vem preenchida com o vínculo salvo
          final urlField = tester.widget<TextField>(
            find.byKey(const Key('sync-url-field')),
          );
          expect(
            urlField.controller?.text,
            'https://archidekt.com/decks/12345/atraxa',
          );

          await tester.tap(find.byKey(const Key('sync-check-diff-button')));
          await _settleAsync(tester);

          final diffBox = find.byKey(const Key('sync-diff-summary'));
          expect(diffBox, findsOneWidget);
          expect(
            find.descendant(
              of: diffBox,
              matching: find.textContaining('+1'),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: diffBox,
              matching: find.textContaining('-1'),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: diffBox,
              matching: find.textContaining('~1'),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: diffBox,
              matching: find.textContaining('Rhystic Study'),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: diffBox,
              matching: find.textContaining('Arcane Signet'),
            ),
            findsOneWidget,
          );

          // Aplica alterações no store e recarrega o deck
          await tester.tap(find.byKey(const Key('sync-apply-button')));
          await _settleAsync(tester);

          final syncedCards = (await tester.runAsync(
            () => store.deckCards(deck.id!),
          ))!;
          expect(syncedCards.any((c) => c.name == 'Arcane Signet'), isFalse);
          expect(
            syncedCards.firstWhere((c) => c.name == 'Sol Ring').quantity,
            2,
          );
          expect(syncedCards.any((c) => c.name == 'Rhystic Study'), isTrue);

          // Verifica que uma nova checagem informa que o deck já está sincronizado
          await tester.tap(find.byTooltip('Opções do deck'));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('deck-sync-external-action')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('sync-check-diff-button')));
          await _settleAsync(tester);
          expect(
            find.text('Deck já está sincronizado com a origem.'),
            findsOneWidget,
          );
          await tester.tap(find.widgetWithText(TextButton, 'Fechar'));
          await tester.pumpAndSettle();

          // Exportação multi-plataforma via Importar / Exportar
          await tester.tap(find.byTooltip('Importar / Exportar'));
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const Key('deck-export-platform-action')),
          );
          await tester.pumpAndSettle();

          for (final platform in DeckExportPlatform.values) {
            expect(
              find.byKey(Key('export-platform-${platform.name}')),
              findsOneWidget,
            );
          }

          String previewText() =>
              tester
                  .widget<SelectableText>(
                    find.byKey(const Key('export-platform-preview')),
                  )
                  .data ??
              '';

          // Archidekt (padrão)
          expect(previewText(), contains('2x Sol Ring (cmm) 410 [Ramp]'));
          expect(previewText(), contains('Sideboard'));

          // Moxfield
          await tester.tap(find.byKey(const Key('export-platform-moxfield')));
          await tester.pumpAndSettle();
          expect(previewText(), contains('COMMANDER:'));
          expect(previewText(), contains('SIDEBOARD:'));
          expect(previewText(), contains('2 Sol Ring (CMM) 410'));

          // LigaMagic + copiar lista
          await tester.tap(find.byKey(const Key('export-platform-ligamagic')));
          await tester.pumpAndSettle();
          expect(previewText(), contains('2 Sol Ring'));
          expect(previewText(), contains('// Sideboard'));

          await tester.tap(
            find.byKey(const Key('export-platform-copy-button')),
          );
          await tester.pumpAndSettle();

          expect(
            copiedExportText,
            DeckExternalSync.exportDeck(
              syncedCards,
              DeckExportPlatform.ligamagic,
            ),
          );
          expect(tester.takeException(), isNull);
        } finally {
          api.close();
          httpClient.close();
          await tester.runAsync(store.close);
        }
      },
    );

    testWidgets(
      'DeckBuilderScreen desktop inspector e linhas suportam zoom, exibem preço USD/BRL e abrem LigaMagic',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        const filesChannel = MethodChannel('br.com.henrique.mtg_vault/files');
        final openedUrls = <String>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(filesChannel, (call) async {
              if (call.method == 'openUrl') {
                openedUrls.add((call.arguments as Map)['url'] as String);
                return true;
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(filesChannel, null);
        });

        final store = (await tester.runAsync(
          () => CollectionStore.open(databasePath: inMemoryDatabasePath),
        ))!;
        final api = ScryfallClient(
          cache: store,
          client: MockClient((_) async => _jsonResponse({}, 404)),
        );

        try {
          final deck = (await tester.runAsync(() async {
            final created = await store.createDeck(
              name: 'Desktop Inspector Pricing',
              format: DeckFormat.commander,
            );
            await store.addCardToDeck(
              DeckCard(
                deckId: created.id!,
                scryfallId: '11111111-1111-1111-1111-111111111111',
                name: 'Sol Ring',
                setCode: 'cmm',
                collectorNumber: '410',
                zone: DeckZone.mainboard,
                primaryCategory: 'Ramp',
                categories: const ['Ramp'],
                quantity: 2,
                cardJson: jsonEncode(
                  _cardJson(
                    id: '11111111-1111-1111-1111-111111111111',
                    name: 'Sol Ring',
                    setCode: 'cmm',
                    collectorNumber: '410',
                    usdPrice: '1.50',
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
                initialFxRate: FxRateSnapshot(
                  usdToBrl: 5.50,
                  fetchedAt: DateTime.now().toUtc(),
                ),
              ),
            ),
          );
          await _settleAsync(tester);

          final inspector = find.byKey(const Key('desktop-card-inspector'));
          expect(inspector, findsOneWidget);
          expect(
            find.descendant(
              of: inspector,
              matching: find.text('US\$ 1.50 (TCGplayer) · ≈ R\$ 8,25'),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: inspector,
              matching: find.text('Total (2×): US\$ 3.00 · ≈ R\$ 16,50'),
            ),
            findsOneWidget,
          );

          await tester.tap(find.byKey(const Key('inspector-open-ligamagic')));
          await tester.pumpAndSettle();
          expect(openedUrls, [PriceService.ligaMagicCardSearchUrl('Sol Ring')]);

          // Zoom pelo inspector desktop
          await tester.tap(
            find.descendant(
              of: inspector,
              matching: find.byType(ZoomableCardPicture),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('card-zoom-dialog')), findsOneWidget);
          await tester.tap(find.byKey(const Key('card-zoom-close')));
          await tester.pumpAndSettle();

          // Zoom pela linha desktop (_DesktopDeckCardRow)
          await tester.tap(find.byType(ZoomableCardPicture).first);
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('card-zoom-dialog')), findsOneWidget);
          await tester.tap(find.byKey(const Key('card-zoom-close')));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        } finally {
          api.close();
          await tester.runAsync(store.close);
        }
      },
    );
  });
}
