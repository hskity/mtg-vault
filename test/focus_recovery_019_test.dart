import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/recognition/frame_quality.dart';
import 'package:mtg_vault/recognition/quick_scan_gate.dart';
import 'scanner_017_test.dart' show structure;

FrameSample border(FrameSample s, int value) => FrameSample(
  Uint8List.fromList([
    for (var y = 0; y < s.height; y++)
      for (var x = 0; x < s.width; x++)
        x < 10 || x >= s.width - 10 || y < 10 || y >= s.height - 10
            ? value
            : s.pixels[y * s.width + x],
  ]),
  s.width,
  s.height,
);

void main() {
  test(
    'Stack border movement cannot block handheld stability or rearm same print',
    () {
      final a = border(structure(0), 0), b = border(structure(0), 255);
      expect(a.handheldDifference(b), greaterThan(14));
      expect(a.handheldDifference(b, inset: .12), 0);
      final quality = FrameQualityGate();
      final gate = QuickScanGate()
        ..accept(['print:a', 'oracle:a'], a)
        ..probed(Duration.zero);
      for (var ms = 0; ms <= 1000; ms += 100) {
        final sample = ms ~/ 100 % 2 == 0 ? a : b;
        quality.observe(sample, Duration(milliseconds: ms));
        gate.observe(sample, Duration(milliseconds: ms));
        expect(gate.changedCard, false);
        expect(gate.canAccept(['print:a', 'oracle:a']), false);
      }
      expect(quality.state.ready, true);
      expect(gate.shouldRead(b, const Duration(seconds: 1)), false);
    },
  );
  test(
    'New central art with identical border still rearms a different card',
    () {
      final gate = QuickScanGate()
        ..accept(['print:a'], border(structure(0), 100))
        ..probed(Duration.zero);
      final b = border(structure(1), 100);
      gate.observe(b, const Duration(milliseconds: 100));
      gate.observe(b, const Duration(milliseconds: 300));
      expect(gate.changedCard, true);
      expect(gate.shouldRead(b, const Duration(milliseconds: 300)), true);
      expect(gate.canAccept(['print:a']), false);
      expect(gate.canAccept(['print:b']), true);
    },
  );
}
