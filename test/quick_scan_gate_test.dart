import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/recognition/frame_quality.dart';
import 'package:mtg_vault/recognition/quick_scan_gate.dart';

FrameSample pattern(int offset) => FrameSample(
  Uint8List.fromList(
    List.generate(96 * 136, (i) => 60 + (i % 2) * 80 + offset),
  ),
  96,
  136,
);
FrameSample blank(int value) =>
    FrameSample(Uint8List.fromList(List.filled(96 * 136, value)), 96, 136);
void main() {
  test('Mesma carta não repete com tremor, foco ou frame escuro', () {
    final gate = QuickScanGate()..accept(['bolt'], pattern(0));
    for (var i = 0; i < 20; i++) {
      gate.observe(
        i.isEven ? pattern(10) : blank(0),
        Duration(milliseconds: i * 160),
      );
      expect(gate.canAccept(['bolt']), isFalse);
    }
    expect(gate.canAccept(['island']), isTrue);
  });
  test('Guia vazio confirmado libera cópia igual uma única vez', () {
    final gate = QuickScanGate()..accept(['bolt'], pattern(0));
    gate.observe(blank(170), Duration.zero);
    expect(gate.canAccept(['bolt']), isFalse);
    gate.observe(blank(170), const Duration(milliseconds: 160));
    gate.observe(blank(170), const Duration(milliseconds: 320));
    expect(gate.canAccept(['bolt']), isTrue);
    gate.accept(['bolt'], pattern(0));
    expect(gate.canAccept(['bolt']), isFalse);
  });
  test(
    'Frames espaçados não provam retirada e candidato alternativo não duplica',
    () {
      final gate = QuickScanGate()..restore(['bolt']);
      gate.observe(pattern(0), Duration.zero);
      gate.observe(blank(170), const Duration(seconds: 1));
      gate.observe(blank(170), const Duration(seconds: 2));
      expect(gate.canAccept(['bolt', 'other']), isFalse);
    },
  );
  test('Cena parada reduz consultas e mudança visual antecipa sondagem', () {
    final gate = QuickScanGate()
      ..accept(['bolt'], pattern(0))
      ..probed(Duration.zero);
    expect(gate.shouldRead(pattern(0), const Duration(seconds: 1)), isFalse);
    expect(gate.shouldRead(pattern(25), const Duration(seconds: 1)), isTrue);
    expect(gate.shouldRead(pattern(0), const Duration(seconds: 3)), isTrue);
  });
  test('Pular bloqueia carta parada até mudança sustentada', () {
    final gate = QuickScanGate()..skip(pattern(0));
    for (var ms = 0; ms <= 640; ms += 160) {
      gate.observe(pattern(0), Duration(milliseconds: ms));
      expect(
        gate.shouldRead(pattern(0), Duration(milliseconds: ms + 1000)),
        isFalse,
      );
    }
    for (var ms = 800; ms <= 1280; ms += 160) {
      gate.observe(pattern(40), Duration(milliseconds: ms));
    }
    expect(gate.shouldRead(pattern(40), const Duration(seconds: 2)), isTrue);
  });
  test(
    'Impressão diferente pode entrar após troca visual; mesma impressão não duplica',
    () {
      final gate = QuickScanGate()
        ..accept(['print:regular', 'oracle:bolt'], pattern(0));
      for (var ms = 0; ms <= 480; ms += 160) {
        gate.observe(pattern(40), Duration(milliseconds: ms));
      }
      expect(gate.canAccept(['print:regular', 'oracle:bolt']), isFalse);
      expect(gate.canAccept(['print:alternate', 'oracle:bolt']), isTrue);
    },
  );
}
