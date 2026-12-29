import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../data/sync_client.dart';
import 'ocr_models.dart';

export 'ocr_models.dart';

class OcrService {
  bool get supportsMemoryFrames => false;

  String get _ocrEndpoint => '${SyncClient.defaultServerUrl}/ocr/scan';

  Future<OcrReading> read(Map<String, Object> photoInput) async {
    final bytes = photoInput['bytes'] as Uint8List?;
    if (bytes == null || bytes.isEmpty) {
      throw const FormatException('Imagem vazia para OCR.');
    }
    final response = await http
        .post(
          Uri.parse(_ocrEndpoint),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'image_base64': base64Encode(bytes)}),
        )
        .timeout(const Duration(seconds: 15));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('Falha no OCR do servidor (${response.statusCode}).');
    }
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final text = (body['text'] as String? ?? '').trim();
    final rawLines = (body['lines'] as List? ?? const [])
        .map((e) => e.toString().trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final lines = <OcrLine>[
      for (var i = 0; i < rawLines.length; i++)
        OcrLine(
          rawLines[i],
          rawLines.length <= 1 ? 0.1 : i / rawLines.length,
          0.08,
        ),
    ];
    return OcrReading(text, lines, photo: bytes);
  }

  Future<String> readFullImageText(Uint8List imageBytes) async {
    final reading = await read({'bytes': imageBytes});
    return reading.text;
  }

  Future<void> close() async {}
}
