import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mtg_vault/data/api_cache.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'scryfall_client_test.dart' show MemoryCache, card;

void main() {
  for (final memory in [false, true]) {
    test(
      'Fresh ${memory ? "memory" : "disk"} cache bypasses unrelated blocked network',
      () async {
        final cache = MemoryCache();
        final release = Completer<void>(), entered = Completer<void>();
        final client = MockClient((r) async {
          if (r.url.pathSegments[2] == '999') {
            entered.complete();
            await release.future;
          }
          return http.Response(
            jsonEncode(card('id', number: r.url.pathSegments[2])),
            200,
          );
        });
        final api = ScryfallClient(cache: cache, client: client);
        if (memory) {
          await api.exactPrint('m11', '149', 'en');
        } else {
          cache.entries['https://api.scryfall.com/cards/m11/149/en'] =
              CacheEntry(
                jsonEncode(card('id')),
                DateTime.now().add(const Duration(days: 1)),
              );
        }
        final pending = api.exactPrint('m11', '999', 'en');
        await entered.future;
        try {
          final hit = await api
              .exactPrint('m11', '149', 'en')
              .timeout(const Duration(milliseconds: 100));
          expect(hit.value!.id, 'id');
          expect(api.queued, 1);
        } finally {
          release.complete();
          await pending;
          api.close();
          client.close();
        }
      },
    );
  }
  test(
    'Failed shared read releases its key and queue so explicit retry can succeed',
    () async {
      var calls = 0;
      final cache = MemoryCache();
      final client = MockClient((_) async {
        if (++calls == 1) throw http.ClientException('offline');
        return http.Response(jsonEncode(card('id')), 200);
      });
      final api = ScryfallClient(cache: cache, client: client);
      try {
        await expectLater(
          Future.wait([
            api.exactPrint('m11', '149', 'en'),
            api.exactPrint('m11', '149', 'en'),
          ]),
          throwsA(isA<ScryfallException>()),
        );
        expect(calls, 1);
        expect(api.queued, 0);
        expect((await api.exactPrint('m11', '149', 'en')).value!.id, 'id');
        expect(calls, 2);
      } finally {
        api.close();
        client.close();
      }
    },
  );
  test(
    '429 blocks network while fresh cache remains immediately usable',
    () async {
      final cache = MemoryCache();
      cache.entries['https://api.scryfall.com/cards/m11/149/en'] = CacheEntry(
        jsonEncode(card('id')),
        DateTime.now().add(const Duration(days: 1)),
      );
      var calls = 0;
      final client = MockClient((_) async {
        calls++;
        return http.Response('{}', 429, headers: {'retry-after': '60'});
      });
      final api = ScryfallClient(cache: cache, client: client);
      try {
        await expectLater(
          api.exactPrint('m11', '150', 'en'),
          throwsA(isA<ScryfallException>()),
        );
        expect((await api.exactPrint('m11', '149', 'en')).stale, false);
        await expectLater(
          api.exactPrint('m11', '151', 'en'),
          throwsA(isA<ScryfallException>()),
        );
        expect(calls, 1);
      } finally {
        api.close();
        client.close();
      }
    },
  );
  test(
    'Download cancelled during spacing does not start its request',
    () async {
      var calls = 0, current = true;
      final first = Completer<void>();
      final client = MockClient((_) async {
        calls++;
        first.complete();
        return http.Response('{}', 404);
      });
      final api = ScryfallClient(
        cache: MemoryCache(),
        client: client,
        requestInterval: const Duration(milliseconds: 500),
      );
      try {
        await api.editionInfo('m11').catchError((_) => <String, dynamic>{});
        final pending = api.downloadEdition(
          'm11',
          current: () => current,
          progress: (_, __, ___) {},
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));
        current = false;
        await expectLater(pending, throwsA(isA<ScryfallException>()));
        expect(calls, 1);
        expect(api.queued, 0);
      } finally {
        api.close();
        client.close();
      }
    },
  );
  test(
    '100 controlled new queries: configured 500ms versus 150ms, followed by warm reads',
    () async {
      final reports = <String, Object>{};
      for (final interval in [500, 150]) {
        final times = <int>[], warm = <int>[], starts = <int>[];
        final clock = Stopwatch()..start();
        final client = MockClient((r) async {
          starts.add(clock.elapsedMicroseconds);
          return http.Response(
            jsonEncode(
              card(
                'id-${r.url.pathSegments[2]}',
                number: r.url.pathSegments[2],
              ),
            ),
            200,
          );
        });
        final api = ScryfallClient(
          cache: MemoryCache(),
          client: client,
          requestInterval: Duration(milliseconds: interval),
        );
        try {
          for (var i = 1; i <= 100; i++) {
            final t = Stopwatch()..start();
            final result = await api.exactPrint('m11', '$i', 'en');
            expect(result.value!.collectorNumber, '$i');
            times.add(t.elapsedMicroseconds);
          }
          for (var i = 1; i <= 100; i++) {
            final t = Stopwatch()..start();
            await api.exactPrint('m11', '$i', 'en');
            warm.add(t.elapsedMicroseconds);
          }
          expect(starts, hasLength(100));
          final gaps = [
            for (var i = 1; i < starts.length; i++) starts[i] - starts[i - 1],
          ]..sort();
          expect(gaps.first, greaterThan((interval - 10) * 1000));
          times.sort();
          warm.sort();
          reports['${interval}ms'] = {
            'cold_queries': 100,
            'cold_median_us': (times[49] + times[50]) / 2,
            'cold_p95_us': times[94],
            'cold_total_us': times.reduce((a, b) => a + b),
            'warm_queries': 100,
            'warm_median_us': (warm[49] + warm[50]) / 2,
            'warm_p95_us': warm[94],
            'gap_min_us': gaps.first,
          };
        } finally {
          api.close();
          client.close();
        }
      }
      print('MTG_API_BENCH ${jsonEncode(reports)}');
      final output = Platform.environment['MTG_API_BENCH_OUTPUT'];
      if (output != null)
        await File(output).writeAsString(
          const JsonEncoder.withIndent('  ').convert({
            'limits':
                'Mock HTTP/memory cache; only configured spacing differs; not physical S22 throughput.',
            'results': reports,
          }),
        );
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
