import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'evidence.dart';
import 'frame_quality.dart';

class OcrLine {
  const OcrLine(this.text, this.top, this.left);
  final String text;
  final double top;
  final double left;
}

class OcrReading {
  const OcrReading(
    this.text,
    this.lines, {
    this.photo,
    this.thumbnail,
    this.quality,
    this.nameHint,
  });
  final String text;
  final String? nameHint;
  final List<OcrLine> lines;
  final Uint8List? photo, thumbnail;
  final FrameSample? quality;
}

typedef ReadingNameSelector = String? Function(OcrReading reading);

typedef SinglePrintForName = bool Function(String name);

bool needsEditionFooter(
  OcrReading reading,
  Map<String, Object> input, {
  bool singleVerifiedPrint = false,
}) {
  final evidence = CardEvidence.fromReading(reading, assumeEnglish: true);
  if (evidence.setCode != null &&
      evidence.number != null &&
      !evidence.numberCorrected &&
      !evidence.conflicting) {
    return false;
  }
  if (input['deadlineUtcMs'] case final int deadline) {
    if (DateTime.now().millisecondsSinceEpoch + 800 >= deadline) return false;
  }
  if (singleVerifiedPrint &&
      evidence.name != null &&
      !evidence.conflicting &&
      evidence.number == null &&
      evidence.setCode == null) {
    return false;
  }
  final name = reading.nameHint;
  final singleton = input['singlePrintForName'] as SinglePrintForName?;
  if (name != null &&
      !evidence.conflicting &&
      evidence.number == null &&
      evidence.setCode == null &&
      singleton?.call(name) == true) {
    return false;
  }
  return input['enhanceFooter'] != false ||
      input['selectiveFooter'] == true && name != null;
}

bool hasCjkHeader(OcrReading reading) => reading.lines.any(
  (l) =>
      l.top < .18 &&
      RegExp(r'[\u3040-\u30ff\u3400-\u9fff]{2,}').hasMatch(l.text),
);

Map<String, Object> prepareOcrTitle(Map<String, Object> input) {
  final source = img.decodeJpg(input['bytes'] as Uint8List)!;
  final title = img.copyCrop(
    source,
    x: 0,
    y: 0,
    width: source.width,
    height: (source.height * .42).round(),
  );
  final resized = img.copyResize(
    title,
    width: math.min(1400, source.width * 2),
    interpolation: img.Interpolation.linear,
  );
  return {
    'bytes': Uint8List.fromList(img.encodeJpg(resized, quality: 95)),
    'width': resized.width,
    'height': resized.height,
    'fraction': .42,
  };
}

OcrReading selectReadingName(OcrReading reading, Map<String, Object> input) {
  final select = input['selectName'] as ReadingNameSelector?;
  final name = select?.call(reading);
  return OcrReading(
    reading.text,
    reading.lines,
    photo: reading.photo,
    thumbnail: reading.thumbnail,
    quality: reading.quality,
    nameHint: name ?? reading.nameHint,
  );
}

Map<String, Object> rotateOcrImage(Map<String, Object> input) {
  final decoded = img.decodeImage(input['bytes'] as Uint8List);
  if (decoded == null) throw const FormatException('Imagem inválida.');
  final rotated = img.copyRotate(decoded, angle: input['rotation'] as int);
  return {
    'bytes': Uint8List.fromList(img.encodeJpg(rotated, quality: 95)),
    'width': rotated.width,
    'height': rotated.height,
  };
}

/// Transforma o guia da prévia com BoxFit.cover na área equivalente da foto.
img.Image _cropImage(Map<String, Object> input) {
  final bytes = input['bytes'] as Uint8List;
  if (bytes.length < 16) throw const FormatException('Foto inválida.');
  img.Image? photo;
  try {
    photo = img.decodeImage(bytes);
  } on RangeError {
    throw const FormatException('Foto inválida.');
  }
  if (photo == null) throw const FormatException('Foto inválida.');
  photo = img.bakeOrientation(photo);
  if (photo.width > photo.height) photo = img.copyRotate(photo, angle: 90);
  final vw = input['viewportWidth'] as double;
  final vh = input['viewportHeight'] as double;
  final scale = math.max(vw / photo.width, vh / photo.height);
  final dx = (photo.width * scale - vw) / 2;
  final dy = (photo.height * scale - vh) / 2;
  final x = (((input['left'] as double) + dx) / scale)
      .round()
      .clamp(0, photo.width - 1)
      .toInt();
  final y = (((input['top'] as double) + dy) / scale)
      .round()
      .clamp(0, photo.height - 1)
      .toInt();
  final w = ((input['width'] as double) / scale)
      .round()
      .clamp(1, photo.width - x)
      .toInt();
  final h = ((input['height'] as double) / scale)
      .round()
      .clamp(1, photo.height - y)
      .toInt();
  var cropped = img.copyCrop(photo, x: x, y: y, width: w, height: h);
  final maxWidth = input['maxOcrWidth'] as int?;
  if (maxWidth != null && maxWidth > 0 && cropped.width > maxWidth) {
    cropped = img.copyResize(
      cropped,
      width: maxWidth,
      interpolation: img.Interpolation.average,
    );
  }
  return cropped;
}

Uint8List cropForOcr(Map<String, Object> input) =>
    Uint8List.fromList(img.encodeJpg(_cropImage(input), quality: 95));

/// One decode for OCR crop, quality and persisted thumbnail, outside the UI isolate.
Map<String, Object> prepareOcrInput(Map<String, Object> input) {
  final cropped = _cropImage(input);
  final small = img.copyResize(
    cropped,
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
  return {
    'bytes': Uint8List.fromList(img.encodeJpg(cropped, quality: 95)),
    'width': cropped.width,
    'height': cropped.height,
    'luma': luma,
    'thumbnail': Uint8List.fromList(
      img.encodeJpg(img.copyResize(cropped, width: 252), quality: 65),
    ),
  };
}
