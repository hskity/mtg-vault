import 'dart:io';
import 'dart:isolate';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mtg_vault/recognition/ocr_service.dart';
import 'package:mtg_vault/recognition/evidence.dart';
import 'package:mtg_vault/recognition/scan_telemetry.dart';

Map<String, Object> result(List<(String, double)> rows) {
  Map<String, Object> block(String text, double top) => {
    'text': text,
    'rect': {'left': 5.0, 'top': top, 'right': 160.0, 'bottom': top + 10},
    'recognizedLanguages': <String>[],
    'points': <Object>[],
    'elements': <Object>[],
  };
  return {
    'text': rows.map((r) => r.$1).join('\n'),
    'blocks': [
      for (final row in rows)
        {
          ...block(row.$1, row.$2),
          'lines': [block(row.$1, row.$2)],
        },
    ],
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('google_mlkit_text_recognizer');
  for (final mode in ['complete', 'missing', 'failure', 'conflict']) {
    test('OCR footer fallback: $mode', () async {
      var reads = 0, closed = false;
      final paths = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'vision#closeTextRecognizer') {
              closed = true;
              return null;
            }
            reads++;
            final args = call.arguments as Map;
            final path = (args['imageData'] as Map)['path'] as String;
            paths.add(path);
            expect(File(path).existsSync(), true);
            if (reads == 1)
              return result([
                ('Lightning Bolt', 14),
                if (mode == 'complete') ('C 149 M11 EN', 250),
                if (mode == 'conflict') ('C 149', 250),
              ]);
            if (mode == 'failure')
              throw PlatformException(code: 'test-failure');
            return result([
              (mode == 'conflict' ? 'C 150 M11 EN' : 'C 149 M11 EN', 50),
            ]);
          });
      final diagnosticsPort = ReceivePort();
      try {
        final events = <Map<String, Object?>>[];
        final trace = ScanAttemptTrace(
          session: 'test',
          cycle: 1,
          attempt: 1,
          profile: 'balanced',
          captureMode: 'handheld',
          startUs: 0,
          nowUs: () => diagnosticsPort.hashCode,
          sink: events.add,
        );
        final ocr = OcrService();
        final reading = await ocr.read({
          'trace': trace,
          'bytes': Uint8List.fromList(
            img.encodeJpg(img.Image(width: 200, height: 280)),
          ),
          'viewportWidth': 200.0,
          'viewportHeight': 280.0,
          'left': 0.0,
          'top': 0.0,
          'width': 200.0,
          'height': 280.0,
        });
        expect(reads, mode == 'complete' ? 1 : 2);
        final phases = events.map((e) => e['event']).toList();
        expect(
          phases,
          containsAllInOrder([
            'prepare_start',
            'prepare_done',
            'ocr_file_write_start',
            'ocr_file_write_done',
            'native_ocr_start',
            'native_ocr_done',
          ]),
        );
        expect(phases.contains('footer_retry_start'), mode != 'complete');
        expect(phases.contains('footer_retry_failed'), mode == 'failure');
        await ocr.close();
        expect(closed, true);
        for (final path in paths) {
          expect(File(path).existsSync(), false);
        }
        final evidence = CardEvidence.fromReading(reading);
        expect(evidence.name, 'Lightning Bolt');
        if (mode == 'failure') {
          expect(evidence.number, isNull);
          expect(reading.text, 'Lightning Bolt');
        } else if (mode == 'conflict') {
          expect(evidence.conflicting, true);
          expect(evidence.number, isNull);
        } else {
          expect(evidence.number, '149');
          expect(evidence.setCode, 'm11');
        }
      } finally {
        diagnosticsPort.close();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      }
    });
  }
}
