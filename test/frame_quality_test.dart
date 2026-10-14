import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/recognition/frame_quality.dart';

FrameSample texture({int offset = 0}) => FrameSample(
  Uint8List.fromList(
    List.generate(96 * 136, (i) => 70 + ((i + i ~/ 96) % 2) * 60 + offset),
  ),
  96,
  136,
);

void main() {
  test(
    'Na mão aceita pequenos deslocamentos contínuos em menos de um segundo',
    () {
      final hand = FrameQualityGate();
      final precision = FrameQualityGate(mode: CaptureMode.precision);
      // Deslocamento de um pixel inverte a textura, sem alterar seus blocos médios.
      for (var ms = 0; ms <= 640; ms += 160) {
        final shifted = FrameSample(
          Uint8List.fromList(
            List.generate(
              96 * 136,
              (i) => 70 + ((i + i ~/ 96 + ms ~/ 160) % 2) * 60,
            ),
          ),
          96,
          136,
        );
        hand.observe(shifted, Duration(milliseconds: ms));
        precision.observe(shifted, Duration(milliseconds: ms));
      }
      expect(hand.state.ready, isTrue);
      expect(precision.state.ready, isFalse);
      hand.observe(texture(offset: 40), const Duration(milliseconds: 800));
      expect(hand.state.ready, isFalse);
    },
  );

  test('Na mão tolera variação moderada; trocar modo reinicia avaliação', () {
    final gate = FrameQualityGate();
    for (var ms = 0; ms <= 640; ms += 160) {
      gate.observe(
        texture(offset: ms ~/ 160 % 2 * 10),
        Duration(milliseconds: ms),
      );
    }
    expect(gate.state.ready, isTrue);
    gate.mode = CaptureMode.precision;
    expect(gate.state.ready, isFalse);
    expect(gate.fresh(const Duration(milliseconds: 640)), isFalse);
  });

  test(
    'Consulta só é liberada depois de 800 ms estáveis, com detalhe e luz',
    () {
      final gate = FrameQualityGate(mode: CaptureMode.precision);
      expect(gate.observe(texture(), Duration.zero).ready, isFalse);
      for (var ms = 160; ms <= 800; ms += 160) {
        expect(
          gate.observe(texture(), Duration(milliseconds: ms)).ready,
          isFalse,
        );
      }
      expect(
        gate.observe(texture(), const Duration(milliseconds: 960)).ready,
        isTrue,
      );
      expect(
        gate
            .observe(texture(offset: 20), const Duration(milliseconds: 1120))
            .signal,
        CaptureSignal.yellow,
      );
      expect(gate.state.ready, isFalse);
    },
  );

  test(
    'Imagem escura, reflexo e superfície sem detalhe nunca ficam verdes',
    () {
      for (final value in [10, 255, 110]) {
        final gate = FrameQualityGate(mode: CaptureMode.precision);
        for (var ms = 0; ms <= 2000; ms += 160) {
          expect(
            gate
                .observe(
                  FrameSample(
                    Uint8List.fromList(List.filled(96 * 136, value)),
                    96,
                    136,
                  ),
                  Duration(milliseconds: ms),
                )
                .signal,
            CaptureSignal.red,
          );
        }
      }
    },
  );

  test('Frame velho e retorno à câmera exigem estabilização nova', () {
    final gate = FrameQualityGate(mode: CaptureMode.precision);
    for (var ms = 0; ms <= 1120; ms += 160) {
      gate.observe(texture(), Duration(milliseconds: ms));
    }
    expect(gate.state.ready, isTrue);
    expect(gate.fresh(const Duration(seconds: 2)), isFalse);
    expect(gate.observe(texture(), const Duration(seconds: 2)).ready, isFalse);
    gate.reset();
    expect(gate.state.ready, isFalse);
  });

  test('Guia em sensor paisagem respeita rotação e stride do plano Y', () {
    final bytes = Uint8List(8 * 4);
    for (var y = 0; y < 4; y++) {
      for (var x = 0; x < 6; x++) {
        bytes[y * 8 + x] = y * 10 + x;
      }
    }
    final sample = sampleGuideLuminance(
      bytes: bytes,
      imageWidth: 6,
      imageHeight: 4,
      bytesPerRow: 8,
      bytesPerPixel: 1,
      rotation: 90,
      viewportWidth: 4,
      viewportHeight: 6,
      left: 0,
      top: 0,
      width: 4,
      height: 6,
    );
    expect(sample.pixels.first, 30);
    expect(sample.pixels.last, 5);
  });
}
