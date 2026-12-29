import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Rect, Size;

import '../domain/collection_card.dart';

/// Resultado da resolução de acabamento em camadas (Scryfall + rodapé + óptica HSV).
class FoilResolution {
  const FoilResolution({
    required this.finish,
    required this.lockedByScryfall,
    required this.source,
    required this.reason,
    this.opticalScore,
  });

  final CardFinish finish;
  final bool lockedByScryfall;
  final String source;
  final String reason;
  final double? opticalScore;

  bool get isFoil => finish != CardFinish.nonfoil;
  bool get isEtched => finish == CardFinish.etched;
}

/// Resolve o acabamento provável da carta combinando:
/// 1. Trava obrigatória do catálogo Scryfall (`availableFinishes`);
/// 2. Sinal explícito de rodapé (`★` vs `•`);
/// 3. Heurística óptica multi-frame HSV na caixa de arte.
FoilResolution resolveCardFinish({
  required List<String> availableFinishes,
  bool? footerIndicatesFoil,
  double? opticalSpecularityScore,
  double opticalFoilThreshold = 0.55,
}) {
  final normalized = <CardFinish>{};
  for (final raw in availableFinishes) {
    final lower = raw.trim().toLowerCase();
    for (final finish in CardFinish.values) {
      if (finish.name == lower) normalized.add(finish);
    }
  }
  if (normalized.isEmpty) normalized.add(CardFinish.nonfoil);

  final hasNonfoil = normalized.contains(CardFinish.nonfoil);
  final hasFoil = normalized.contains(CardFinish.foil);
  final hasEtched = normalized.contains(CardFinish.etched);

  CardFinish preferredFoilFinish() =>
      hasFoil ? CardFinish.foil : CardFinish.etched;

  // Regra 1: Trava obrigatória pelos acabamentos existentes no Scryfall.
  if (hasNonfoil && !hasFoil && !hasEtched) {
    return FoilResolution(
      finish: CardFinish.nonfoil,
      lockedByScryfall: true,
      source: 'scryfall_lock',
      reason:
          'Acabamento travado em Normal (edição sem versão Foil no Scryfall).',
      opticalScore: opticalSpecularityScore,
    );
  }
  if (!hasNonfoil && (hasFoil || hasEtched)) {
    final preferred = preferredFoilFinish();
    return FoilResolution(
      finish: preferred,
      lockedByScryfall: true,
      source: 'scryfall_lock',
      reason:
          'Acabamento travado em ${preferred == CardFinish.etched ? "Etched" : "Foil"} (edição exclusiva no Scryfall).',
      opticalScore: opticalSpecularityScore,
    );
  }

  // Regra 2: Sinal determinístico do rodapé (★ vs •) quando ambos existem.
  if (footerIndicatesFoil == true) {
    return FoilResolution(
      finish: preferredFoilFinish(),
      lockedByScryfall: false,
      source: 'footer_star',
      reason: 'Símbolo ★ detectado no rodapé da carta.',
      opticalScore: opticalSpecularityScore,
    );
  }
  if (footerIndicatesFoil == false) {
    return FoilResolution(
      finish: CardFinish.nonfoil,
      lockedByScryfall: false,
      source: 'footer_dot',
      reason: 'Símbolo • de carta normal detectado no rodapé.',
      opticalScore: opticalSpecularityScore,
    );
  }

  // Regra 3: Heurística óptica multi-frame HSV na caixa de arte.
  if (opticalSpecularityScore != null &&
      opticalSpecularityScore >= opticalFoilThreshold) {
    return FoilResolution(
      finish: preferredFoilFinish(),
      lockedByScryfall: false,
      source: 'optical_hsv',
      reason: 'Reflexo cromático foil detectado na caixa de arte.',
      opticalScore: opticalSpecularityScore,
    );
  }

  return FoilResolution(
    finish: CardFinish.nonfoil,
    lockedByScryfall: false,
    source: 'default_nonfoil',
    reason: 'Acabamento padrão Normal.',
    opticalScore: opticalSpecularityScore,
  );
}

/// Grade compacta HSV (24×18) amostrada exclusivamente da caixa de arte da carta.
class ArtBoxHsvFrame {
  const ArtBoxHsvFrame._({
    required this.hue,
    required this.sat,
    required this.val,
  });

  static const int gridWidth = 24;
  static const int gridHeight = 18;
  static const int cellCount = gridWidth * gridHeight;

  final Float32List hue;
  final Float32List sat;
  final Float32List val;

  /// Amostra a caixa de arte a partir de uma imagem RGB (valores packed `0xRRGGBB`/`0xAARRGGBB`).
  factory ArtBoxHsvFrame.fromRgbPixels({
    required int width,
    required int height,
    required int Function(int x, int y) rgbAt,
    double boxLeft = 0.14,
    double boxTop = 0.18,
    double boxRight = 0.86,
    double boxBottom = 0.55,
  }) {
    if (width <= 0 || height <= 0) {
      throw ArgumentError('Dimensões da imagem devem ser positivas.');
    }
    final hue = Float32List(cellCount);
    final sat = Float32List(cellCount);
    final val = Float32List(cellCount);

    final boxW = boxRight - boxLeft;
    final boxH = boxBottom - boxTop;
    for (var gy = 0; gy < gridHeight; gy++) {
      final ny = boxTop + (gy + 0.5) * boxH / gridHeight;
      final py = (ny * height).floor().clamp(0, height - 1);
      for (var gx = 0; gx < gridWidth; gx++) {
        final nx = boxLeft + (gx + 0.5) * boxW / gridWidth;
        final px = (nx * width).floor().clamp(0, width - 1);
        final rgb = rgbAt(px, py);
        final r = (rgb >> 16) & 0xff;
        final g = (rgb >> 8) & 0xff;
        final b = rgb & 0xff;
        _writeRgbAsHsv(r, g, b, gy * gridWidth + gx, hue, sat, val);
      }
    }
    return ArtBoxHsvFrame._(hue: hue, sat: sat, val: val);
  }

  /// Amostra a caixa de arte diretamente dos 3 planos YUV420 do preview usando a geometria do guia.
  static ArtBoxHsvFrame? fromYuv420({
    required int imageWidth,
    required int imageHeight,
    required int rotation,
    required Size viewport,
    required Rect guide,
    required Uint8List yBytes,
    required int yRowStride,
    required int yPixelStride,
    required Uint8List uBytes,
    required int uRowStride,
    required int uPixelStride,
    required Uint8List vBytes,
    required int vRowStride,
    required int vPixelStride,
    bool landscapeGuide = false,
  }) {
    if (imageWidth < 2 || imageHeight < 2) return null;
    if (!viewport.width.isFinite ||
        !viewport.height.isFinite ||
        viewport.width <= 0 ||
        viewport.height <= 0) {
      return null;
    }
    if (!guide.left.isFinite ||
        !guide.top.isFinite ||
        !guide.width.isFinite ||
        !guide.height.isFinite ||
        guide.width <= 0 ||
        guide.height <= 0) {
      return null;
    }
    if (yRowStride <= 0 ||
        uRowStride <= 0 ||
        vRowStride <= 0 ||
        yPixelStride <= 0 ||
        uPixelStride <= 0 ||
        vPixelStride <= 0) {
      return null;
    }
    if (yBytes.isEmpty || uBytes.isEmpty || vBytes.isEmpty) return null;

    final rot = ((rotation % 360) + 360) % 360;
    if (rot != 0 && rot != 90 && rot != 180 && rot != 270) return null;

    final boxLeft = landscapeGuide ? 0.18 : 0.14;
    const boxTop = 0.18;
    final boxRight = landscapeGuide ? 0.82 : 0.86;
    final boxBottom = landscapeGuide ? 0.72 : 0.55;

    final artLeft = guide.left + guide.width * boxLeft;
    final artTop = guide.top + guide.height * boxTop;
    final artWidth = guide.width * (boxRight - boxLeft);
    final artHeight = guide.height * (boxBottom - boxTop);
    if (artWidth <= 0 || artHeight <= 0) return null;

    final pw = (rot == 90 || rot == 270) ? imageHeight : imageWidth;
    final ph = (rot == 90 || rot == 270) ? imageWidth : imageHeight;
    final scale = math.max(viewport.width / pw, viewport.height / ph);
    final dx = (pw * scale - viewport.width) / 2;
    final dy = (ph * scale - viewport.height) / 2;

    final hue = Float32List(cellCount);
    final sat = Float32List(cellCount);
    final val = Float32List(cellCount);

    for (var gy = 0; gy < gridHeight; gy++) {
      final py = ((artTop + (gy + 0.5) * artHeight / gridHeight + dy) / scale)
          .floor()
          .clamp(0, ph - 1);
      for (var gx = 0; gx < gridWidth; gx++) {
        final px = ((artLeft + (gx + 0.5) * artWidth / gridWidth + dx) / scale)
            .floor()
            .clamp(0, pw - 1);
        final int sx;
        final int sy;
        switch (rot) {
          case 90:
            sx = py;
            sy = imageHeight - 1 - px;
          case 180:
            sx = imageWidth - 1 - px;
            sy = imageHeight - 1 - py;
          case 270:
            sx = imageWidth - 1 - py;
            sy = px;
          default:
            sx = px;
            sy = py;
        }
        if (sx < 0 || sx >= imageWidth || sy < 0 || sy >= imageHeight) {
          return null;
        }
        final yIdx = sy * yRowStride + sx * yPixelStride;
        final uvx = sx >> 1;
        final uvy = sy >> 1;
        final uIdx = uvy * uRowStride + uvx * uPixelStride;
        final vIdx = uvy * vRowStride + uvx * vPixelStride;
        if (yIdx < 0 ||
            yIdx >= yBytes.length ||
            uIdx < 0 ||
            uIdx >= uBytes.length ||
            vIdx < 0 ||
            vIdx >= vBytes.length) {
          return null;
        }
        final yy = math.max(0, yBytes[yIdx] - 16);
        final uu = uBytes[uIdx] - 128;
        final vv = vBytes[vIdx] - 128;
        final r = ((298 * yy + 409 * vv + 128) >> 8).clamp(0, 255);
        final g = ((298 * yy - 100 * uu - 208 * vv + 128) >> 8).clamp(0, 255);
        final b = ((298 * yy + 516 * uu + 128) >> 8).clamp(0, 255);
        _writeRgbAsHsv(r, g, b, gy * gridWidth + gx, hue, sat, val);
      }
    }

    return ArtBoxHsvFrame._(hue: hue, sat: sat, val: val);
  }

  static void _writeRgbAsHsv(
    int r,
    int g,
    int b,
    int index,
    Float32List hue,
    Float32List sat,
    Float32List val,
  ) {
    final rf = r / 255.0;
    final gf = g / 255.0;
    final bf = b / 255.0;
    final cMax = math.max(rf, math.max(gf, bf));
    final cMin = math.min(rf, math.min(gf, bf));
    final delta = cMax - cMin;

    val[index] = cMax;
    sat[index] = cMax <= 0.0 ? 0.0 : delta / cMax;

    var h = 0.0;
    if (delta > 1e-6) {
      if (cMax == rf) {
        h = 60.0 * (((gf - bf) / delta) % 6.0);
      } else if (cMax == gf) {
        h = 60.0 * (((bf - rf) / delta) + 2.0);
      } else {
        h = 60.0 * (((rf - gf) / delta) + 4.0);
      }
      if (h < 0.0) h += 360.0;
      if (h >= 360.0) h -= 360.0;
    }
    hue[index] = h;
  }
}

/// Rastreia uma janela deslizante de frames HSV da caixa de arte para distinguir
/// reflexo arco-íris foil de arte estática e de reflexo branco de sleeve/lâmpada.
class MultiFrameFoilTracker {
  MultiFrameFoilTracker({this.maxFrames = 5, this.minFrames = 3});

  final int maxFrames;
  final int minFrames;
  final List<ArtBoxHsvFrame> _frames = [];

  int get frameCount => _frames.length;

  void addFrame(ArtBoxHsvFrame frame) {
    if (_frames.length >= maxFrames) {
      _frames.removeAt(0);
    }
    _frames.add(frame);
  }

  void reset() => _frames.clear();

  /// Calcula score normalizado `[0.0 .. 1.0]` de especularidade cromática foil.
  /// Retorna `null` enquanto houver menos de [minFrames] frames acumulados.
  double? computeSpecularityScore() {
    final k = _frames.length;
    if (k < minFrames) return null;

    const n = ArtBoxHsvFrame.cellCount;
    var chromaticHighlightCount = 0;
    var whiteGlareCount = 0;
    var shiftingHueCount = 0;
    final shiftingRainbowBuckets = <int>{};

    for (var f = 0; f < k; f++) {
      final frame = _frames[f];
      for (var i = 0; i < n; i++) {
        final s = frame.sat[i];
        final v = frame.val[i];
        if (v > 0.85 && s >= 0.18) {
          chromaticHighlightCount++;
        }
        if (v > 0.88 && s < 0.12) {
          whiteGlareCount++;
        }
      }
    }

    for (var t = 1; t < k; t++) {
      final prev = _frames[t - 1];
      final curr = _frames[t];
      for (var i = 0; i < n; i++) {
        final sPrev = prev.sat[i];
        final sCurr = curr.sat[i];
        if (sPrev < 0.18 || sCurr < 0.18) continue;

        final vPrev = prev.val[i];
        final vCurr = curr.val[i];
        if (math.max(vPrev, vCurr) <= 0.78) continue;

        final diff = (curr.hue[i] - prev.hue[i]).abs();
        final dH = math.min(diff, 360.0 - diff);
        if (dH >= 18.0) {
          shiftingHueCount++;
          if (vPrev > 0.82 && sPrev >= 0.20) {
            shiftingRainbowBuckets.add((prev.hue[i] ~/ 60).clamp(0, 5));
          }
          if (vCurr > 0.82 && sCurr >= 0.20) {
            shiftingRainbowBuckets.add((curr.hue[i] ~/ 60).clamp(0, 5));
          }
        }
      }
    }

    final totalCellFrames = n * k;
    final totalTransitions = n * (k - 1);

    final chromaticHighlightRatio = chromaticHighlightCount / totalCellFrames;
    final whiteGlareRatio = whiteGlareCount / totalCellFrames;
    final shiftingHueRatio =
        totalTransitions == 0 ? 0.0 : shiftingHueCount / totalTransitions;

    final shiftSignal = (shiftingHueRatio / 0.06).clamp(0.0, 1.0);
    final highlightSignal = (chromaticHighlightRatio / 0.10).clamp(0.0, 1.0);
    final rainbowSignal = (shiftingRainbowBuckets.length / 3.0).clamp(0.0, 1.0);

    final whiteGlarePenalty =
        (whiteGlareRatio * (1.0 - shiftSignal) * 0.45).clamp(0.0, 0.35);

    final rawScore =
        0.50 * shiftSignal +
        0.20 * highlightSignal * (0.25 + 0.75 * shiftSignal) +
        0.30 * rainbowSignal * shiftSignal;

    return (rawScore - whiteGlarePenalty).clamp(0.0, 1.0);
  }
}
