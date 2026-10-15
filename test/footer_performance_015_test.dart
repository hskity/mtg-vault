import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mtg_vault/recognition/ocr_preprocessing.dart';

void main() {
  for (final size in [
    (7, 9, 13),
    (32, 44, 64),
    (121, 171, 88),
    (632, 221, 1264),
  ]) {
    test(
      'Grayscale cubic preserves baseline pixels, including borders: $size',
      () {
        final source = img.Image(width: size.$1, height: size.$2);
        for (final p in source) {
          final v = (p.x * 37 + p.y * 89) % 256;
          p
            ..r = v
            ..g = v
            ..b = v;
        }
        final old = img.copyResize(
          source,
          width: size.$3,
          interpolation: img.Interpolation.cubic,
        );
        final fast = resizeGrayCubic(source, size.$3);
        expect((fast.width, fast.height), (old.width, old.height));
        // Compare every pixel rather than just average similarity or a few samples.
        expect(
          fast.getBytes(order: img.ChannelOrder.rgb),
          old.getBytes(order: img.ChannelOrder.rgb),
        );
      },
    );
  }
  test(
    'Same JPEG/geometry with faster footer processing at phone-sized input',
    () async {
      final source = img.Image(width: 632, height: 883);
      for (final p in source) {
        p
          ..r = (p.x * 13 + p.y * 7) % 256
          ..g = (p.x * 11 + p.y * 5) % 256
          ..b = (p.x * 3 + p.y * 17) % 256;
      }
      // Different-sized inputs exercise cap and nonintegral interpolation in the tests above.
      final bytes = Uint8List.fromList(img.encodeJpg(source, quality: 95));
      final reports = <String, Object>{};
      Uint8List? expected;
      for (final legacy in [true, false]) {
        final timings = <int>[];
        for (var run = 0; run < 6; run++) {
          final clock = Stopwatch()..start();
          final result = prepareOcrFooter({'bytes': bytes, 'legacy': legacy});
          if (run > 0) timings.add(clock.elapsedMicroseconds);
          if (legacy)
            expected = result['bytes'] as Uint8List;
          else {
            expect(result['bytes'], expected);
            expect(result['width'], 1264);
            expect(result['top'], 662 / 883);
            expect(result['fraction'], 221 / 883);
          }
        }
        timings.sort();
        reports[legacy ? 'legacy' : 'optimized'] = {
          'runs': 5,
          'median_us': timings[2],
          'max_us': timings.last,
        };
      }
      print('MTG_FOOTER_BENCH ${jsonEncode(reports)}');
      final output = Platform.environment['MTG_FOOTER_BENCH_OUTPUT'];
      if (output != null)
        await File(output).writeAsString(
          jsonEncode({
            'limits':
                'Notebook synthetic image, prep only; same JPEG asserted, not native Android latency/accuracy.',
            'results': reports,
          }),
        );
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
