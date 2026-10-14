import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mtg_vault/domain/card_print.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/recognition/ocr_service.dart';
import 'package:mtg_vault/recognition/print_resolver.dart';
import 'package:mtg_vault/recognition/scan_profile.dart';
import 'package:mtg_vault/recognition/visual_experiment.dart';
import 'package:mtg_vault/recognition/visual_comparison.dart';
import 'recognition_test.dart' show EmptyCache;

class PilotApi extends ScryfallClient {
  PilotApi(this.cards) : super(cache: EmptyCache());
  final List<CardPrint> cards;
  @override
  Future<ScryfallResult<CardPrint?>> exactPrint(
    String set,
    String number,
    String language,
  ) async => ScryfallResult(
    cards
        .where((c) => c.setCode == set && c.collectorNumber == number)
        .firstOrNull,
  );
  @override
  Future<ScryfallResult<List<CardPrint>>> possibleReprints(
    CardPrint card,
  ) async => ScryfallResult(
    cards
        .where(
          (c) =>
              c.id != card.id &&
              c.raw['illustration_id'] == card.raw['illustration_id'],
        )
        .toList(),
  );
}

void main() {
  test(
    'Piloto limitado: 3 impressões reais, arte alternativa/mesma arte e distorções sintéticas',
    () async {
      final fixture = Directory('test/fixtures/visual_pilot');
      final raw =
          jsonDecode(await File('${fixture.path}/cards.json').readAsString())
              as List;
      final cards = raw
          .map((c) => CardPrint(Map<String, dynamic>.from(c)))
          .toList();
      expect(cards, hasLength(3));
      expect(cards[0].raw['illustration_id'], cards[1].raw['illustration_id']);
      final references = <String, List<int>>{};
      var referenceBytes = 0;
      final prepare = Stopwatch()..start();
      final photos = <img.Image>[];
      for (var i = 0; i < cards.length; i++) {
        final bytes = await File(
          '${fixture.path}/reference_$i.jpg',
        ).readAsBytes();
        referenceBytes += bytes.length;
        references[cards[i].id] = artSignature(bytes);
        photos.add(img.decodeImage(bytes)!);
      }
      final prepareUs = prepare.elapsedMicroseconds;
      final api = PilotApi(cards);
      final samples = <Map<String, Object?>>[];
      try {
        for (var i = 0; i < cards.length; i++) {
          for (final scenario in [
            'original',
            'inclinado',
            'sleeve',
            'reflexo',
            'baixo_contraste',
          ]) {
            var photo = img.copyResize(photos[i], width: 180, height: 252);
            if (scenario == 'inclinado')
              photo = img.copyRotate(photo, angle: 10);
            final canvas = img.Image(width: 280, height: 400);
            img.fill(canvas, color: img.ColorRgb8(15, 15, 15));
            if (scenario == 'baixo_contraste')
              img.fill(canvas, color: img.ColorRgb8(180, 180, 180));
            img.compositeImage(canvas, photo, dstX: 40, dstY: 55);
            if (scenario == 'reflexo')
              img.fillRect(
                canvas,
                x1: 135,
                y1: 40,
                x2: 155,
                y2: 340,
                color: img.ColorRgba8(255, 255, 255, 180),
              );
            if (scenario == 'sleeve')
              img.drawRect(
                canvas,
                x1: 35,
                y1: 50,
                x2: 225,
                y2: 315,
                color: img.ColorRgb8(100, 100, 110),
                thickness: 4,
              );
            final input = Uint8List.fromList(img.encodeJpg(canvas));
            final elapsed = Stopwatch()..start();
            final corrected = rectifyCard({'bytes': input});
            final ids = rankVisual({
              'bytes': corrected ?? input,
              'references': references,
            });
            final visualUs = elapsed.elapsedMicroseconds;
            final ocr = OcrReading(
              '${cards[i].name}\nC ${cards[i].collectorNumber} ${cards[i].setCode.toUpperCase()} EN',
              [
                OcrLine(cards[i].name, .05, .05),
                OcrLine(
                  'C ${cards[i].collectorNumber} ${cards[i].setCode.toUpperCase()} EN',
                  .92,
                  .05,
                ),
              ],
            );
            final resolve = Stopwatch()..start();
            final result = await PrintResolver(api).resolve(
              ocr,
              profile: ScanProfile.balanced,
              deferVisualComparison: true,
              visualCandidates: cards.where((c) => ids.contains(c.id)).toList(),
            );
            final ocrUs = resolve.elapsedMicroseconds;
            expect(
              result.suggestedPrint?.id,
              cards[i].id,
              reason: 'OCR evidence must prevail in $scenario',
            );
            samples.add({
              'set': cards[i].setCode,
              'print': cards[i].id,
              'scenario': scenario,
              'corners_detected': corrected != null,
              'shortlist': ids,
              'source_in_shortlist': ids.contains(cards[i].id),
              'visual_us': visualUs,
              'resolver_with_simulated_ocr_us': ocrUs,
            });
          }
        }
      } finally {
        api.close();
      }
      int p(List<int> xs, double q) {
        xs.sort();
        return xs[((xs.length - 1) * q).ceil()];
      }

      final report = {
        'real_source_prints': cards
            .map(
              (c) => {
                'id': c.id,
                'set': c.setCode,
                'number': c.collectorNumber,
                'illustration': c.raw['illustration_id'],
              },
            )
            .toList(),
        'reference_bytes': referenceBytes,
        'signature_ints': references.values.fold<int>(
          0,
          (n, s) => n + s.length,
        ),
        'prepare_us': prepareUs,
        'visual_median_us': p(
          samples.map((s) => s['visual_us'] as int).toList(),
          .5,
        ),
        'visual_p95_us': p(
          samples.map((s) => s['visual_us'] as int).toList(),
          .95,
        ),
        'ocr_resolver_median_us': p(
          samples
              .map((s) => s['resolver_with_simulated_ocr_us'] as int)
              .toList(),
          .5,
        ),
        'limits':
            'Official small images; transformations synthetic; OCR/API simulated. Not physical accuracy or OCR latency. Only 3 references.',
        'samples': samples,
      };
      print('MTG_VISUAL_PILOT ${jsonEncode(report)}');
      final output = Platform.environment['MTG_VISUAL_OUTPUT'];
      if (output != null)
        await File(
          output,
        ).writeAsString(const JsonEncoder.withIndent('  ').convert(report));
    },
  );
}
