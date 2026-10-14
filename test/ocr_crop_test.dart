import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mtg_vault/recognition/ocr_service.dart';

void main() {
  test('Guia é mapeado para foto sem cortar a proporção da carta', () {
    final photo = img.Image(width: 900, height: 1200);
    final result = img.decodeJpg(
      cropForOcr({
        'bytes': Uint8List.fromList(img.encodeJpg(photo)),
        'viewportWidth': 300.0,
        'viewportHeight': 400.0,
        'left': 30.0,
        'top': 40.0,
        'width': 240.0,
        'height': 320.0,
      }),
    )!;
    expect(result.width, 720);
    expect(result.height, 960);
  });
  test('BoxFit.cover com foto mais estreita mantém área dentro da imagem', () {
    final photo = img.Image(width: 600, height: 1200);
    final result = img.decodeJpg(
      cropForOcr({
        'bytes': Uint8List.fromList(img.encodeJpg(photo)),
        'viewportWidth': 300.0,
        'viewportHeight': 400.0,
        'left': 30.0,
        'top': 40.0,
        'width': 240.0,
        'height': 320.0,
      }),
    )!;
    expect(result.width, 480);
    expect(result.height, 640);
  });
  test('Foto inválida é rejeitada', () {
    expect(() => cropForOcr({'bytes': Uint8List(0)}), throwsFormatException);
  });
}
