import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mtg_vault/data/api_cache.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/data/official_images.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/domain/card_print.dart';
import 'package:mtg_vault/domain/collection_card.dart';
import 'package:mtg_vault/domain/named_collection.dart';
import 'package:mtg_vault/features/collection/collection_screen.dart';
import 'collection_store_test.dart' show entry;
import 'package:mtg_vault/features/cards/search_screen.dart';
import 'package:mtg_vault/features/shared/card_widgets.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'scryfall_client_test.dart' show MemoryCache, card;
import 'dart:io';

class StreamClient extends http.BaseClient {
  StreamClient(this.handler);
  final Future<http.StreamedResponse> Function(http.BaseRequest) handler;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      handler(request);
}

class UnavailableCache implements ApiCache {
  UnavailableCache({required this.failRead});
  final bool failRead;
  @override
  Future<CacheEntry?> readCache(String key) async {
    if (failRead) throw StateError('Cache read unavailable');
    return null;
  }

  @override
  Future<void> writeCache(String key, CacheEntry entry) async =>
      throw StateError('Cache write unavailable');
}

class DelayedCollectionStore implements CollectionStore {
  final pending = Completer<List<CollectionCard>>();
  @override
  Future<List<NamedCollection>> collections() async => const [
    NamedCollection(1, 'Minha coleção'),
    NamedCollection(2, 'Trocas'),
    NamedCollection(3, 'Nova'),
  ];
  @override
  Future<List<CollectionCard>> list({int? collectionId}) async {
    if (collectionId == 2) return pending.future;
    return [
      CollectionCard.fromRow({
        ...entry(id: '$collectionId').toRow(),
        'id': collectionId,
        'name': 'Carta da coleção $collectionId',
        'collection_id': collectionId,
      }),
    ];
  }

  @override
  Future<NamedCollection> createCollection(String name) async =>
      NamedCollection(3, name);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class SearchApi extends ScryfallClient {
  SearchApi() : super(cache: MemoryCache());
  @override
  Future<ScryfallResult<List<CardPrint>>> searchPrints(
    String query, {
    int maxPages = 4,
  }) async => ScryfallResult(
    List.generate(180, (i) => CardPrint({...card('$i'), 'name': 'Card $i'})),
  );
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  test(
    'Collection metadata is decoded once and cannot be replaced through the view',
    () {
      final c = CollectionCard(
        scryfallId: 'a',
        name: 'Bolt',
        setName: 'M11',
        setCode: 'm11',
        collectorNumber: '149',
        language: 'en',
        finish: CardFinish.nonfoil,
        dateAdded: DateTime.utc(2026),
        cardJson: jsonEncode({
          'name': 'Lightning Bolt',
          'colors': ['R'],
          'rarity': 'common',
        }),
      );
      expect(identical(c.metadata, c.metadata), isTrue);
      expect(c.englishName, 'Lightning Bolt');
      expect(c.colors, ['R']);
      expect(c.rarity, 'common');
      expect(() => c.metadata['name'] = 'Changed', throwsUnsupportedError);
    },
  );

  for (final declared in [false, true]) {
    test(
      'Image size limit cancels ${declared ? 'declared' : 'streamed'} oversized body before EOF',
      () async {
        final folder = await Directory.systemTemp.createTemp('mtg_size_');
        final cancelled = Completer<void>();
        final stream = StreamController<List<int>>(
          onCancel: () {
            if (!cancelled.isCompleted) cancelled.complete();
          },
        );
        final cache = OfficialImageCache(
          folder: () async => folder,
          requestTimeout: const Duration(milliseconds: 500),
          client: StreamClient(
            (r) async => http.StreamedResponse(
              stream.stream,
              200,
              contentLength: declared ? 11 * 1024 * 1024 : null,
            ),
          ),
        );
        try {
          final loading = cache.load(
            'https://cards.scryfall.io/small/oversized.jpg',
          );
          if (!declared) {
            stream.add(Uint8List(6 * 1024 * 1024));
            stream.add(Uint8List(5 * 1024 * 1024));
          }
          expect(await loading, isNull);
          // No end-of-stream: a size check after buffering would time out instead.
          expect(cancelled.isCompleted, isTrue);
          expect(cache.pending, 0);
          expect(cache.active, 0);
          expect(await folder.list().toList(), isEmpty);
        } finally {
          await stream.close();
          cache.close();
          await folder.delete(recursive: true);
        }
      },
    );
  }

  test(
    'API close rejects queued and future calls without using injected transport',
    () async {
      final entered = Completer<void>(), release = Completer<void>();
      var calls = 0;
      final api = ScryfallClient(
        cache: MemoryCache(),
        client: StreamClient((request) async {
          calls++;
          if (calls == 1) {
            entered.complete();
            await release.future;
          }
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(
                jsonEncode(card('a', number: request.url.pathSegments[2])),
              ),
            ),
            200,
          );
        }),
      );
      final first = api.exactPrint('m11', '149', 'en');
      await entered.future;
      final queued = api.exactPrint('m11', '150', 'en');
      final rejected = expectLater(queued, throwsA(isA<ScryfallException>()));
      api.close();
      release.complete();
      await first;
      await rejected;
      await expectLater(
        api.exactPrint('m11', '149', 'en'),
        throwsA(isA<ScryfallException>()),
      );
      expect(calls, 1);
      expect(api.queued, 0);
      expect(api.hotPayloadBytes, 0);
    },
  );

  test(
    'Oversized API response cancels body and preserves stale offline fallback',
    () async {
      final cache = MemoryCache();
      cache.entries['https://api.scryfall.com/cards/m11/149/en'] = CacheEntry(
        jsonEncode(card('old')),
        DateTime.utc(2020),
      );
      final stream = StreamController<List<int>>();
      final api = ScryfallClient(
        cache: cache,
        requestTimeout: const Duration(milliseconds: 500),
        client: StreamClient(
          (r) async => http.StreamedResponse(
            stream.stream,
            200,
            contentLength: 33 * 1024 * 1024,
          ),
        ),
      );
      try {
        final result = await api.exactPrint('m11', '149', 'en');
        expect(result.stale, isTrue);
        expect(result.value?.id, 'old');
        expect(stream.hasListener, isFalse);
        expect(api.queued, 0);
      } finally {
        await stream.close();
        api.close();
      }
    },
  );

  for (final failRead in [false, true]) {
    test(
      'Successful lookup survives cache ${failRead ? "read and write" : "write"} failure',
      () async {
        var calls = 0;
        final api = ScryfallClient(
          cache: UnavailableCache(failRead: failRead),
          client: MockClient((_) async {
            calls++;
            return http.Response(jsonEncode(card('online')), 200);
          }),
        );
        try {
          expect(
            (await api.exactPrint('m11', '149', 'en')).value?.id,
            'online',
          );
          expect(
            (await api.exactPrint('m11', '149', 'en')).value?.id,
            'online',
          );
          expect(calls, 1);
        } finally {
          api.close();
        }
      },
    );
  }

  testWidgets(
    'Collection change hides old rows and late reads cannot overwrite the new selection',
    (tester) async {
      final store = DelayedCollectionStore();
      final api = SearchApi();
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: CollectionScreen(store: store, api: api),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Carta da coleção 1'), findsOneWidget);
        await tester.tap(find.byType(DropdownButtonFormField<int>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Trocas').last);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('Carta da coleção 1'), findsNothing);
        // Creating another collection remains available while the older read waits.
        await tester.tap(find.byTooltip('Coleções e exportação'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.text('Nova coleção'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.enterText(find.byType(TextField).last, 'Nova');
        await tester.tap(find.text('Criar'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 700));
        await tester.pumpAndSettle();
        expect(find.text('Carta da coleção 3'), findsOneWidget);
        store.pending.complete([
          CollectionCard.fromRow({
            ...entry(id: '2').toRow(),
            'id': 2,
            'name': 'Resultado antigo',
            'collection_id': 2,
          }),
        ]);
        await tester.pumpAndSettle();
        expect(find.text('Carta da coleção 3'), findsOneWidget);
        expect(find.text('Resultado antigo'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        if (!store.pending.isCompleted) store.pending.complete([]);
        api.close();
      }
    },
  );

  testWidgets(
    'Search builds only visible results and still allows scrolling to the last card',
    (tester) async {
      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      final api = SearchApi();
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: SearchScreen(store: store, api: api, selectOnly: true),
          ),
        );
        await tester.enterText(find.byType(TextField).first, 'Card');
        await tester.tap(find.text('Buscar impressões'));
        await tester.pumpAndSettle();
        expect(find.byType(PrintOption).evaluate().length, lessThan(20));
        await tester.scrollUntilVisible(
          find.text('Card 179'),
          1200,
          maxScrolls: 150,
          scrollable: find
              .descendant(
                of: find.byType(CustomScrollView),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.tap(
          find.descendant(
            of: find.widgetWithText(PrintOption, 'Card 179'),
            matching: find.text('Selecionar'),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      } finally {
        api.close();
        await tester.runAsync(store.close);
      }
    },
  );
}
