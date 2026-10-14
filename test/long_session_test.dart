import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/data/official_images.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/domain/card_print.dart';
import 'package:mtg_vault/domain/scan_draft.dart';
import 'package:mtg_vault/recognition/ocr_service.dart';
import 'package:mtg_vault/recognition/print_resolver.dart';
import 'package:mtg_vault/features/scanner/scanner_screen.dart'
    show sessionThumbnail;
import 'recognition_test.dart' show EmptyCache, fixture;

class SessionApi extends ScryfallClient {
  SessionApi() : super(cache: EmptyCache());
  @override
  Future<ScryfallResult<CardPrint?>> exactPrint(
    String set,
    String number,
    String language,
  ) async => ScryfallResult(
    CardPrint({
      ...fixture('print-$number', set).raw,
      'collector_number': number,
    }),
  );
  @override
  Future<ScryfallResult<List<CardPrint>>> possibleReprints(
    CardPrint card,
  ) async => ScryfallResult([]);
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  test(
    '100 leituras: resolução simulada, miniaturas e SQLite reais, rede de imagens bloqueada',
    () async {
      final dir = await Directory.systemTemp.createTemp('mtg_long_');
      var store = await CollectionStore.open(
        databasePath: '${dir.path}/session.db',
      );
      final api = SessionApi();
      final release = Completer<void>();
      final images = OfficialImageCache(
        folder: () async => Directory('${dir.path}/images'),
        requestTimeout: const Duration(minutes: 5),
        client: MockClient((r) async {
          await release.future;
          return http.Response.bytes([1], 200);
        }),
      );
      final tasks = <Future<File?>>[];
      final photo = Uint8List.fromList(
        img.encodeJpg(img.Image(width: 600, height: 840)),
      );
      final samples = <Map<String, int>>[];
      var photoBytes = 0;
      try {
        for (var i = 1; i <= 100; i++) {
          final total = Stopwatch()..start();
          final recognition = await PrintResolver(api).resolve(
            OcrReading('Lightning Bolt\nC $i M11 EN', [
              const OcrLine('Lightning Bolt', .05, .05),
              OcrLine('C $i M11 EN', .92, .05),
            ], photo: photo),
            deferVisualComparison: true,
          );
          expect(recognition.candidates, hasLength(1));
          final resolve = total.elapsedMicroseconds;
          final thumb = await compute(sessionThumbnail, photo);
          final thumbnail = total.elapsedMicroseconds - resolve;
          final draft = ScanDraft(
            id: '$i',
            candidates: recognition.candidates.map((c) => c.card).toList(),
            selected: recognition.suggestedPrint,
            date: DateTime.now(),
            identity: ['print:$i'],
            photo: thumb,
            needsPrintCheck: recognition.deferredPrintCheck,
          );
          final write = Stopwatch()..start();
          await store.saveScanDraft(draft);
          tasks.add(
            images.load(
              'https://cards.scryfall.io/small/front/a/b/$i.jpg',
              background: true,
            ),
          );
          photoBytes += thumb!.length;
          samples.add({
            'scan': i,
            'resolve_us': resolve,
            'thumbnail_us': thumbnail,
            'persist_us': write.elapsedMicroseconds,
            'total_us': total.elapsedMicroseconds,
            'pending': images.pending,
            'waiting': images.waiting,
            'photo_bytes': photoBytes,
          });
          expect(images.pending, lessThanOrEqualTo(3));
          expect(images.waiting, 0);
        }
        await store.close();
        store = await CollectionStore.open(
          databasePath: '${dir.path}/session.db',
        );
        final restored = await store.loadScanDrafts();
        expect(restored, hasLength(100));
        expect(restored.map((d) => d.selected!.id).toSet(), hasLength(100));
        expect(await store.totalQuantity(), 0);
        int percentile(List<int> values, double p) {
          values.sort();
          return values[((values.length - 1) * p).round()];
        }

        final groups = <String, Object>{};
        for (final entry in {
          'inicio': samples.take(20),
          'meio': samples.skip(40).take(20),
          'fim': samples.skip(80).take(20),
        }.entries) {
          groups[entry.key] = {
            for (final phase in [
              'resolve_us',
              'thumbnail_us',
              'persist_us',
              'total_us',
            ])
              phase: {
                'median': percentile(
                  entry.value.map((s) => s[phase]!).toList(),
                  .5,
                ),
                'p90': percentile(
                  entry.value.map((s) => s[phase]!).toList(),
                  .9,
                ),
              },
          };
        }
        final report = {
          'simulation':
              'mock OCR/API; real isolate thumbnail/SQLite; image HTTP blocked',
          'groups': groups,
          'images_peak': images.peakPending,
          'images_dropped': images.dropped,
          'photo_bytes': photoBytes,
          'candidates': 100,
          'samples': samples,
        };
        print('MTG_BENCH ${jsonEncode({...report}..remove('samples'))}');
        final output = Platform.environment['MTG_BENCH_OUTPUT'];
        if (output != null)
          await File(
            output,
          ).writeAsString(const JsonEncoder.withIndent('  ').convert(report));
      } finally {
        release.complete();
        await Future.wait(tasks);
        expect(images.pending, 0);
        expect(images.active, 0);
        images.close();
        api.close();
        await store.close();
        await dir.delete(recursive: true);
      }
    },
  );
}
