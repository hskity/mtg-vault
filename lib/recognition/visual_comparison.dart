import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Assinatura simples da região de arte; apenas ordena candidatos existentes.
/// Não identifica símbolos de set nem corrige perspectiva.
List<int> artSignature(Uint8List bytes) {
  if (bytes.length < 16) return [];
  img.Image? source;
  try {
    source = img.decodeImage(bytes);
  } on RangeError {
    return [];
  }
  if (source == null || source.width < 32 || source.height < 32) return [];
  final art = img.copyCrop(
    source,
    x: (source.width * .08).round(),
    y: (source.height * .15).round(),
    width: (source.width * .84).round(),
    height: (source.height * .38).round(),
  );
  final small = img.copyResize(art, width: 12, height: 8);
  return [
    for (final pixel in small) ...[
      pixel.r.toInt(),
      pixel.g.toInt(),
      pixel.b.toInt(),
    ],
  ];
}

double signatureSimilarity(List<int> a, List<int> b) {
  if (a.isEmpty || a.length != b.length) return 0;
  var difference = 0;
  for (var i = 0; i < a.length; i++) {
    difference += (a[i] - b[i]).abs();
  }
  return 1 - difference / (a.length * 255);
}
