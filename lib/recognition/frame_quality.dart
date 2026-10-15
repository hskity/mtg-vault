import 'dart:math' as math;
import 'dart:typed_data';

enum CaptureMode { handheld, precision }

enum CaptureSignal { red, yellow, green }

FrameSample sampleGuideLuminance({
  required Uint8List bytes,
  required int imageWidth,
  required int imageHeight,
  required int bytesPerRow,
  required int bytesPerPixel,
  required int rotation,
  required double viewportWidth,
  required double viewportHeight,
  required double left,
  required double top,
  required double width,
  required double height,
}) {
  const columns = 96, rows = 136;
  final rotated = rotation == 90 || rotation == 270;
  final pw = rotated ? imageHeight : imageWidth;
  final ph = rotated ? imageWidth : imageHeight;
  final scale = math.max(viewportWidth / pw, viewportHeight / ph);
  final dx = (pw * scale - viewportWidth) / 2;
  final dy = (ph * scale - viewportHeight) / 2;
  final pixels = Uint8List(columns * rows);
  for (var y = 0; y < rows; y++) {
    for (var x = 0; x < columns; x++) {
      final px = ((left + (x + .5) * width / columns + dx) / scale)
          .floor()
          .clamp(0, pw - 1);
      final py = ((top + (y + .5) * height / rows + dy) / scale).floor().clamp(
        0,
        ph - 1,
      );
      final (sx, sy) = switch (rotation) {
        90 => (py, imageHeight - 1 - px),
        270 => (imageWidth - 1 - py, px),
        180 => (imageWidth - 1 - px, imageHeight - 1 - py),
        _ => (px, py),
      };
      final offset = sy * bytesPerRow + sx * bytesPerPixel;
      if (offset < 0 || offset >= bytes.length)
        throw const FormatException('Frame de câmera incompleto.');
      pixels[y * columns + x] = bytes[offset];
    }
  }
  return FrameSample(pixels, columns, rows);
}

/// Amostra de luminância do guia, em retrato. Não identifica a carta ou edição.
class FrameSample {
  const FrameSample(this.pixels, this.width, this.height);
  final Uint8List pixels;
  final int width, height;

  double get brightness =>
      pixels.fold<double>(0, (sum, v) => sum + v) / pixels.length;

  double get contrast {
    final mean = brightness;
    return math.sqrt(
      pixels.fold<double>(0, (sum, v) => sum + (v - mean) * (v - mean)) /
          pixels.length,
    );
  }

  double get detail {
    var sum = 0.0;
    var count = 0;
    for (var y = 1; y < height - 1; y++) {
      for (var x = 1; x < width - 1; x++) {
        final i = y * width + x;
        sum +=
            (4 * pixels[i] -
                    pixels[i - 1] -
                    pixels[i + 1] -
                    pixels[i - width] -
                    pixels[i + width])
                .abs();
        count++;
      }
    }
    return count == 0 ? 0 : sum / count;
  }

  FrameSample get focusInterior {
    final x0 = (width * .16).floor(), y0 = (height * .16).floor();
    final w = width - 2 * x0, h = height - 2 * y0;
    final out = Uint8List(w * h);
    for (var y = 0; y < h; y++) {
      out.setRange(y * w, (y + 1) * w, pixels, (y + y0) * width + x0);
    }
    return FrameSample(out, w, h);
  }

  String? get problem {
    if (brightness < 35)
      return 'Pouca luz. Ilumine a carta ou ligue a lanterna.';
    if (brightness > 225 ||
        pixels.where((v) => v > 250).length / pixels.length > .35) {
      return 'Reflexo ou luz forte. Incline levemente a carta ou apague a lanterna.';
    }
    if (contrast < 12 || detail < 7) {
      return 'Pouco detalhe. Aproxime a carta e toque no guia para focar.';
    }
    return null;
  }

  // Blocos reduzem a sensibilidade a pequenas translações de letras e bordas.
  double handheldDifference(FrameSample other, {double inset = 0}) {
    if (width != other.width || height != other.height) return 255;
    var total = 0.0;
    var blocks = 0;
    final x0 = (width * inset).floor(), y0 = (height * inset).floor();
    final x1 = width - x0, y1 = height - y0;
    for (var y = y0; y < y1; y += 4) {
      for (var x = x0; x < x1; x += 4) {
        var current = 0, previous = 0, count = 0;
        for (var dy = y; dy < math.min(y + 4, y1); dy++) {
          for (var dx = x; dx < math.min(x + 4, x1); dx++) {
            current += pixels[dy * width + dx];
            previous += other.pixels[dy * width + dx];
            count++;
          }
        }
        total += (current - previous).abs() / count;
        blocks++;
      }
    }
    return blocks == 0 ? 0 : total / blocks;
  }

  /// Brightness-invariant structure in the art/title, aligned for hand jitter.
  /// A low-texture patch cannot establish a new physical card.
  double structuralDifference(FrameSample other) {
    if (width != other.width || height != other.height) return 100;
    double region(double top, double bottom) {
      final x0 = (width * .12).round(), x1 = (width * .88).round();
      final y0 = (height * top).round(), y1 = (height * bottom).round();
      var best = 100.0;
      for (final dy in [-2, 0, 2]) {
        for (final dx in [-2, 0, 2]) {
          var n = 0, a = 0.0, b = 0.0, aa = 0.0, bb = 0.0, ab = 0.0;
          for (var y = y0 + 3; y < y1 - 3; y += 2) {
            for (var x = x0 + 3; x < x1 - 3; x += 2) {
              final v = pixels[y * width + x].toDouble();
              final u = other.pixels[(y + dy) * width + x + dx].toDouble();
              n++;
              a += v;
              b += u;
              aa += v * v;
              bb += u * u;
              ab += v * u;
            }
          }
          if (n == 0) continue;
          final va = aa - a * a / n, vb = bb - b * b / n;
          if (va / n < 20 || vb / n < 20) continue;
          final correlation = ((ab - a * b / n) / math.sqrt(va * vb)).clamp(
            -1.0,
            1.0,
          );
          best = math.min(best, (1 - correlation) * 50);
        }
      }
      return best == 100 ? 0 : best;
    }

    return .78 * region(.17, .58) + .22 * region(.025, .145);
  }

  String? problemFor(CaptureMode mode) {
    if (mode == CaptureMode.precision) return problem;
    if (brightness < 20)
      return 'Pouca luz. Ilumine a carta ou ligue a lanterna.';
    if (brightness > 245) return 'Luz forte. Reduza o reflexo sobre a carta.';
    // Detalhe e contraste são orientações, não bloqueios no modo na mão.
    return null;
  }

  double difference(FrameSample other) {
    if (width != other.width || height != other.height) return 255;
    var total = 0;
    for (var i = 0; i < pixels.length; i++) {
      total += (pixels[i] - other.pixels[i]).abs();
    }
    return total / pixels.length;
  }
}

class CaptureReadiness {
  const CaptureReadiness(this.signal, this.message);
  final CaptureSignal signal;
  final String message;
  bool get ready => signal == CaptureSignal.green;
}

/// Qualidade de captura; não mede a confiança da identificação da impressão.
class FrameQualityGate {
  FrameQualityGate({CaptureMode mode = CaptureMode.handheld}) : _mode = mode;
  CaptureMode _mode;
  CaptureMode get mode => _mode;
  set mode(CaptureMode value) {
    if (_mode == value) return;
    _mode = value;
    reset();
  }

  FrameSample? _previous;
  Duration? _stableSince, _lastFrame;
  CaptureReadiness state = const CaptureReadiness(
    CaptureSignal.yellow,
    'Centralize a carta inteira no guia.',
  );

  void reset() {
    _previous = null;
    _stableSince = _lastFrame = null;
    state = const CaptureReadiness(
      CaptureSignal.yellow,
      'Centralize a carta inteira no guia.',
    );
  }

  bool fresh(Duration now) =>
      _lastFrame != null &&
      now - _lastFrame! <= const Duration(milliseconds: 600);

  CaptureReadiness observe(FrameSample sample, Duration now) {
    final previous = _previous;
    if (!fresh(now)) _stableSince = null;
    _previous = sample;
    _lastFrame = now;
    final problem = sample.problemFor(mode);
    if (problem != null) {
      _stableSince = null;
      return state = CaptureReadiness(CaptureSignal.red, problem);
    }
    if (previous == null ||
        (mode == CaptureMode.precision
            ? sample.difference(previous) > 4.5
            : sample.handheldDifference(previous, inset: .12) > 14)) {
      _stableSince = null;
      return state = CaptureReadiness(
        CaptureSignal.yellow,
        mode == CaptureMode.precision
            ? 'Segure o celular e a carta sem mover.'
            : 'Centralize a carta e reduza movimentos grandes.',
      );
    }
    _stableSince ??= now;
    if (now - _stableSince! <
        Duration(milliseconds: mode == CaptureMode.precision ? 800 : 240)) {
      return state = const CaptureReadiness(
        CaptureSignal.yellow,
        'Estabilizando… mantenha a posição.',
      );
    }
    return state = CaptureReadiness(
      CaptureSignal.green,
      mode == CaptureMode.precision
          ? 'Imagem estável. Confira as quatro bordas dentro do guia.'
          : 'Pronto para capturar. Pequenos movimentos são permitidos.',
    );
  }
}
