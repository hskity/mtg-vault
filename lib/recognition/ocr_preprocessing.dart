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
  region = img.normalize(region, min: 0, max: 255);
  region = img.copyResize(
    region,
    width: (decoded.width * 2).clamp(1, 2048),
    interpolation: img.Interpolation.cubic,
  );
  return {
    'bytes': Uint8List.fromList(img.encodeJpg(region, quality: 95)),
    'width': region.width,
    'height': region.height,
    'top': top / decoded.height,
    'fraction': (decoded.height - top) / decoded.height,
  };
}
