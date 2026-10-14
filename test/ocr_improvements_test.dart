import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mtg_vault/recognition/evidence.dart';
import 'package:mtg_vault/recognition/ocr_preprocessing.dart';
import 'package:mtg_vault/recognition/print_resolver.dart';

import 'recognition_test.dart' show reading, FakeApi;

void main() {
  test('Repairs numeric fields without rewriting card names or set codes', () {
    for (final value in ['O149', 'I49', '01B9']) {
      final evidence = CardEvidence.fromReading(
        reading('C $value BRO EN', name: 'Illusion'),
      );
      expect(evidence.name, 'Illusion');
      expect(evidence.setCode, 'bro');
      expect(evidence.numberCorrected, true);
      expect(evidence.conflicting, false);
    }
    expect(CardEvidence.fromReading(reading('C O149 BRO EN')).number, '149');
    expect(
      CardEvidence.fromReading(reading('I49/249 © 2010 Wizards')).number,
      '149',
    );
    expect(CardEvidence.fromReading(reading('C 1O9 M11')).setCode, 'm11');
    expect(CardEvidence.fromReading(reading('C 1O9 M11')).number, '109');
  });
  test(
    'Preserves valid suffixes and does not infer numbers from copyright or words',
    () {
      for (final suffix in ['a', 'B', 'S', '★']) {
        final e = CardEvidence.fromReading(reading('C 0149$suffix M11 EN'));
        expect(e.number, '149${suffix.toLowerCase()}');
        expect(e.numberCorrected, false);
      }
      expect(
        CardEvidence.fromReading(reading('© 2010 Wizards')).number,
        isNull,
      );
      expect(CardEvidence.fromReading(reading('C SOIL BRO EN')).number, isNull);
      expect(
        CardEvidence.fromReading(
          reading('C 149 BRO EN C 150 BRO EN'),
        ).conflicting,
        true,
      );
    },
  );
  test('Corrected number never receives exact-evidence confidence', () async {
    final api = FakeApi();
    final result = await PrintResolver(api).resolve(reading('C O149 M11 EN'));
    expect(result.candidates.single.card.collectorNumber, '149');
    expect(result.exactEvidence, false);
    expect(result.eligibleForAuto, false);
    api.close();
  });
  test(
    'Footer crop preserves geometry, enlarges small text and caps memory',
    () {
      final image = img.Image(width: 200, height: 280);
      img.fill(image, color: img.ColorRgb8(80, 80, 80));
      img.fillRect(
        image,
        x1: 0,
        y1: 210,
        x2: 99,
        y2: 279,
        color: img.ColorRgb8(120, 120, 120),
      );
      final bytes = Uint8List.fromList(img.encodeJpg(image));
      final footer = enhanceOcrFooter(bytes);
      expect(footer['top'], .75);
      expect(footer['fraction'], .25);
      expect(footer['width'], 400);
      expect(footer['height'], 140);
      final out = img.decodeJpg(footer['bytes'] as Uint8List)!;
      expect(out.getPixel(50, 60).r, greaterThan(230));
      expect(out.getPixel(350, 60).r, lessThan(20));
      final details = describeOcrImage(bytes);
      expect(details['width'], 200);
      expect((details['luma'] as Uint8List).length, 96 * 136);
      final large = Uint8List.fromList(
        img.encodeJpg(img.Image(width: 1500, height: 2100)),
      );
      expect(enhanceOcrFooter(large)['width'], 2048);
    },
  );
}
