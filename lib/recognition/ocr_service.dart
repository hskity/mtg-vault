import 'dart:io';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;

import 'frame_quality.dart';
import 'evidence.dart';
import 'ocr_preprocessing.dart';
import 'scan_telemetry.dart';
import 'memory_capture.dart';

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
  });
  final String text;
  final List<OcrLine> lines;
  final Uint8List? photo, thumbnail;
  final FrameSample? quality;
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

class OcrService {
  TextRecognizer? _recognizer;
  Completer<void>? _active;
  bool _closed = false;
  bool get supportsMemoryFrames => !kIsWeb && Platform.isAndroid;
  final memoryBridge = MemoryImageBridge();

  Future<OcrReading> read(Map<String, Object> photoInput) async {
    if (_closed) throw StateError('OCR encerrado.');
    if (_active != null) throw StateError('OCR anterior ainda em andamento.');
    final active = Completer<void>();
    _active = active;
    try {
      return photoInput.containsKey('planes')
          ? await _readMemory(photoInput)
          : await _read(photoInput);
    } finally {
      _active = null;
      active.complete();
    }
  }

  Future<void> close() async {
    _closed = true;
    await _active?.future;
    await _recognizer?.close();
    _recognizer = null;
  }

  Future<OcrReading> _readMemory(Map<String, Object> input) async {
    final trace = input['trace'] as ScanAttemptTrace?;
    void checkDeadline() {
      if (_closed ||
          (input['deadlineUtcMs'] != null &&
              DateTime.now().millisecondsSinceEpoch >
                  (input['deadlineUtcMs'] as int)))
        throw StateError('Leitura encerrada ou vencida.');
    }

    checkDeadline();
    trace?.mark('prepare_start');
    final request = Map<String, Object>.of(input)
      ..remove('trace')
      ..remove('onPrepared');
    final details = await memoryBridge.prepare(request);
    final handle = details['handle'] as int;
    try {
      checkDeadline();
      trace?.mark('prepare_done', {
        'width': details['width'],
        'height': details['height'],
        'native_prepare_ms': details['prepare_ms'],
      });
      final quality = FrameSample(details['luma'] as Uint8List, 96, 136);
      final thumb = details['thumbnail'] as Uint8List;
      final hook = input['onPrepared'] as MemoryPrepared?;
      final plan = hook == null
          ? const MemoryReadPlan()
          : await hook(quality, thumb);
      checkDeadline();
      Future<OcrReading> region(String region) async {
        trace?.mark(
          region == 'footer' ? 'footer_native_start' : 'native_ocr_start',
          {'region': region},
        );
        final result = await memoryBridge.recognize(handle, region);
        checkDeadline();
        trace?.mark(
          region == 'footer' ? 'footer_native_done' : 'native_ocr_done',
          {'region': region, 'native_ms': result['native_ms']},
        );
        return OcrReading(
          result['text'] as String,
          [
            for (final raw in result['lines'] as List)
              OcrLine(
                raw['text'] as String,
                (raw['top'] as num).toDouble(),
                (raw['left'] as num).toDouble(),
              ),
          ],
          photo: thumb,
          thumbnail: thumb,
          quality: quality,
        );
      }

      var reading = await region(plan.titleNames.isEmpty ? 'full' : 'title');
      var evidence = CardEvidence.fromReading(reading, assumeEnglish: true);
      final agrees =
          evidence.name != null &&
          plan.titleNames.any(
            (n) => canonicalName(n) == canonicalName(evidence.name!),
          );
      if (plan.titleNames.isNotEmpty && !agrees) {
        trace?.mark('targeted_title_fallback');
        reading = await region('full');
        evidence = CardEvidence.fromReading(reading, assumeEnglish: true);
      }
      if (input['enhanceFooter'] != false &&
          !(plan.singleVerifiedPrint && agrees) &&
          (evidence.number == null ||
              evidence.setCode == null ||
              evidence.numberCorrected ||
              evidence.conflicting)) {
        trace?.mark('footer_retry_start');
        final footer = await region('footer');
        reading = OcrReading(
          '${reading.text}\n${footer.text}',
          [...reading.lines, ...footer.lines]
            ..sort((a, b) => a.top.compareTo(b.top)),
          photo: thumb,
          thumbnail: thumb,
          quality: quality,
        );
        trace?.mark('footer_retry_done');
      }
      return reading;
    } finally {
      await memoryBridge.release(handle);
    }
  }

  Future<OcrReading> _read(Map<String, Object> photoInput) async {
    final trace = photoInput['trace'] as ScanAttemptTrace?;
    trace?.mark('prepare_start');
    final timing = Stopwatch()..start();
    // Keep diagnostics callbacks on the UI isolate; only image inputs cross.
    final workerInput = trace == null
        ? photoInput
        : (Map<String, Object>.of(photoInput)..remove('trace'));
    final details = await compute(prepareOcrInput, workerInput);
    trace?.mark('prepare_done', {
      'width': details['width'],
      'height': details['height'],
    });
    final crop = details['bytes'] as Uint8List;
    final cropMs = timing.elapsedMilliseconds;
    final folder = await Directory.systemTemp.createTemp('mtg_ocr_');
    final recognizer = _recognizer ??= TextRecognizer(
      script: TextRecognitionScript.latin,
    );
    var footerUsed = false;
    try {
      final file = File('${folder.path}/card.jpg');
      trace?.mark('ocr_file_write_start');
      await file.writeAsBytes(crop);
      trace?.mark('ocr_file_write_done');
      trace?.mark('native_ocr_start');
      final result = await recognizer.processImage(
        InputImage.fromFilePath(file.path),
      );
      trace?.mark('native_ocr_done');
      final firstMs = timing.elapsedMilliseconds;
      final lines =
          result.blocks
              .expand((block) => block.lines)
              .map(
                (line) => OcrLine(
                  line.text,
                  line.boundingBox.top / (details['height'] as int),
                  line.boundingBox.left / (details['width'] as int),
                ),
              )
              .toList()
            ..sort((a, b) => a.top.compareTo(b.top));
      var text = result.text;
      final evidence = CardEvidence.fromReading(
        OcrReading(text, lines),
        assumeEnglish: true,
      );
      if (photoInput['enhanceFooter'] != false &&
          (photoInput['deadlineUtcMs'] == null ||
              DateTime.now().millisecondsSinceEpoch <
                  (photoInput['deadlineUtcMs'] as int)) &&
          (evidence.number == null ||
              evidence.setCode == null ||
              evidence.numberCorrected ||
              evidence.conflicting)) {
        footerUsed = true;
        trace?.mark('footer_retry_start');
        // At most one extra native OCR call, only when metadata is incomplete.
        try {
          trace?.mark('footer_prepare_start');
          final footer = await compute(prepareOcrFooter, {
            'bytes': crop,
            'legacy':
                photoInput['legacyFooter'] == true ||
                const bool.fromEnvironment('MTG_LEGACY_FOOTER'),
          });
          trace?.mark('footer_prepare_done', {
            'width': footer['width'],
            'height': footer['height'],
          });
          final footerFile = File('${folder.path}/footer.jpg');
          trace?.mark('footer_file_start');
          await footerFile.writeAsBytes(footer['bytes'] as Uint8List);
          trace?.mark('footer_file_done');
          trace?.mark('footer_native_start');
          final retry = await recognizer.processImage(
            InputImage.fromFilePath(footerFile.path),
          );
          trace?.mark('footer_native_done');
          final top = footer['top'] as double;
          final fraction = footer['fraction'] as double;
          lines.addAll(
            retry.blocks
                .expand((b) => b.lines)
                .map(
                  (line) => OcrLine(
                    line.text,
                    top +
                        line.boundingBox.top /
                            (footer['height'] as int) *
                            fraction,
                    line.boundingBox.left / (footer['width'] as int),
                  ),
                ),
          );
          lines.sort((a, b) => a.top.compareTo(b.top));
          text = '$text\n${retry.text}';
          trace?.mark('footer_retry_done');
        } catch (_) {
          trace?.mark('footer_retry_failed');
          // Optional enhancement must not discard the successful first pass.
        }
      }
      debugPrint(
        'MTG_OCR crop=${cropMs}ms first=${firstMs - cropMs}ms footer=${timing.elapsedMilliseconds - firstMs}ms footerUsed=$footerUsed',
      );
      return OcrReading(
        text,
        lines,
        photo: crop,
        thumbnail: details['thumbnail'] as Uint8List,
        quality: FrameSample(details['luma'] as Uint8List, 96, 136),
      );
    } finally {
      await folder.delete(recursive: true);
    }
  }
}
