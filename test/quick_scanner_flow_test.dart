import 'dart:async';
import 'dart:io';

import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/core/app_theme.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/domain/card_print.dart';
import 'package:mtg_vault/domain/scan_draft.dart';
import 'package:mtg_vault/features/scanner/scanner_screen.dart';
import 'package:mtg_vault/recognition/ocr_service.dart';

import 'recognition_test.dart' show EmptyCache;
import 'scanner_guidance_test.dart' show PreviewCamera;

class FlowStore implements CollectionStore {
  final drafts = <ScanDraft>[];
  bool fail = false, failReset = false;
  @override
  Future<void> resetScanSession() async {
    if (failReset) throw StateError("Reset failed");
    drafts.clear();
  }

  @override
  Future<List<ScanDraft>> loadScanDrafts() async => List.of(drafts);
  @override
  Future<void> saveScanDraft(ScanDraft d) async {
    if (fail) throw StateError('Disk full');
    drafts.add(d);
  }

  @override
  dynamic noSuchMethod(Invocation i) =>
      throw StateError('Unexpected database call ${i.memberName}');
}

class FlowOcr extends OcrService {
  String name = 'Lightning Bolt', number = '149';
  bool failOnce = false;
  @override
  Future<OcrReading> read(Map<String, Object> request) async {
    if (failOnce) {
      failOnce = false;
      throw StateError('Transient OCR failure');
    }
    return OcrReading('$name\nC $number M11', [
      OcrLine(name, .05, .05),
      OcrLine('C $number M11', .92, .05),
    ]);
  }
}

class DelayedFlowOcr extends FlowOcr {
  Completer<OcrReading>? pending;
  @override
  Future<OcrReading> read(Map<String, Object> request) =>
      pending?.future ?? super.read(request);
}

class FlowApi extends ScryfallClient {
  FlowApi() : super(cache: EmptyCache());
  int requests = 0;
  Completer<void>? reprintsDelay;
  @override
  Future<ScryfallResult<CardPrint?>> exactPrint(
    String set,
    String number,
    String language,
  ) async {
    requests++;
    return ScryfallResult(
      CardPrint({
        'id': number,
        'oracle_id': 'oracle-$number',
        'name': number == '149'
            ? 'Lightning Bolt'
            : number == '234'
            ? 'Island'
            : number == '230'
            ? 'Plains'
            : 'Card ${String.fromCharCode(65 + int.parse(number) - 300)}',
        'set': set,
        'set_name': 'Magic 2011',
        'collector_number': number,
        'lang': 'en',
        'games': ['paper'],
        'finishes': ['nonfoil', 'foil'],
      }),
    );
  }

  @override
  Future<ScryfallResult<List<CardPrint>>> possibleReprints(CardPrint c) async {
    if (reprintsDelay != null) await reprintsDelay!.future;
    return ScryfallResult(
      c.id == '149'
          ? [
              CardPrint({
                ...c.raw,
                'id': '234',
                'oracle_id': 'oracle-234',
                'name': 'Island',
                'collector_number': '234',
              }),
            ]
          : [],
    );
  }
}

class MemoryPhoto implements File {
  MemoryPhoto(this.path);
  @override
  final String path;
  @override
  Future<Uint8List> readAsBytes() async => Uint8List.fromList([0]);
  @override
  Future<bool> exists() async => false;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

final class PhotoOverrides extends IOOverrides {
  @override
  File createFile(String path) =>
      path.startsWith('/capture-') ? MemoryPhoto(path) : super.createFile(path);
}

class FlowCamera extends PreviewCamera {
  int opens = 0;
  @override
  Future<int> createCameraWithSettings(
    CameraDescription description,
    MediaSettings settings,
  ) async {
    opens++;
    return super.createCameraWithSettings(description, settings);
  }

  @override
  Future<XFile> takePicture(int id) async {
    captures++;
    return XFile('/capture-$captures.jpg');
  }
}

void main() {
  testWidgets('Pausa, pulo, reset e saída descartam OCR atrasado', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final originalIO = IOOverrides.current;
    IOOverrides.global = PhotoOverrides();
    final originalCamera = CameraPlatform.instance;
    final camera = FlowCamera();
    CameraPlatform.instance = camera;
    final store = FlowStore(), api = FlowApi(), ocr = DelayedFlowOcr();
    var beeps = 0;
    const channel = MethodChannel('br.com.henrique.mtg_vault/scan_feedback');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async {
          beeps++;
          return null;
        });
    Future<void> capture() async {
      await tester.ensureVisible(find.text('Capturar'));
      await tester.runAsync(() async {
        await tester.tap(find.text('Capturar'));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump();
    }

    try {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: ScannerScreen(store: store, api: api, quick: true, ocr: ocr),
        ),
      );
      await tester.pumpAndSettle();
      ocr.pending = Completer<OcrReading>();
      await capture();
      expect(find.text('Pausar'), findsOneWidget);
      await tester.tap(find.text('Pausar'));
      await tester.pump();
      expect(find.text('Retomar'), findsOneWidget);
      ocr.pending!.complete(
        OcrReading('Lightning Bolt\nC 149 M11', [
          const OcrLine('Lightning Bolt', .05, .05),
          const OcrLine('C 149 M11', .92, .05),
        ]),
      );
      ocr.pending = null;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      expect(store.drafts, isEmpty);
      expect(beeps, 0);
      await tester.tap(find.text('Retomar'));
      await tester.pump();
      ocr.pending = Completer<OcrReading>();
      await capture();
      await tester.tap(find.text('Pular tentativa'));
      await tester.pump();
      ocr.pending!.complete(
        OcrReading('Lightning Bolt\nC 149 M11', [
          const OcrLine('Lightning Bolt', .05, .05),
          const OcrLine('C 149 M11', .92, .05),
        ]),
      );
      ocr.pending = null;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      expect(store.drafts, isEmpty);
      expect(beeps, 0);
      // Explicit retry can read the card that was skipped.
      await capture();
      await tester.pumpAndSettle();
      expect(store.drafts.length, 1);
      expect(beeps, 1);
      // The rigorous profile still checks reprints during capture.
      await tester.tap(find.byTooltip('Mais controles'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Modo: Equilibrado'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rigoroso'));
      await tester.pumpAndSettle();
      ocr.name = 'Plains';
      ocr.number = '230';
      api.reprintsDelay = Completer<void>();
      await capture();
      await tester.tap(find.text('Pular tentativa'));
      await tester.pump();
      api.reprintsDelay!.complete();
      api.reprintsDelay = null;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      expect(store.drafts.length, 1);
      expect(beeps, 1);
      ocr.pending = Completer<OcrReading>();
      await capture();
      await tester.tap(find.byTooltip('Mais controles'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Resetar sessão'));
      await tester.tap(find.text('Resetar sessão'));
      await tester.pumpAndSettle();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.ensureVisible(find.text('Resetar sessão'));
      await tester.tap(find.text('Resetar sessão'));
      await tester.pump();
      ocr.pending!.complete(
        OcrReading('Lightning Bolt\nC 149 M11', [
          const OcrLine('Lightning Bolt', .05, .05),
          const OcrLine('C 149 M11', .92, .05),
        ]),
      );
      ocr.pending = null;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      expect(store.drafts, isEmpty);
      expect(beeps, 1);
      ocr.pending = Completer<OcrReading>();
      await capture();
      await tester.pumpWidget(const SizedBox());
      ocr.pending!.complete(
        OcrReading('Lightning Bolt\nC 149 M11', [
          const OcrLine('Lightning Bolt', .05, .05),
          const OcrLine('C 149 M11', .92, .05),
        ]),
      );
      ocr.pending = null;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      expect(store.drafts, isEmpty);
      expect(beeps, 1);
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      camera.errors.add(const CameraErrorEvent(0, 'test complete'));
      await tester.pump();
      await camera.frames.close();
      await camera.errors.close();
      CameraPlatform.instance = originalCamera;
      api.close();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      IOOverrides.global = originalIO;
    }
  });
  testWidgets(
    'Automático guarda antes do beep; não confirma nem repete; falha de gravação não apita',
    (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final originalIO = IOOverrides.current;
      IOOverrides.global = PhotoOverrides();
      final original = CameraPlatform.instance;
      final camera = FlowCamera();
      CameraPlatform.instance = camera;
      final store = FlowStore(), api = FlowApi(), ocr = FlowOcr();
      var beeps = 0, baseline = 0;
      const channel = MethodChannel('br.com.henrique.mtg_vault/scan_feedback');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            expect(call.method, 'beep');
            expect(store.drafts.length + baseline, beeps + 1);
            beeps++;
            return null;
          });
      Future<void> capture() async {
        await tester.ensureVisible(find.text('Capturar'));
        await tester.runAsync(() async {
          await tester.tap(find.text('Capturar'));
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        await tester.pumpAndSettle();
      }

      Future<void> automaticCapture(int offset) async {
        final before = camera.captures;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 950)),
        );
        for (var i = 0; i < 7 && camera.captures == before; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 175)),
          );
          camera.frames.add(
            CameraImageData(
              format: const CameraImageFormat(ImageFormatGroup.yuv420, raw: 35),
              width: 1280,
              height: 720,
              planes: [
                CameraImagePlane(
                  bytes: Uint8List.fromList(
                    List.generate(
                      1280 * 720,
                      (n) => 60 + ((n ~/ 32) % 2) * 60 + offset,
                    ),
                  ),
                  bytesPerRow: 1280,
                  bytesPerPixel: 1,
                ),
              ],
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
        }
        await tester.pumpAndSettle();
        expect(camera.captures, greaterThan(before));
      }

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: ScannerScreen(store: store, api: api, quick: true, ocr: ocr),
          ),
        );
        await tester.pumpAndSettle();
        await automaticCapture(0);
        expect(beeps, 1);
        expect(find.text('PRÓXIMO'), findsOneWidget);
        final prompt = tester.widget<Text>(find.text('PRÓXIMO'));
        expect(prompt.style?.color, Colors.greenAccent);
        expect(prompt.style?.fontWeight, FontWeight.bold);
        expect(store.drafts.single.language, 'en');
        expect(find.text('Conferir impressão'), findsNothing);
        await capture();
        expect(beeps, 1);
        expect(api.requests, 1);
        ocr.name = 'Island';
        ocr.number = '234';
        await automaticCapture(30);
        expect(beeps, 2);
        expect(store.drafts.length, 2);
        store.fail = true;
        ocr.name = 'Plains';
        ocr.number = '230';
        await capture();
        expect(beeps, 2);
        expect(store.drafts.length, 2);
        expect(find.text('PRÓXIMO'), findsNothing);
        store.fail = false;
        // The failure must not silently disable automatic scanning.
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(seconds: 2)),
        );
        await automaticCapture(60);
        expect(beeps, 3);
        for (var index = 4; index <= 20; index++) {
          ocr.name = 'Card ${String.fromCharCode(65 + index)}';
          ocr.number = '${300 + index}';
          if (index == 6) {
            ocr.failOnce = true;
            await automaticCapture(index.isEven ? 0 : 60);
            expect(beeps, 5);
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(seconds: 2)),
            );
          }
          await automaticCapture(index.isEven ? 0 : 60);
          expect(beeps, index, reason: 'session card $index');
          expect(store.drafts.length, index);
          expect(find.text('PRÓXIMO'), findsOneWidget);
          if (index == 6) {
            final opens = camera.opens;
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 4500)),
            );
            await tester.pump(const Duration(milliseconds: 400));
            await tester.pumpAndSettle();
            expect(
              camera.opens,
              greaterThan(opens),
              reason: 'stalled stream recovers',
            );
            expect(
              beeps,
              6,
              reason: 'reopening camera must not repeat feedback',
            );
          }
        }
        expect(store.drafts.map((d) => d.selected?.id).toSet().length, 20);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 1200)),
        );
        await tester.pump();
        await tester.tap(find.byTooltip('Mais controles'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Resetar sessão'));
        await tester.tap(find.text('Resetar sessão'));
        await tester.pumpAndSettle();
        await tester.pumpAndSettle();
        expect(find.text('Resetar sessão?'), findsOneWidget);
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();
        expect(store.drafts.length, 20);
        store.failReset = true;
        await tester.tap(find.byTooltip('Mais controles'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Resetar sessão'));
        await tester.tap(find.text('Resetar sessão'));
        await tester.pumpAndSettle();
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Resetar sessão'));
        await tester.tap(find.text('Resetar sessão'));
        await tester.pump(const Duration(milliseconds: 500));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();
        expect(store.drafts.length, 20);
        expect(beeps, 20);
        store.failReset = false;
        await tester.tap(find.byTooltip('Mais controles'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Resetar sessão'));
        await tester.tap(find.text('Resetar sessão'));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.ensureVisible(find.text('Resetar sessão'));
        await tester.tap(find.text('Resetar sessão'));
        await tester.pump(const Duration(milliseconds: 500));
        expect(store.drafts, isEmpty);
        expect(find.text('PRÓXIMO'), findsNothing);
        expect(beeps, 20);
        baseline = 20;
        // Dismiss the deliberately generated error notices before tapping the footer.
        ScaffoldMessenger.of(
          tester.element(find.text('Capturar')),
        ).clearSnackBars();
        await tester.pumpAndSettle();
        // The same physical identity must be readable after an explicit reset.
        await capture();
        expect(store.drafts.length, 1);
        expect(beeps, 21);
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        camera.errors.add(const CameraErrorEvent(0, 'test complete'));
        await tester.pump();
        await camera.frames.close();
        await camera.errors.close();
        CameraPlatform.instance = original;
        api.close();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
        IOOverrides.global = originalIO;
      }
    },
  );
}
