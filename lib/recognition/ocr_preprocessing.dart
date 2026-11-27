import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Runs outside the UI isolate; dimensions also map OCR bounding boxes.
Map<String, Object> describeOcrImage(Uint8List bytes) {
  final decoded = img.decodeJpg(bytes)!;
  final small = img.copyResize(
    decoded,
    width: 96,
    height: 136,
    interpolation: img.Interpolation.average,
  );
  final luma = Uint8List(96 * 136);
  for (var y = 0; y < 136; y++) {
    for (var x = 0; x < 96; x++) {
      luma[y * 96 + x] = small.getPixel(x, y).luminance.round().clamp(0, 255);
    }
  }
  return {'width': decoded.width, 'height': decoded.height, 'luma': luma};
}

/// Bounded 2x footer fallback. Contrast normalization, not CLAHE or perspective correction.
Map<String, Object> enhanceOcrFooter(Uint8List bytes) {
  return prepareOcrFooter({'bytes': bytes});
}

/// Legacy path remains available for controlled A/B and fallback.
Map<String, Object> prepareOcrFooter(Map<String, Object> input) {
  final bytes = input['bytes'] as Uint8List;
  final decoded = img.decodeJpg(bytes)!;
  final top = (decoded.height * .75).floor();
  var region = img.copyCrop(
    decoded,
    x: 0,
    y: top,
    width: decoded.width,
    height: decoded.height - top,
  );
  region = img.grayscale(region);
  if (input['legacy'] != true && input['invertDark'] != false) {
    var sum = 0;
    var count = 0;
    for (final p in region) {
      sum += p.r.toInt();
      count++;
    }
    if (count > 0 && (sum / count) < 115) {
      region = img.invert(region);
    }
  }
  region = img.normalize(region, min: 0, max: 255);
  final width = (decoded.width * 2).clamp(1, 2048);
  region = input['legacy'] == true
      ? img.copyResize(
          region,
          width: width,
          interpolation: img.Interpolation.cubic,
        )
      : resizeGrayCubic(region, width);
  return {
    'bytes': Uint8List.fromList(img.encodeJpg(region, quality: 95)),
    'width': region.width,
    'height': region.height,
    'top': top / decoded.height,
    'fraction': (decoded.height - top) / decoded.height,
  };
}

/// Cubic grayscale interpolation avoids repeating identical RGB/alpha work.
/// Same geometry, sampling polynomial and boundary behavior as the image baseline.
/// No quality/resolution reduction. The pixel-equivalence regression covers borders.
img.Image resizeGrayCubic(img.Image source, int width) {
  final height = (width * source.height / source.width).round();
  final w = source.width, h = source.height;
  final gray = Uint8List(w * h);
  for (final p in source) {
    gray[p.y * w + p.x] = p.r.toInt();
  }
  final out = Uint8List(width * height * 3);
  final dx = w / width, dy = h / height;
  double pixel(int x, int y) =>
      x < 0 || y < 0 || x >= w || y >= h ? 0 : gray[y * w + x].toDouble();
  double cubic(double t, double a, double b, double c, double d) =>
      b +
      .5 *
          (t * (-a + c) +
              t * t * (2 * a - 5 * b + 4 * c - d) +
              t * t * t * (-a + 3 * b - 3 * c + d));
  var offset = 0;
  for (var oy = 0; oy < height; oy++) {
    final fy = oy * dy, y = fy.toInt(), ty = fy - y;
    for (var ox = 0; ox < width; ox++) {
      final fx = ox * dx, x = fx.toInt(), tx = fx - x;
      final center = pixel(x, y);
      final prev = cubic(
        tx,
        x == 0 || y == 0 ? center : pixel(x - 1, y - 1),
        x == 0 ? center : pixel(x, y - 1),
        y == 0 || x + 1 >= w ? center : pixel(x + 1, y - 1),
        y == 0 || x + 2 >= w ? center : pixel(x + 2, y - 1),
      );
      final current = cubic(
        tx,
        x == 0 ? center : pixel(x - 1, y),
        center,
        x + 1 >= w ? center : pixel(x + 1, y),
        x + 2 >= w ? center : pixel(x + 2, y),
      );
      double row(int yy) => cubic(
        tx,
        x == 0 || yy >= h ? center : pixel(x - 1, yy),
        yy >= h ? center : pixel(x, yy),
        x + 1 >= w || yy >= h ? center : pixel(x + 1, yy),
        x + 2 >= w || yy >= h ? center : pixel(x + 2, yy),
      );
      final value = cubic(
        ty,
        prev,
        current,
        row(y + 1),
        row(y + 2),
      ).toInt().clamp(0, 255);
      out[offset++] = value;
      out[offset++] = value;
      out[offset++] = value;
    }
  }
  return img.Image.fromBytes(
    width: width,
    height: height,
    bytes: out.buffer,
    numChannels: 3,
    order: img.ChannelOrder.rgb,
  );
}
