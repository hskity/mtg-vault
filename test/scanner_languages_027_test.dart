import 'dart:convert';
import 'dart:io';
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/features/scanner/scanner_screen.dart';
import 'package:mtg_vault/recognition/ocr_language.dart';
import 'package:mtg_vault/recognition/ocr_service.dart';
import 'package:mtg_vault/recognition/memory_capture.dart';
import 'package:mtg_vault/recognition/printed_name_index.dart';
import 'quick_scanner_flow_test.dart' show FlowCamera, FlowApi, FlowOcr;
import 'session_workflow_new_test.dart' show UndoStore;
import 'session_actions_023_test.dart' show draft;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PrintedNameIndex names;
  setUpAll(() async => names = await PrintedNameIndex.load());

  test(
    'Exact simplified, traditional and short Japanese names preserve English identity',
    () {
      for (final pair in {
        '烬火藤蔓': 'Cindervines',
        '燼火藤蔓': 'Cindervines',
        '闪电击': 'Lightning Bolt',
        '稲妻': 'Lightning Bolt',
      }.entries) {
        final reading = OcrReading(pair.key, [OcrLine(pair.key, .04, .05)]);
        expect(names.selectTitle(reading), pair.value);
        expect(names.englishReading(reading).text, pair.key);
      }
      expect(
        names.selectTitle(
          const OcrReading('闪\n电\n击', [
            OcrLine('闪', .03, .05),
            OcrLine('电', .08, .05),
            OcrLine('击', .13, .05),
          ]),
        ),
        'Lightning Bolt',
      );
      expect(
        names.selectTitle(
          const OcrReading('烬火藤错', [OcrLine('烬火藤错', .03, .05)]),
        ),
        isNull,
      );
    },
  );

  for (final language in [
    OcrLanguage.automatic,
    OcrLanguage.japanese,
    OcrLanguage.chinese,
  ]) {
    test(
      'Memory OCR uses $language, shares one handle, and continues after an unmatched Japanese title',
      () async {
        final calls = <Map>[];
        var releases = 0;
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(MemoryImageBridge.channel, (
          call,
        ) async {
          if (call.method == 'prepare') {
            expect((call.arguments as Map).containsKey('ocrLanguage'), isFalse);
            return {
              'handle': 9,
              'luma': Uint8List(96 * 136),
              'thumbnail': Uint8List(20),
              'width': 632,
              'height': 883,
            };
          }
          if (call.method == 'release') {
            releases++;
            return null;
          }
          final args = Map.from(call.arguments as Map);
          calls.add(args);
          final script = args['script'];
          final text = language == OcrLanguage.japanese && script == 'japanese'
              ? '稲妻'
              : script == 'chinese'
              ? '闪电击'
              : script == 'japanese'
              ? '未知の名前'
              : 'Unknown';
          return {
            'text': text,
            'lines': [
              {'text': text, 'top': .04, 'left': .04},
            ],
            'native_ms': 1.0,
          };
        });
        final ocr = OcrService();
        try {
          final result = await ocr.read({
            'planes': <Object>[],
            'selectName': names.selectTitle,
            'enhanceFooter': false,
            'ocrLanguage': language,
          });
          expect(result.nameHint, 'Lightning Bolt');
          expect(releases, 1);
          expect(calls.length, language == OcrLanguage.automatic ? 4 : 1);
          if (language != OcrLanguage.automatic)
            expect(calls.first['script'], language.name);
          expect(calls.every((c) => c['handle'] == 9), isTrue);
        } finally {
          await ocr.close();
          messenger.setMockMethodCallHandler(MemoryImageBridge.channel, null);
        }
      },
    );
  }

  for (final size in [const Size(320, 640), const Size(390, 844)]) {
    testWidgets(
      'Camera guide and feedback stay outside controls on $size; rapid copies have one notice',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final previous = CameraPlatform.instance;
        final camera = FlowCamera();
        CameraPlatform.instance = camera;
        final store = UndoStore()..drafts.add(draft('original'));
        final api = FlowApi();
        try {
          await tester.pumpWidget(
            MaterialApp(
              home: MediaQuery(
                data: MediaQueryData(
                  size: size,
                  textScaler: TextScaler.linear(1.2),
                ),
                child: ScannerScreen(
                  store: store,
                  api: api,
                  quick: true,
                  ocr: FlowOcr(),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'initial layout');
          final guideFinder = find.byKey(const ValueKey('capture-guide'));
          final previewFinder = find.byKey(const ValueKey('scanner-preview'));
          final controlsFinder = find.byKey(const ValueKey('scanner-controls'));
          final before = tester.getRect(guideFinder);
          final preview = tester.getRect(previewFinder);
          expect(preview.contains(before.topLeft), isTrue);
          expect(preview.contains(before.bottomRight), isTrue);
          expect(before.overlaps(tester.getRect(controlsFinder)), isFalse);
          for (var i = 0; i < 3; i++) {
            await tester.tap(find.text('+1 cópia igual'));
            await tester.pumpAndSettle();
          }
          expect(tester.takeException(), isNull, reason: 'copy notice layout');
          expect(store.drafts, hasLength(4));
          expect(find.byType(SnackBar), findsNothing);
          final notice = find.byKey(const ValueKey('copy-notice'));
          expect(notice, findsOneWidget);
          expect(tester.getRect(notice).overlaps(before), isFalse);
          expect(tester.getRect(guideFinder), before);
          await tester.tap(find.text('Desfazer'));
          await tester.pumpAndSettle();
          expect(store.drafts, hasLength(3));
          expect(store.drafts.first.id, 'original');
          expect(find.byKey(const ValueKey('copy-notice')), findsNothing);
          await tester.tap(find.byTooltip('Carta deitada / Rooms'));
          await tester.pump();
          final horizontal = tester.getRect(guideFinder);
          expect(horizontal.width, greaterThan(horizontal.height));
          expect(horizontal.overlaps(tester.getRect(controlsFinder)), isFalse);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox());
          await tester.pump();
          camera.errors.add(const CameraErrorEvent(0, 'done'));
          await tester.pump();
          await camera.frames.close();
          await camera.errors.close();
          CameraPlatform.instance = previous;
          api.close();
          // Audio is intentionally independent of capture; drain its bounded timeouts.
          await tester.pump(const Duration(seconds: 2));
          await tester.pump(const Duration(seconds: 2));
        }
      },
    );
  }

  const reportPath = String.fromEnvironment('OCR_027_REPORT');
  test(
    'Native S22 replay resolves short CJK titles and rejects unreadable aliases',
    () {
      if (reportPath.isEmpty) return;
      final reports = (jsonDecode(File(reportPath).readAsStringSync()) as List)
          .cast<Map>();
      final fixtures =
          (jsonDecode(
                    File(
                      'test/fixtures/ocr_reference_027.json',
                    ).readAsStringSync(),
                  )
                  as List)
              .cast<Map>();
      for (final row in fixtures.where((r) => r['script'] != 'latin')) {
        final results = reports
            .where((r) => r['file'] == row['file'])
            .map(
              (r) => names.selectTitle(
                OcrReading(r['text'] as String, [
                  for (final line in r['lines'] as List)
                    OcrLine(
                      line['text'] as String,
                      (line['top'] as num).toDouble(),
                      (line['left'] as num).toDouble(),
                    ),
                ]),
              ),
            )
            .toList();
        if (row['file'] == 'm11149zhs.jpg' || row['file'] == 'm11149ja.jpg') {
          expect(
            results,
            contains(row['name']),
            reason: '${row['file']}: $results',
          );
        } else {
          // The measured OCR corrupts these titles; an identity must not be invented.
          expect(
            results.every((value) => value == null),
            isTrue,
            reason: '${row['file']}: $results',
          );
        }
      }
    },
    skip: reportPath.isEmpty
        ? 'Opt-in native device replay; run with OCR_027_REPORT.'
        : false,
  );
}
