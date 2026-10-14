import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mtg_vault/data/api_cache.dart';
import 'package:mtg_vault/data/edition_library.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/domain/card_print.dart';
import 'package:mtg_vault/recognition/evidence.dart';
import 'package:mtg_vault/recognition/print_resolver.dart';
import 'package:mtg_vault/recognition/scan_profile.dart';
import 'recognition_test.dart' show FakeApi, fixture, reading;

class MemoryCache implements ApiCache {
  final entries = <String, CacheEntry>{};
  @override
  Future<CacheEntry?> readCache(String key) async => entries[key];
  @override
  Future<void> writeCache(String key, CacheEntry entry) async {
    entries[key] = entry;
  }
}

class ApiAbortClient extends http.BaseClient {
  int aborted = 0;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    await (request as http.AbortableRequest).abortTrigger;
    aborted++;
    throw http.RequestAbortedException(request.url);
  }
}

void main() {
  test(
    'Edições persistem variantes por ID; índices não forçam outra edição',
    () async {
      final cache = MemoryCache(), library = EditionLibrary(MemoryCache());
      final local = EditionLibrary(cache);
      await local.select({'m11'});
      await local.save('m11', [
        fixture('normal', 'm11'),
        CardPrint({...fixture('alternative', 'm11').raw, 'full_art': true}),
      ]);
      final restored = EditionLibrary(cache);
      await restored.load();
      expect(
        restored
            .candidates(CardEvidence.fromReading(reading('C 149 M11 EN')))
            .map((c) => c.id),
        containsAll(['normal', 'alternative']),
      );
      expect(
        restored.candidates(CardEvidence.fromReading(reading('C 149 DSK EN'))),
        isEmpty,
      );
      expect(restored.snapshots['m11']!.stale, false);
      expect(library.snapshots, isEmpty);
      await restored.select({});
      expect(
        jsonDecode(cache.entries['mtg-local:edition:m11']!.body)['format'],
        0,
      );
    },
  );
  test(
    'Seleção e dados têm limites; falha não troca snapshot anterior',
    () async {
      final library = EditionLibrary(MemoryCache());
      await library.select({'m11'});
      await library.save('m11', [fixture('a', 'm11')]);
      await expectLater(
        library.select({'aaa', 'bbb', 'ccc', 'ddd', 'eee', 'fff'}),
        throwsStateError,
      );
      await expectLater(
        library.save('m11', [fixture('wrong', 'dsk')]),
        throwsStateError,
      );
      expect(library.snapshots['m11']!.cards.single.id, 'a');
    },
  );
  test(
    'Nome sozinho fica inferido; evidência fora da preferência amplia busca',
    () async {
      final library = EditionLibrary(MemoryCache());
      await library.select({'m11'});
      await library.save('m11', [fixture('local', 'm11')]);
      final api = FakeApi();
      final weak = await PrintResolver(
        api,
      ).resolve(reading(''), library: library, profile: ScanProfile.balanced);
      expect(weak.exactEvidence, false);
      final outside = await PrintResolver(api).resolve(
        reading('C 149 DSK EN'),
        library: library,
        profile: ScanProfile.balanced,
      );
      expect(outside.candidates.any((c) => c.card.id == 'local'), false);
      api.close();
    },
  );
  test(
    'Download pagina impressões e cancela antes da próxima página',
    () async {
      var calls = 0, current = true;
      final api = ScryfallClient(
        cache: MemoryCache(),
        client: MockClient((r) async {
          calls++;
          return http.Response(
            jsonEncode({
              'data': [fixture('$calls', 'm11').raw],
              'total_cards': 2,
              'has_more': calls == 1,
              'next_page': 'https://api.scryfall.com/cards/search?page=2',
            }),
            200,
          );
        }),
      );
      await expectLater(
        api.downloadEdition(
          'm11',
          current: () => current,
          progress: (n, total, bytes) {
            current = false;
          },
        ),
        throwsA(isA<ScryfallException>()),
      );
      expect(calls, 1);
      api.close();
    },
  );
  test(
    'Download completo preserva idiomas/variantes e rejeita paginação externa',
    () async {
      var calls = 0;
      final api = ScryfallClient(
        cache: MemoryCache(),
        client: MockClient((r) async {
          calls++;
          return http.Response(
            jsonEncode({
              'data': [fixture('$calls', 'm11').raw],
              'total_cards': 2,
              'has_more': calls == 1,
              'next_page': 'https://api.scryfall.com/cards/search?page=2',
            }),
            200,
          );
        }),
      );
      final cards = await api.downloadEdition(
        'm11',
        current: () => true,
        progress: (_, __, ___) {},
      );
      expect(cards.map((c) => c.id), ['1', '2']);
      api.close();
      final bad = ScryfallClient(
        cache: MemoryCache(),
        client: MockClient(
          (r) async => http.Response(
            jsonEncode({
              'data': [],
              'has_more': true,
              'next_page': 'https://example.com/cards/search',
            }),
            200,
          ),
        ),
      );
      await expectLater(
        bad.downloadEdition(
          'm11',
          current: () => true,
          progress: (_, __, ___) {},
        ),
        throwsA(isA<ScryfallException>()),
      );
      bad.close();
    },
  );
  test(
    'Dados vencidos são sinalizados e cancelamento preserva cache completo',
    () async {
      final cache = MemoryCache();
      final lib = EditionLibrary(cache);
      await lib.select({'m11'});
      await lib.save('m11', [fixture('old', 'm11')]);
      final entry = cache.entries['mtg-local:edition:m11']!;
      final data = jsonDecode(entry.body);
      data['downloaded_at'] = DateTime.now()
          .subtract(const Duration(days: 8))
          .toIso8601String();
      cache.entries['mtg-local:edition:m11'] = CacheEntry(
        jsonEncode(data),
        entry.expiresAt,
      );
      final loaded = EditionLibrary(cache);
      await loaded.load();
      expect(loaded.snapshots['m11']!.stale, true);
      final api = FakeApi();
      final result = await PrintResolver(
        api,
      ).resolve(reading('C 149 M11 EN'), library: loaded);
      expect(result.stale, true);
      api.close();
    },
  );
  test('API timeout aborts transport and releases serialized queue', () async {
    final client = ApiAbortClient();
    final api = ScryfallClient(
      cache: MemoryCache(),
      client: client,
      requestTimeout: const Duration(milliseconds: 20),
    );
    await expectLater(
      api.fuzzyName('Lightning Bolt'),
      throwsA(isA<ScryfallException>()),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(client.aborted, 1);
    expect(api.queued, 0);
    api.close();
  });
  test('Memory API cache also has a byte budget for large responses', () async {
    final cache = MemoryCache();
    final api = ScryfallClient(
      cache: cache,
      client: MockClient(
        (r) async => http.Response(
          jsonEncode({
            ...fixture(r.url.queryParameters['fuzzy']!, 'm11').raw,
            'padding': List.filled(2 * 1024 * 1024, 'a').join(),
          }),
          200,
        ),
      ),
    );
    for (final name in ['one', 'two', 'three']) {
      await api.fuzzyName(name);
      expect(api.hotPayloadBytes, lessThanOrEqualTo(8 * 1024 * 1024));
    }
    expect(cache.entries, hasLength(3));
    api.close();
  });
}
