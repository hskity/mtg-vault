import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/data/local_catalog.dart';
import 'package:mtg_vault/recognition/frame_quality.dart';
import 'edition_library_test.dart' show MemoryCache;

void main() {
  test(
    'Reference perturbation and bounded 10000-reference index benchmark (not physical accuracy)',
    () {
      final raw = File('assets/catalogs/starter_017.json').readAsBytesSync();
      final catalog = LocalCatalog.decode(
        MemoryCache(),
        raw,
        trustedCoverage: true,
      );
      final samples =
          jsonDecode(
                utf8.decode(
                  gzip.decode(
                    File(
                      'test/fixtures/catalog_luma_017.json.gz',
                    ).readAsBytesSync(),
                  ),
                ),
              )
              as List;
      var known = 0, top1 = 0, top8 = 0, negativeSuggestions = 0;
      final times = <int>[];
      for (final row in samples) {
        final p = (row['pixels'] as List).cast<int>();
        for (final variant in ['reference', 'brightness', 'shift2px']) {
          final pixels = Uint8List.fromList([
            for (var y = 0; y < 136; y++)
              for (var x = 0; x < 96; x++)
                variant == 'brightness'
                    ? (p[y * 96 + x] + 18).clamp(0, 255)
                    : variant == 'shift2px'
                    ? p[y * 96 + (x - 2).clamp(0, 95)]
                    : p[y * 96 + x],
          ]);
          final watch = Stopwatch()..start();
          final result = catalog.match(FrameSample(pixels, 96, 136));
          times.add(watch.elapsedMicroseconds);
          if (row['id'] == 'unknown') {
            if (result.cards.isNotEmpty) negativeSuggestions++;
            continue;
          }
          known++;
          if (result.cards.isNotEmpty &&
              result.cards.first.oracleId == catalog.cards[row['id']]!.oracleId)
            top1++;
          if (result.cards.any(
            (c) => c.oracleId == catalog.cards[row['id']]!.oracleId,
          ))
            top8++;
        }
      }
      expect(
        top8,
        greaterThan(known * .80),
      ); // broad smoke bound, never a physical recall claim
      final envelope = jsonDecode(utf8.decode(raw));
      final body = jsonDecode(envelope['payload']);
      final refs = body['references'] as List;
      // Existing metadata, expanded reference table only; validates bounded matching cost.
      body['references'] = List.generate(10000, (i) => refs[i % refs.length]);
      // Decode through the real integrity path.
      final payload = jsonEncode(body);
      final large = LocalCatalog.decode(MemoryCache(), _package(payload));
      final expanded = <int>[];
      final sample = FrameSample(
        Uint8List.fromList((samples.first['pixels'] as List).cast<int>()),
        96,
        136,
      );
      for (var i = 0; i < 15; i++) {
        final w = Stopwatch()..start();
        expect(large.match(sample).cards, isNotEmpty);
        expanded.add(w.elapsedMicroseconds);
      }
      times.sort();
      expanded.sort();
      print(
        'CATALOG_017_BENCH ${jsonEncode({'reference_variants': known, 'oracle_top1': top1, 'oracle_top8': top8, 'holdout_variants': 9, 'holdout_suggestions': negativeSuggestions, 'starter_median_us': times[times.length ~/ 2], 'starter_p95_us': times[(times.length * .95).floor()], '10000_median_us': expanded[7], '10000_p95_us': expanded[14], 'note': 'Notebook; public reference transformations; title OCR still required; no physical accuracy or phone speed claim'})}',
      );
    },
  );
}

Uint8List _package(String body) => Uint8List.fromList(
  utf8.encode(
    jsonEncode({
      'format': 1,
      'payload': body,
      'sha256': sha256.convert(utf8.encode(body)).toString(),
    }),
  ),
);
