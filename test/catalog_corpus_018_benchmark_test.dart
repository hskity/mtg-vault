import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:mtg_vault/data/local_catalog.dart';
import 'package:mtg_vault/data/catalog_distribution.dart';
import 'package:mtg_vault/recognition/frame_quality.dart';
import 'edition_library_test.dart' show MemoryCache;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final folder = Platform.environment['MTG_CATALOG_CORPUS'];
  test(
    'Profile prepared official corpus through real signed update path (not phone performance)',
    () async {
      final root = Directory(folder!);
      final temp = await Directory.systemTemp.createTemp('mtg_corpus_bench_');
      final catalog = LocalCatalog(
        MemoryCache(),
        folder: Directory('${temp.path}/legacy'),
      );
      final calls = <String>[];
      final client = MockClient((request) async {
        calls.add(request.url.path);
        final file = File('${root.path}/${request.url.path.substring(1)}');
        return await file.exists()
            ? http.Response.bytes(await file.readAsBytes(), 200)
            : http.Response('', 404);
      });
      final sync = CatalogDistribution(
        catalog,
        folder: Directory('${temp.path}/packages'),
        client: client,
      );
      try {
        final watch = Stopwatch()..start();
        await sync.synchronize(
          address: 'https://references.example/',
          current: () => true,
        );
        final loadMs = watch.elapsedMilliseconds;
        expect(catalog.cards.length, greaterThanOrEqualTo(35604));
        expect(catalog.referenceCount, greaterThan(10000));
        final files =
            Directory(
                '${root.path}/images',
              ).listSync().whereType<File>().toList()
              ..sort((a, b) => a.path.compareTo(b.path));
        final times = <int>[];
        var correct = 0;
        for (var i = 0; i < 30; i++) {
          final file = files[i * (files.length - 1) ~/ 29];
          final id = file.path.split('/').last.substring(0, 36);
          final small = img.copyResize(
            img.decodeJpg(file.readAsBytesSync())!,
            width: 96,
            height: 136,
            interpolation: img.Interpolation.linear,
          );
          final luma = Uint8List.fromList([
            for (var y = 0; y < 136; y++)
              for (var x = 0; x < 96; x++)
                small.getPixel(x, y).luminance.round(),
          ]);
          final timer = Stopwatch()..start();
          final match = catalog.match(FrameSample(luma, 96, 136));
          times.add(timer.elapsedMicroseconds);
          if (match.cards.any((c) => c.oracleId == catalog.cards[id]!.oracleId))
            correct++;
        }
        times.sort();
        calls.clear();
        watch.reset();
        await sync.synchronize(
          address: 'https://references.example/',
          current: () => true,
        );
        expect(calls, ['/channel.json']);
        print(
          'CORPUS_018_BENCH ${jsonEncode({'cards_with_legacy': catalog.cards.length, 'identities_with_legacy': catalog.identityCount, 'references_with_legacy': catalog.referenceCount, 'packages_with_legacy': catalog.packageCount, 'download_bytes': sync.installedBytes, 'initial_update_ms': loadMs, 'unchanged_check_ms': watch.elapsedMilliseconds, 'reference_samples': 30, 'oracle_in_suggestions': correct, 'match_median_us': times[15], 'match_p95_us': times[28], 'rss_bytes_test_process': ProcessInfo.currentRss, 'note': 'Notebook Flutter test/JIT; official images; no physical scan, thermal or phone accuracy claim'})}',
        );
      } finally {
        client.close();
        await temp.delete(recursive: true);
      }
    },
    skip: folder == null,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
