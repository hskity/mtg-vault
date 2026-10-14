import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mtg_vault/recognition/ocr_service.dart';
import 'package:mtg_vault/recognition/ocr_preprocessing.dart';
import 'package:mtg_vault/features/scanner/scanner_screen.dart'
    show sessionThumbnail;
import 'package:mtg_vault/recognition/scan_profile.dart';
import 'package:mtg_vault/recognition/print_resolver.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/domain/card_print.dart';
import 'package:mtg_vault/domain/scan_draft.dart';
import 'recognition_test.dart' show FakeApi, reading, fixture;

class CountReprints extends FakeApi {
  int checks = 0;
  @override
  Future<ScryfallResult<List<CardPrint>>> possibleReprints(
    CardPrint card,
  ) async {
    checks++;
    return super.possibleReprints(card);
  }
}

void main() {
  test(
    'Equilibrado completo não bloqueia captura em consulta de reimpressões; confirmação fica protegida',
    () async {
      final api = CountReprints();
      final result = await PrintResolver(
        api,
      ).resolve(reading('C 149 M11 EN'), profile: ScanProfile.balanced);
      expect(api.checks, 0);
      expect(result.deferredPrintCheck, true);
      expect(result.suggestedPrint!.id, 'original');
      final draft = ScanDraft(
        id: 'a',
        candidates: [fixture('a', 'm11')],
        selected: fixture('a', 'm11'),
        date: DateTime.now(),
        identity: [],
        needsPrintCheck: true,
      );
      expect(() => draft.toCollection(), throwsStateError);
      expect(draft.duplicate('b').needsPrintCheck, true);
      final restored = ScanDraft.fromRow(draft.toRow());
      expect(restored.needsPrintCheck, true);
      draft.needsPrintCheck = false;
      expect(draft.toCollection().scryfallId, 'a');
      final strict = await PrintResolver(
        api,
      ).resolve(reading('C 149 M11 EN'), profile: ScanProfile.rigorous);
      expect(api.checks, 1);
      expect(strict.deferredPrintCheck, false);
      api.close();
    },
  );
  test(
    'Preparação única mantém rodapé/geometria e gera miniatura/qualidade sem decodificar JPEG repetidamente',
    () {
      final photo = img.Image(width: 900, height: 1200);
      img.fill(photo, color: img.ColorRgb8(80, 120, 150));
      img.fillRect(
        photo,
        x1: 150,
        y1: 1000,
        x2: 750,
        y2: 1100,
        color: img.ColorRgb8(240, 230, 220),
      );
      final input = <String, Object>{
        'bytes': Uint8List.fromList(img.encodeJpg(photo)),
        'viewportWidth': 300.0,
        'viewportHeight': 400.0,
        'left': 30.0,
        'top': 40.0,
        'width': 240.0,
        'height': 320.0,
      };
      final prepared = prepareOcrInput(input);
      expect(prepared['width'], 720);
      expect(prepared['height'], 960);
      expect((prepared['luma'] as Uint8List).length, 96 * 136);
      expect(img.decodeJpg(prepared['thumbnail'] as Uint8List)!.width, 252);
      final capped = prepareOcrInput({...input, 'maxOcrWidth': 360});
      expect(capped['width'], 360);
      expect(capped['height'], 480);
      final decoded = img.decodeJpg(capped['bytes'] as Uint8List)!;
      expect(
        decoded.getPixel(180, 460).r,
        greaterThan(200),
        reason: 'footer region remains in crop',
      );
    },
  );
  test(
    'Benchmark same photo: old three-stage preparation versus one decode',
    () async {
      final image = img.Image(width: 1600, height: 2200);
      for (var y = 0; y < image.height; y++) {
        for (var x = 0; x < image.width; x++) {
          image.setPixelRgb(x, y, (x ~/ 8) % 255, (y ~/ 8) % 255, 120);
        }
      }
      final input = <String, Object>{
        'bytes': Uint8List.fromList(img.encodeJpg(image)),
        'viewportWidth': 320.0,
        'viewportHeight': 440.0,
        'left': 20.0,
        'top': 27.5,
        'width': 280.0,
        'height': 385.0,
      };
      final oldTimes = <int>[], newTimes = <int>[];
      for (var i = 0; i < 8; i++) {
        final old = Stopwatch()..start();
        final crop = await compute(cropForOcr, input);
        await compute(describeOcrImage, crop);
        await compute(sessionThumbnail, crop);
        oldTimes.add(old.elapsedMicroseconds);
        final modern = Stopwatch()..start();
        final prepared = await compute(prepareOcrInput, input);
        newTimes.add(modern.elapsedMicroseconds);
        expect(prepared['width'], 1400);
        expect(prepared['height'], 1925);
      }
      oldTimes.sort();
      newTimes.sort();
      final report = {
        'same_source_pixels': 1600 * 2200,
        'iterations': 8,
        'old_median_us': oldTimes[3],
        'old_p95_us': oldTimes[7],
        'new_median_us': newTimes[3],
        'new_p95_us': newTimes[7],
        'limits':
            'Linux image pipeline only; native camera/OCR/network excluded',
      };
      print('MTG_SPEED_012 ${jsonEncode(report)}');
      final output = Platform.environment['MTG_SPEED_OUTPUT'];
      if (output != null)
        await File(
          output,
        ).writeAsString(const JsonEncoder.withIndent('  ').convert(report));
    },
  );
}
