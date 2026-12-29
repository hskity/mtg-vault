import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mtg_vault/core/app_theme.dart';
import 'package:mtg_vault/core/external_url.dart';
import 'package:mtg_vault/data/api_cache.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/domain/card_print.dart';
import 'package:mtg_vault/domain/collection_card.dart';
import 'package:mtg_vault/domain/deck.dart';
import 'package:mtg_vault/domain/price_service.dart';
import 'package:mtg_vault/features/cards/search_screen.dart';
import 'package:mtg_vault/features/collection/collection_screen.dart';
import 'package:mtg_vault/features/shared/card_widgets.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _MemoryApiCache implements ApiCache {
  final Map<String, CacheEntry> _data = {};

  @override
  Future<CacheEntry?> readCache(String key) async => _data[key];

  @override
  Future<void> writeCache(String key, CacheEntry entry) async {
    _data[key] = entry;
  }
}

class _FakeSearchScryfallClient extends ScryfallClient {
  _FakeSearchScryfallClient(CollectionStore store)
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
      CardPrint({
        'id': 'delver-1',
        'name': 'Delver of Secrets // Insectile Aberration',
        'set_name': 'Innistrad',
        'set': 'isd',
        'collector_number': '51',
        'lang': 'en',
        'finishes': ['nonfoil', 'foil'],
        'games': ['paper'],
        'prices': {'usd': '4.20', 'usd_foil': '12.50'},
        'card_faces': [
          {
            'name': 'Delver of Secrets',
            'image_uris': {
              'small': 'https://example.com/small/delver-front.jpg',
              'normal': 'https://example.com/normal/delver-front.jpg',
            },
          },
          {
            'name': 'Insectile Aberration',
            'image_uris': {
              'small': 'https://example.com/small/delver-back.jpg',
              'normal': 'https://example.com/normal/delver-back.jpg',
            },
          },
        ],
      }),
    ]);
  }
}

Future<void> _drain(WidgetTester tester, [int ms = 80]) async {
  await tester.pump();
  await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
  await tester.pumpAndSettle();
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('PriceService FX & cache', () {
    test('fetches live USD->BRL rate, caches for 24h, and honors forceRefresh', () async {
      final cache = _MemoryApiCache();
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        expect(request.url.toString(), 'https://open.er-api.com/v6/latest/USD');
        return http.Response(
          jsonEncode({
            'result': 'success',
            'rates': {'BRL': calls == 1 ? 5.82 : 5.95},
          }),
          200,
        );
      });

      final now = DateTime.utc(2026, 12, 16, 12);
      final first = await PriceService.loadUsdToBrlRate(
        cache,
        client: client,
        now: now,
      );
      expect(first.usdToBrl, closeTo(5.82, 0.0001));
      expect(first.isFallback, isFalse);
      expect(calls, 1);

      // Within 24h: uses cache without HTTP call.
      final second = await PriceService.loadUsdToBrlRate(
        cache,
        client: MockClient((_) async => throw StateError('Should use cache')),
        now: now.add(const Duration(hours: 12)),
      );
      expect(second.usdToBrl, closeTo(5.82, 0.0001));
      expect(second.isFallback, isFalse);

      // Force refresh fetches new rate.
      final refreshed = await PriceService.loadUsdToBrlRate(
        cache,
        client: client,
        forceRefresh: true,
        now: now.add(const Duration(hours: 12)),
      );
      expect(refreshed.usdToBrl, closeTo(5.95, 0.0001));
      expect(refreshed.isFallback, isFalse);
      expect(calls, 2);
    });

    test('falls back to stale cache when expired and offline, or defaultUsdToBrl when uncached', () async {
      final emptyCache = _MemoryApiCache();
      final offlineClient = MockClient(
        (_) async => http.Response('Internal error', 500),
      );

      final defaultSnapshot = await PriceService.loadUsdToBrlRate(
        emptyCache,
        client: offlineClient,
      );
      expect(defaultSnapshot.usdToBrl, PriceService.defaultUsdToBrl);
      expect(defaultSnapshot.isFallback, isTrue);

      final staleCache = _MemoryApiCache();
      final oldTime = DateTime.utc(2026, 12, 10, 10);
      await staleCache.writeCache(
        PriceService.fxCacheKey,
        CacheEntry(
          jsonEncode({
            'usd_to_brl': 6.12,
            'fetched_at': oldTime.millisecondsSinceEpoch,
          }),
          oldTime.add(const Duration(hours: 24)),
        ),
      );

      final staleFallback = await PriceService.loadUsdToBrlRate(
        staleCache,
        client: offlineClient,
        now: oldTime.add(const Duration(hours: 30)),
      );
      expect(staleFallback.usdToBrl, closeTo(6.12, 0.0001));
      expect(staleFallback.isFallback, isTrue);
      expect(staleFallback.fetchedAt, oldTime);
    });

    test('persists BRL multiplier clamped to 0.5..3.0 and LigaMagic quotes in CollectionStore', () async {
      final store = await CollectionStore.open(databasePath: inMemoryDatabasePath);
      addTearDown(store.close);

      expect(await PriceService.loadBrlMultiplier(store), 1.0);

      await PriceService.saveBrlMultiplier(store, 0.1);
      expect(await PriceService.loadBrlMultiplier(store), 0.5);

      await PriceService.saveBrlMultiplier(store, 5.0);
      expect(await PriceService.loadBrlMultiplier(store), 3.0);

      await PriceService.saveBrlMultiplier(store, 1.35);
      expect(await PriceService.loadBrlMultiplier(store), closeTo(1.35, 0.0001));

      expect(await PriceService.loadLigaMagicQuote(store, 42), isNull);
      final quoteTime = DateTime.utc(2026, 12, 16, 14, 30);
      await PriceService.saveLigaMagicQuote(
        store,
        42,
        LigaMagicDeckQuote(
          brlTotal: 489.90,
          updatedAt: quoteTime,
          note: 'Menor preço LigaMagic',
        ),
      );

      final loadedQuote = await PriceService.loadLigaMagicQuote(store, 42);
      expect(loadedQuote, isNotNull);
      expect(loadedQuote!.brlTotal, closeTo(489.90, 0.001));
      expect(loadedQuote.updatedAt, quoteTime);
      expect(loadedQuote.note, 'Menor preço LigaMagic');

      await PriceService.clearLigaMagicQuote(store, 42);
      expect(await PriceService.loadLigaMagicQuote(store, 42), isNull);
    });

    test('formats USD, BRL, price summary, LigaMagic URLs, and deck lists', () {
      expect(PriceService.formatUsd(2.5), 'US\$ 2.50');
      expect(PriceService.formatBrl(13.75), 'R\$ 13,75');
      expect(
        PriceService.estimateBrl(2.5, usdToBrl: 5.50, multiplier: 1.2),
        closeTo(16.50, 0.0001),
      );
      expect(
        PriceService.formatCardPriceSummary(2.5, usdToBrl: 5.50),
        'US\$ 2.50 (TCGplayer) · ≈ R\$ 13,75',
      );
      expect(
        PriceService.formatCardPriceSummary(null, usdToBrl: 5.50),
        'Preço indisponível',
      );
      expect(
        PriceService.ligaMagicCardSearchUrl('Sol Ring'),
        'https://www.ligamagic.com.br/?view=cards/card&card=Sol+Ring',
      );
      expect(
        PriceService.ligaMagicDeckCreateUrl(),
        'https://www.ligamagic.com.br/?view=dks/novo',
      );

      final list = PriceService.formatLigaMagicDeckList([
        DeckCard(
          deckId: 1,
          scryfallId: 'a',
          name: 'Sol Ring',
          setCode: 'cmm',
          collectorNumber: '410',
          zone: DeckZone.mainboard,
          quantity: 1,
        ),
        DeckCard(
          deckId: 1,
          scryfallId: 'b',
          name: 'Atraxa, Praetors\' Voice',
          setCode: '2xm',
          collectorNumber: '190',
          zone: DeckZone.commander,
          quantity: 1,
        ),
        DeckCard(
          deckId: 1,
          scryfallId: 'c',
          name: 'Swamp',
          setCode: 'm11',
          collectorNumber: '238',
          zone: DeckZone.mainboard,
          quantity: 12,
        ),
        DeckCard(
          deckId: 1,
          scryfallId: 'd',
          name: 'Maybe Card',
          setCode: 'm11',
          collectorNumber: '1',
          zone: DeckZone.maybeboard,
          quantity: 2,
        ),
      ]);
      expect(
        list,
        '1 Atraxa, Praetors\' Voice\n1 Sol Ring\n12 Swamp',
      );
    });
  });

  group('extractBackImageUri & openExternalUrl', () {
    test('extractBackImageUri handles DFC normal/large/small and invalid inputs', () {
      expect(extractBackImageUri(null), isNull);
      expect(extractBackImageUri(''), isNull);
      expect(extractBackImageUri('{invalid json'), isNull);
      expect(
        extractBackImageUri(
          jsonEncode({
            'name': 'Lightning Bolt',
            'image_uris': {'normal': 'https://example.com/bolt.jpg'},
          }),
        ),
        isNull,
      );
      expect(
        extractBackImageUri(
          jsonEncode({
            'card_faces': [
              {
                'name': 'Front',
                'image_uris': {'normal': 'https://example.com/front.jpg'},
              },
              {
                'name': 'Back',
                'image_uris': {
                  'small': 'https://example.com/back_small.jpg',
                  'normal': 'https://example.com/back_normal.jpg',
                },
              },
            ],
          }),
        ),
        'https://example.com/back_normal.jpg',
      );
      expect(
        extractBackImageUri(
          jsonEncode({
            'card_faces': [
              {'name': 'Front'},
              {
                'name': 'Back',
                'image_uris': {'large': 'https://example.com/back_large.jpg'},
              },
            ],
          }),
        ),
        'https://example.com/back_large.jpg',
      );
    });

    test('openExternalUrl calls files channel on IO and handles rejections/missing plugin', () async {
      const channel = MethodChannel('br.com.henrique.mtg_vault/files');
      final recorded = <MethodCall>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            recorded.add(call);
            return true;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      expect(await openExternalUrl('javascript:alert(1)'), isFalse);
      expect(recorded, isEmpty);

      expect(
        await openExternalUrl('https://www.ligamagic.com.br/?view=cards/card&card=Sol+Ring'),
        isTrue,
      );
      expect(recorded.single.method, 'openUrl');
      expect(recorded.single.arguments, {
        'url': 'https://www.ligamagic.com.br/?view=cards/card&card=Sol+Ring',
      });

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            throw PlatformException(code: 'unavailable');
          });
      expect(await openExternalUrl('https://example.com'), isFalse);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      expect(await openExternalUrl('https://example.com'), isFalse);
    });
  });

  group('Card zoom dialog & screen integrations', () {
    testWidgets('ZoomableCardPicture opens dialog with InteractiveViewer, flips DFC faces, and closes', (tester) async {
      const front = 'https://example.com/normal/delver-front.jpg';
      const back = 'https://example.com/normal/delver-back.jpg';

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: const Scaffold(
            body: Center(
              child: ZoomableCardPicture(
                name: 'Delver of Secrets',
                thumbnailUri: 'https://example.com/small/delver-front.jpg',
                imageUri: front,
                backImageUri: back,
                subtitle: 'Innistrad · ISD · #51',
                priceLabel: 'US\$ 4.20 (TCGplayer)',
                width: 80,
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byType(ZoomableCardPicture));
      await tester.pumpAndSettle();

      final dialog = find.byKey(const Key('card-zoom-dialog'));
      expect(dialog, findsOneWidget);
      expect(
        find.descendant(of: dialog, matching: find.text('Delver of Secrets')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('Innistrad · ISD · #51')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('US\$ 4.20 (TCGplayer)')),
        findsOneWidget,
      );
      final viewer = tester.widget<InteractiveViewer>(
        find.descendant(of: dialog, matching: find.byType(InteractiveViewer)),
      );
      expect(viewer.minScale, 1.0);
      expect(viewer.maxScale, 4.0);

      expect(
        tester
            .widget<CardPicture>(
              find.descendant(of: dialog, matching: find.byType(CardPicture)),
            )
            .uri,
        front,
      );

      final flipBtn = find.byKey(const Key('card-zoom-flip'));
      expect(flipBtn, findsOneWidget);
      await tester.tap(flipBtn);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<CardPicture>(
              find.descendant(of: dialog, matching: find.byType(CardPicture)),
            )
            .uri,
        back,
      );

      await tester.tap(flipBtn);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<CardPicture>(
              find.descendant(of: dialog, matching: find.byType(CardPicture)),
            )
            .uri,
        front,
      );

      await tester.tap(find.byKey(const Key('card-zoom-close')));
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);

      // Single-faced card omits flip button.
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: const Scaffold(
            body: Center(
              child: ZoomableCardPicture(
                name: 'Lightning Bolt',
                imageUri: 'https://example.com/normal/bolt.jpg',
                width: 80,
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byType(ZoomableCardPicture));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('card-zoom-dialog')), findsOneWidget);
      expect(find.byKey(const Key('card-zoom-flip')), findsNothing);
      await tester.tap(find.byKey(const Key('card-zoom-close')));
      await tester.pumpAndSettle();
    });

    testWidgets('CollectionScreen thumbnail tap zooms without triggering edit; row tap shows prices and Ver na LigaMagic', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const channel = MethodChannel('br.com.henrique.mtg_vault/files');
      final launchedUrls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'openUrl') {
              launchedUrls.add((call.arguments as Map)['url'] as String);
              return true;
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      final api = _FakeSearchScryfallClient(store);
      addTearDown(() async {
        api.close();
        await tester.runAsync(store.close);
      });

      final now = DateTime.now().toUtc();
      await tester.runAsync(() async {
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
        await store.add(
          CollectionCard(
            collectionId: 1,
            scryfallId: 'delver-1',
            name: 'Delver of Secrets',
            setName: 'Innistrad',
            setCode: 'isd',
            collectorNumber: '51',
            language: 'en',
            finish: CardFinish.nonfoil,
            quantity: 2,
            dateAdded: DateTime.utc(2026, 12, 1),
            imageUri: 'https://example.com/normal/delver-front.jpg',
            cardJson: jsonEncode({
              'name': 'Delver of Secrets',
              'prices': {'usd': '2.50'},
              'card_faces': [
                {
                  'image_uris': {
                    'small': 'https://example.com/small/delver-front.jpg',
                    'normal': 'https://example.com/normal/delver-front.jpg',
                  },
                },
                {
                  'image_uris': {
                    'normal': 'https://example.com/normal/delver-back.jpg',
                  },
                },
              ],
            }),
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

      // List view on 390px: tapping the leading thumbnail opens zoom without opening details sheet.
      await tester.tap(find.byType(ZoomableCardPicture).first);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('card-zoom-dialog')), findsOneWidget);
      expect(find.byKey(const Key('card-zoom-flip')), findsOneWidget);
      expect(find.text('Quantidade: 2'), findsNothing);

      await tester.tap(find.byKey(const Key('card-zoom-close')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('card-zoom-dialog')), findsNothing);

      // Tapping row title opens details sheet with USD, BRL, and "Ver na LigaMagic".
      await tester.tap(find.text('Delver of Secrets'));
      await tester.pumpAndSettle();
      expect(find.text('Quantidade: 2'), findsOneWidget);
      expect(
        find.text('US\$ 2.50 (TCGplayer) · ≈ R\$ 13,75'),
        findsOneWidget,
      );
      expect(
        find.text('Total (2×): US\$ 5.00 · ≈ R\$ 27,50'),
        findsOneWidget,
      );

      final ligaBtn = find.byKey(const Key('collection-open-ligamagic'));
      expect(ligaBtn, findsOneWidget);
      await tester.ensureVisible(ligaBtn);
      await tester.tap(ligaBtn);
      await tester.pumpAndSettle();
      expect(
        launchedUrls,
        [PriceService.ligaMagicCardSearchUrl('Delver of Secrets')],
      );
    });

    testWidgets('SearchScreen displays US price badge and supports thumbnail zoom in mobile list and desktop grid', (tester) async {
      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      final api = _FakeSearchScryfallClient(store);
      addTearDown(() async {
        api.close();
        await tester.runAsync(store.close);
      });

      // 1. Mobile list (PrintOption)
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: SearchScreen(store: store, api: api, selectOnly: true),
        ),
      );
      await tester.enterText(find.widgetWithText(TextField, 'Nome da carta'), 'Delver');
      await tester.tap(find.text('Buscar impressões'));
      await _drain(tester);

      expect(find.byType(PrintOption), findsOneWidget);
      expect(find.text('US\$ 4.20'), findsOneWidget);

      await tester.tap(
        find.descendant(of: find.byType(PrintOption), matching: find.byType(CardPicture)),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('card-zoom-dialog')), findsOneWidget);
      expect(find.byKey(const Key('card-zoom-flip')), findsOneWidget);
      await tester.tap(find.byKey(const Key('card-zoom-close')));
      await tester.pumpAndSettle();

      // 2. Desktop grid
      tester.view.physicalSize = const Size(1280, 800);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: SearchScreen(store: store, api: api, selectOnly: true),
        ),
      );
      await tester.enterText(find.widgetWithText(TextField, 'Nome da carta'), 'Delver');
      await tester.tap(find.text('Buscar impressões'));
      await _drain(tester);

      expect(find.byType(SliverGrid), findsOneWidget);
      expect(find.text('US\$ 4.20'), findsOneWidget);

      await tester.tap(find.byType(ZoomableCardPicture).first);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('card-zoom-dialog')), findsOneWidget);
      expect(find.byKey(const Key('card-zoom-flip')), findsOneWidget);
      await tester.tap(find.byKey(const Key('card-zoom-close')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
