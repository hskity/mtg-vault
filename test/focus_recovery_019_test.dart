import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/recognition/frame_quality.dart';
import 'package:mtg_vault/recognition/focus_recovery.dart';
import 'package:mtg_vault/recognition/quick_scan_gate.dart';
import 'scanner_017_test.dart' show structure;

FrameSample smooth({int shift = 0}) => FrameSample(
  Uint8List.fromList([
    for (var y = 0; y < 136; y++)
      for (var x = 0; x < 96; x++) (45 + x * 2 + shift).clamp(0, 255),
  ]),
  96,
  136,
);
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
    'Persistent stable soft texture requests at most twice, four seconds apart',
    () {
      final focus = FocusRecovery();
      final requests = <int>[];
      for (var ms = 0; ms < 15000; ms += 100) {
        if (focus.observe(smooth(), Duration(milliseconds: ms))) {
          requests.add(ms);
          focus.requested(Duration(milliseconds: ms), automatic: true);
        }
      }
      expect(requests.length, 2);
      expect(requests.first, greaterThanOrEqualTo(1000));
      expect(requests.last - requests.first, greaterThanOrEqualTo(4000));
      focus.reset();
      expect(focus.settleUntil, Duration.zero);
    },
  );
  test(
    'Fresh sharp frames rearm a later blur episode, stream gaps do not trigger focus',
    () {
      final focus = FocusRecovery();
      focus.requested(Duration.zero, automatic: true);
      focus.requested(const Duration(seconds: 4), automatic: true);
      for (var ms = 5000; ms < 6500; ms += 100) {
        expect(focus.observe(structure(0), Duration(milliseconds: ms)), false);
      }
      expect(focus.observe(smooth(), const Duration(seconds: 7)), false);
      var requested = false;
      for (var ms = 7100; ms < 8500; ms += 100) {
        requested |= focus.observe(smooth(), Duration(milliseconds: ms));
      }
      expect(requested, true);
    },
  );
  test('Motion, dark, glare and uniform surfaces do not request autofocus', () {
    for (final kind in [0, 1, 2, 3]) {
      final focus = FocusRecovery();
      for (var ms = 0; ms < 6000; ms += 100) {
        final sample = kind == 0
            ? smooth(shift: (ms ~/ 100 % 2) * 30)
            : FrameSample(
                Uint8List.fromList(
                  List.filled(
                    96 * 136,
                    kind == 1
                        ? 10
                        : kind == 2
                        ? 250
                        : 120,
                  ),
                ),
                96,
                136,
              );
        expect(focus.observe(sample, Duration(milliseconds: ms)), false);
      }
    }
  });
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
