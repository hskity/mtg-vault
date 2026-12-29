import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mtg_vault/data/api_cache.dart';
import 'package:mtg_vault/data/scryfall_client.dart';

class MemoryCache implements ApiCache {
  final entries = <String, CacheEntry>{};
  int reads = 0;
  @override
  Future<CacheEntry?> readCache(String key) async {
    reads++;
    return entries[key];
  }

  @override
  Future<void> writeCache(String key, CacheEntry entry) async {
    entries[key] = entry;
  }
}

Map<String, dynamic> card(String id, {String number = '149'}) => {
  'id': id,
  'name': 'Lightning Bolt',
  'set_name': 'Magic 2011',
  'set': 'm11',
  'collector_number': number,
  'lang': 'en',
  'games': ['paper'],
  'finishes': ['nonfoil', 'foil'],
};

void main() {
  test(
    'Consulta exata preserva sufixo e evita requisições repetidas',
    () async {
      var calls = 0;
      final cache = MemoryCache();
      final api = ScryfallClient(
        cache: cache,
        client: MockClient((request) async {
          calls++;
          expect(request.url.pathSegments, ['cards', 'm11', '149★', 'en']);
          expect(request.headers['Accept'], 'application/json');
          expect(request.headers['User-Agent'], contains('MTGVault'));
          return http.Response.bytes(
            utf8.encode(jsonEncode(card('a', number: '149★'))),
            200,
          );
        }),
      );
      final results = await Future.wait([
        api.exactPrint('m11', '149★', 'en'),
        api.exactPrint('m11', '149★', 'en'),
      ]);
      expect(results.every((result) => result.value?.id == 'a'), true);
      expect(calls, 1);
      expect(cache.reads, 1);
    },
  );

  test('Busca percorre páginas e mantém impressões distintas', () async {
    final api = ScryfallClient(
      cache: MemoryCache(),
      client: MockClient((request) async {
        final second = request.url.queryParameters['page'] == '2';
        if (!second) {
          expect(request.url.queryParameters['unique'], 'prints');
          expect(request.url.queryParameters['include_multilingual'], 'true');
        }
        return http.Response(
          jsonEncode({
            'data': [card(second ? 'b' : 'a')],
            'has_more': !second,
            if (!second)
              'next_page': 'https://api.scryfall.com/cards/search?page=2',
          }),
          200,
        );
      }),
    );
    expect((await api.searchPrints('Lightning Bolt')).value.map((c) => c.id), [
      'a',
      'b',
    ]);
    await expectLater(
      api.searchPrints('Lightning Bolt', maxPages: 1),
      throwsA(isA<ScryfallException>()),
    );
  });

  test('Cache vencido é identificado em falha de rede', () async {
    final cache = MemoryCache();
    cache.entries['https://api.scryfall.com/cards/m11/149/en'] = CacheEntry(
      jsonEncode(card('a')),
      DateTime.utc(2020),
    );
    final api = ScryfallClient(
      cache: cache,
      client: MockClient((_) async {
        throw http.ClientException('offline');
      }),
    );
    final result = await api.exactPrint('m11', '149', 'en');
    expect(result.stale, true);
    expect(result.value?.id, 'a');
  });

  test('429 inicia pausa e não repete a chamada automaticamente', () async {
    var calls = 0;
    final api = ScryfallClient(
      cache: MemoryCache(),
      client: MockClient((_) async {
        calls++;
        return http.Response('{}', 429, headers: {'retry-after': '60'});
      }),
    );
    await expectLater(
      api.exactPrint('m11', '149', 'en'),
      throwsA(isA<ScryfallException>()),
    );
    await expectLater(
      api.exactPrint('m11', '150', 'en'),
      throwsA(isA<ScryfallException>()),
    );
    expect(calls, 1);
  });

  test('printsOf busca todas as impressões pelo nome exato', () async {
    final api = ScryfallClient(
      cache: MemoryCache(),
      client: MockClient((request) async {
        expect(request.url.path, '/cards/search');
        expect(request.url.queryParameters['q'], '(!"Sol Ring") game:paper');
        expect(request.url.queryParameters['unique'], 'prints');
        expect(request.url.queryParameters['include_multilingual'], 'true');
        return http.Response(
          jsonEncode({
            'data': [
              {
                'id': 'sol-cmm',
                'name': 'Sol Ring',
                'set_name': 'Commander Masters',
                'set': 'cmm',
                'collector_number': '410',
                'lang': 'en',
                'games': ['paper'],
                'finishes': ['nonfoil', 'foil'],
              },
            ],
            'has_more': false,
          }),
          200,
        );
      }),
    );
    final res = await api.printsOf('Sol Ring');
    expect(res.value.single.id, 'sol-cmm');
    expect(() => api.printsOf('  '), throwsArgumentError);
  });
}
