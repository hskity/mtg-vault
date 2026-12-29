import 'dart:io';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import 'frame_quality.dart';
import 'evidence.dart';
import 'ocr_models.dart';
import 'ocr_preprocessing.dart';
import 'scan_telemetry.dart';
import 'memory_capture.dart';
import 'ocr_language.dart';

export 'ocr_models.dart';

class OcrService {
  TextRecognizer? _recognizer, _japaneseRecognizer, _chineseRecognizer;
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
    await _japaneseRecognizer?.close();
    _japaneseRecognizer = null;
    await _chineseRecognizer?.close();
    _chineseRecognizer = null;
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
      ..remove('onPrepared')
      ..remove('selectName')
      ..remove('singlePrintForName')
      ..remove('ocrLanguage')
      ..remove('sidewaysTitle');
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
      final language =
          input['ocrLanguage'] as OcrLanguage? ?? OcrLanguage.automatic;
      var selectedRotation = 0;
      Future<OcrReading> region(
        String region, {
        int rotation = 0,
        String script = 'latin',
      }) async {
        trace?.mark(
          region == 'footer' ? 'footer_native_start' : 'native_ocr_start',
          {'region': region, 'rotation': rotation, 'script': script},
        );
        final result = await memoryBridge.recognize(
          handle,
          region,
          rotation: rotation,
          script: script,
        );
        checkDeadline();
        trace?.mark(
          region == 'footer' ? 'footer_native_done' : 'native_ocr_done',
          {
            'region': region,
            'rotation': rotation,
            'script': script,
            'native_ms': result['native_ms'],
          },
        );
        return selectReadingName(
          OcrReading(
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
          ),
          input,
        );
      }

      var reading = await region(
        plan.titleNames.isEmpty ? 'full' : 'title',
        script: language.script,
      );
      final evidence = CardEvidence.fromReading(reading, assumeEnglish: true);
      final agrees =
          evidence.name != null &&
          plan.titleNames.any(
            (n) => canonicalName(n) == canonicalName(evidence.name!),
          );
      if (plan.titleNames.isNotEmpty && !agrees) {
        trace?.mark('targeted_title_fallback');
        reading = await region('full', script: language.script);
      }
      if (input['selectName'] != null && reading.nameHint == null) {
        for (final option in ocrRetryPasses(
          language,
          sideways: input['sidewaysTitle'] == true,
        )) {
          checkDeadline();
          trace?.mark('adaptive_ocr_start', {
            'rotation': option.$1,
            'script': option.$2,
          });
          try {
            final retry = await region(
              option.$1 == 0 ? 'title' : 'full',
              rotation: option.$1,
              script: option.$2,
            );
            trace?.mark('adaptive_ocr_done', {
              'matched': retry.nameHint != null,
            });
            if (retry.nameHint != null) {
              reading = retry;
              selectedRotation = option.$1;
              break;
            }
            if (reading.nameHint == null &&
                !hasCjkHeader(reading) &&
                hasCjkHeader(retry)) {
              reading = retry;
              selectedRotation = option.$1;
            }
          } catch (_) {
            checkDeadline();
            trace?.mark('adaptive_ocr_failed');
          }
        }
      }
      final finalName = CardEvidence.fromReading(
        reading,
        assumeEnglish: true,
      ).name;
      if (needsEditionFooter(
        reading,
        input,
        singleVerifiedPrint:
            plan.singleVerifiedPrint &&
            finalName != null &&
            plan.titleNames.any(
              (n) => canonicalName(n) == canonicalName(finalName),
            ),
      )) {
        trace?.mark('footer_retry_start');
        try {
          final footer = await region('footer', rotation: selectedRotation);
          reading = OcrReading(
            '${reading.text}\n${footer.text}',
            [...reading.lines, ...footer.lines]
              ..sort((a, b) => a.top.compareTo(b.top)),
            photo: thumb,
            thumbnail: thumb,
            quality: quality,
            nameHint: reading.nameHint,
          );
          trace?.mark('footer_retry_done');
        } catch (_) {
          trace?.mark('footer_retry_failed');
        }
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
    final workerInput = Map<String, Object>.of(photoInput)
      ..remove('trace')
      ..remove('selectName')
      ..remove('singlePrintForName')
      ..remove('ocrLanguage')
      ..remove('sidewaysTitle');
    final details = await compute(prepareOcrInput, workerInput);
    trace?.mark('prepare_done', {
      'width': details['width'],
      'height': details['height'],
    });
    final crop = details['bytes'] as Uint8List;
    final cropMs = timing.elapsedMilliseconds;
    final folder = await Directory.systemTemp.createTemp('mtg_ocr_');
    final language =
        photoInput['ocrLanguage'] as OcrLanguage? ?? OcrLanguage.automatic;
    final recognizer = _recognizer ??= TextRecognizer(
      script: TextRecognitionScript.latin,
    );
    TextRecognizer forScript(String script) => switch (script) {
      'japanese' => _japaneseRecognizer ??= TextRecognizer(
        script: TextRecognitionScript.japanese,
      ),
      'chinese' => _chineseRecognizer ??= TextRecognizer(
        script: TextRecognitionScript.chinese,
      ),
      _ => recognizer,
    };
    var footerUsed = false;
    try {
      final file = File('${folder.path}/card.jpg');
      trace?.mark('ocr_file_write_start');
      await file.writeAsBytes(crop);
      trace?.mark('ocr_file_write_done');
      trace?.mark('native_ocr_start');
      final result = await forScript(
        language.script,
      ).processImage(InputImage.fromFilePath(file.path));
      trace?.mark('native_ocr_done');
      final firstMs = timing.elapsedMilliseconds;
      var lines =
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
      var selected = selectReadingName(OcrReading(text, lines), photoInput);
      var workingCrop = crop;
      if (photoInput['selectName'] != null && selected.nameHint == null) {
        for (final option in ocrRetryPasses(
          language,
          sideways: photoInput['sidewaysTitle'] == true,
        )) {
          if (_closed ||
              (photoInput['deadlineUtcMs'] != null &&
                  DateTime.now().millisecondsSinceEpoch >=
                      (photoInput['deadlineUtcMs'] as int)))
            break;
          trace?.mark('adaptive_ocr_start', {
            'rotation': option.$1,
            'script': option.$2,
          });
          try {
            trace?.mark('title_prepare_start');
            final rotated = option.$1 == 0
                ? await compute(prepareOcrTitle, {'bytes': crop})
                : await compute(rotateOcrImage, {
                    'bytes': crop,
                    'rotation': option.$1,
                  });
            trace?.mark('title_prepare_done');
            final retryFile = File('${folder.path}/retry.jpg');
            await retryFile.writeAsBytes(rotated['bytes'] as Uint8List);
            final retryRecognizer = forScript(option.$2);
            trace?.mark('native_ocr_start', {
              'script': option.$2,
              'rotation': option.$1,
            });
            final retry = await retryRecognizer.processImage(
              InputImage.fromFilePath(retryFile.path),
            );
            trace?.mark('native_ocr_done', {
              'script': option.$2,
              'rotation': option.$1,
            });
            final retryLines =
                retry.blocks
                    .expand((b) => b.lines)
                    .map(
                      (l) => OcrLine(
                        l.text,
                        l.boundingBox.top /
                            (rotated['height'] as int) *
                            ((rotated['fraction'] as double?) ?? 1),
                        l.boundingBox.left / (rotated['width'] as int),
                      ),
                    )
                    .toList()
                  ..sort((a, b) => a.top.compareTo(b.top));
            final candidate = selectReadingName(
              OcrReading(retry.text, retryLines),
              photoInput,
            );
            trace?.mark('adaptive_ocr_done', {
              'matched': candidate.nameHint != null,
            });
            if (candidate.nameHint != null ||
                !hasCjkHeader(selected) && hasCjkHeader(candidate)) {
              selected = candidate;
              lines = retryLines;
              text = retry.text;
              workingCrop = option.$1 == 0
                  ? crop
                  : rotated['bytes'] as Uint8List;
              if (candidate.nameHint != null) break;
            }
          } catch (_) {
            trace?.mark('adaptive_ocr_failed');
          }
        }
      }
      if (needsEditionFooter(selected, photoInput)) {
        footerUsed = true;
        trace?.mark('footer_retry_start');
        // At most one extra native OCR call, only when metadata is incomplete.
        try {
          trace?.mark('footer_prepare_start');
          final footer = await compute(prepareOcrFooter, {
            'bytes': workingCrop,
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
        nameHint: selected.nameHint,
      );
    } finally {
      await folder.delete(recursive: true);
    }
  }

  /// Lê texto completo de uma foto inteira (ex.: foto de decklist impressa ou na tela).
  Future<String> readFullImageText(Uint8List imageBytes) async {
    if (_closed) return '';
    final folder = await Directory.systemTemp.createTemp('mtg_ocr_list_');
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final file = File('${folder.path}/list.jpg');
      await file.writeAsBytes(imageBytes);
      final result = await recognizer.processImage(
        InputImage.fromFilePath(file.path),
      );
      final lines =
          result.blocks
              .expand((b) => b.lines)
              .toList()
            ..sort((a, b) => a.boundingBox.top.compareTo(b.boundingBox.top));
      return lines.map((l) => l.text.trim()).where((t) => t.isNotEmpty).join('\n');
    } finally {
      await recognizer.close();
      await folder.delete(recursive: true);
    }
  }
}
