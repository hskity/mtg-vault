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
import 'package:mtg_vault/recognition/scan_profile.dart';
import 'package:mtg_vault/features/scanner/scanner_screen.dart'
    show sessionThumbnail;
import 'support/original_images_019.dart' as original;
import 'recognition_test.dart' show EmptyCache, fixture;

class MixedApi extends ScryfallClient {
  MixedApi() : super(cache: EmptyCache());
  @override
  Future<ScryfallResult<CardPrint?>> exactPrint(
    String set,
    String number,
    String language,
  ) async => ScryfallResult(fixture('normal', 'm11'));
  @override
  Future<ScryfallResult<List<CardPrint>>> possibleReprints(
    CardPrint card,
  ) async => ScryfallResult([]);
  @override
  Future<ScryfallResult<List<CardPrint>>> searchPrints(
    String query, {
    int maxPages = 4,
  }) async =>
      ScryfallResult([fixture('normal', 'm11'), fixture('reprint', 'clb')]);
}

int quantile(List<int> values, double p) {
  values.sort();
  return values[((values.length - 1) * p).ceil()];
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  test(
    'Antes/depois: lote idêntico de 120 tentativas, fáceis/difíceis/repetidas/erro/rede bloqueada',
    () async {
      final output = <String, Object>{};
      for (final before in [true, false]) {
        final directory = await Directory.systemTemp.createTemp('mtg_mixed_');
        var store = await CollectionStore.open(
          databasePath: '${directory.path}/test.db',
        );
        final api = MixedApi();
        final release = Completer<void>();
        var networkCalls = 0;
        final client = MockClient((request) async {
          networkCalls++;
          await release.future;
          return http.Response.bytes([1, 2], 200);
        });
        final old = before
            ? original.OfficialImageCache(
                folder: () async => Directory('${directory.path}/images'),
                client: client,
              )
            : null;
        final modern = before
            ? null
            : OfficialImageCache(
                folder: () async => Directory('${directory.path}/images'),
                client: client,
                requestTimeout: const Duration(minutes: 2),
              );
        final images = <Future<File?>>[],
            drafts = <ScanDraft>[],
            samples = <Map<String, int>>[];
        final photo = Uint8List.fromList(
          img.encodeJpg(img.Image(width: 420, height: 590)),
        );
        final startRss = ProcessInfo.currentRss;
        var errors = 0,
            unresolved = 0,
            identified = 0,
            peak = 0,
            peakWaiting = 0;
        try {
          for (var i = 1; i <= 120; i++) {
            final timer = Stopwatch()..start();
            final kind = i % 12;
            // Same controlled OCR/API latency and inputs for both schedulers.
            await Future<void>.delayed(const Duration(milliseconds: 2));
            if (kind == 0) {
              errors++;
              samples.add({
                'attempt': i,
                'total_us': timer.elapsedMicroseconds,
                'rss': ProcessInfo.currentRss,
              });
              continue;
            }
            final reading = OcrReading(
              kind == 1
                  ? ''
                  : 'Lightning Bolt\n${kind == 2 ? '' : 'C 149 M11 EN'}',
              [
                if (kind != 1) const OcrLine('Lightning Bolt', .05, .05),
                if (kind != 1 && kind != 2)
                  const OcrLine('C 149 M11 EN', .92, .05),
              ],
              photo: photo,
            );
            final result = await PrintResolver(api).resolve(
              reading,
              deferVisualComparison: true,
              profile: ScanProfile.balanced,
            );
            final thumb = await compute(sessionThumbnail, photo);
            final d = ScanDraft(
              id: 'attempt-${i.toString().padLeft(3, '0')}',
              candidates: result.candidates.map((c) => c.card).toList(),
              selected: result.suggestedPrint,
              identity: [],
              date: DateTime.now(),
              photo: thumb,
              inferred:
                  !result.exactEvidence &&
                  !result.uniquePrintVerified &&
                  !result.standardAssumed,
              printChoiceBasis: result.standardAssumed
                  ? 'standard_assumed'
                  : null,
              needsPrintCheck: result.deferredPrintCheck,
            );
            if (d.unresolved)
              unresolved++;
            else
              identified++;
            await store.saveScanDraft(d);
            drafts.add(d);
            images.add(
              before
                  ? old!.load('https://cards.scryfall.io/small/mixed/$i.jpg')
                  : modern!.load(
                      'https://cards.scryfall.io/small/mixed/$i.jpg',
                      background: true,
                    ),
            );
            final pending = before ? old!.pending : modern!.pending,
                waiting = before ? old!.waiting : modern!.waiting;
            if (pending > peak) peak = pending;
            if (waiting > peakWaiting) peakWaiting = waiting;
            samples.add({
              'attempt': i,
              'total_us': timer.elapsedMicroseconds,
              'pending': pending,
              'waiting': waiting,
              'rss': ProcessInfo.currentRss,
            });
          }
          expect(identified, 100);
          expect(unresolved, 10);
          expect(errors, 10);
          await store.close();
          store = await CollectionStore.open(
            databasePath: '${directory.path}/test.db',
          );
          final recovered = await store.loadScanDrafts();
          expect(recovered, hasLength(110));
          expect(await store.totalQuantity(), 0);
          await expectLater(store.commitScanDrafts(), throwsStateError);
          expect(await store.loadScanDrafts(), hasLength(110));
          // Simulated review corrects unrecognized photos explicitly; no invented print at capture.
          final reviewTimer = Stopwatch()..start();
          for (final d in recovered.where((d) => d.unresolved)) {
            final chosen = fixture('normal', 'm11');
            if (!d.candidates.any((c) => c.id == chosen.id))
              d.candidates.add(chosen);
            d.selected = chosen;
            d.inferred = false;
          }
          for (final d in recovered) {
            d.needsPrintCheck = false;
          } // Explicit simulated review.
          await store.saveScanDrafts(recovered);
          await store.commitScanDrafts();
          expect(await store.totalQuantity(), 110);
          final reviewUs = reviewTimer.elapsedMicroseconds;
          final groups = <String, Object>{};
          for (final e in {
            'inicio': samples.take(24),
            'meio': samples.skip(48).take(24),
            'fim': samples.skip(96).take(24),
          }.entries) {
            final times = e.value.map((s) => s['total_us']!).toList();
            groups[e.key] = {
              'median_us': quantile(List.of(times), .5),
              'p95_us': quantile(List.of(times), .95),
              'rss_min': e.value
                  .map((s) => s['rss']!)
                  .reduce((a, b) => a < b ? a : b),
              'rss_max': e.value
                  .map((s) => s['rss']!)
                  .reduce((a, b) => a > b ? a : b),
            };
          }
          final totalUs =
              samples.fold<int>(0, (a, s) => a + s['total_us']!) + reviewUs;
          output[before ? 'fila_019' : 'fila_limitada'] = {
            'attempts': 120,
            'identified': identified,
            'unresolved': unresolved,
            'errors': errors,
            'network_calls': networkCalls,
            'peak_pending': peak,
            'peak_waiting': peakWaiting,
            'groups': groups,
            'start_rss': startRss,
            'end_rss': ProcessInfo.currentRss,
            'review_us': reviewUs,
            'simulated_cards_per_minute_with_review': 110 * 60000000 / totalUs,
            'samples': samples,
          };
          if (!before) {
            expect(peak, lessThanOrEqualTo(3));
            expect(peakWaiting, 0);
          } else
            expect(peak, greaterThan(100));
        } finally {
          release.complete();
          await Future.wait(images);
          old?.close();
          modern?.close();
          api.close();
          await store.close();
          await directory.delete(recursive: true);
        }
      }
      print(
        'MTG_MIXED ${jsonEncode(output.map((k, v) => MapEntry(k, Map.of(v as Map)..remove('samples'))))}',
      );
      final file = Platform.environment['MTG_MIXED_OUTPUT'];
      if (file != null)
        await File(
          file,
        ).writeAsString(const JsonEncoder.withIndent('  ').convert(output));
    },
  );
}
