import 'dart:async';
import 'dart:io';
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/features/scanner/scanner_screen.dart';
import 'package:mtg_vault/recognition/ocr_service.dart';
import 'quick_scanner_flow_test.dart'
    show FlowCamera, FlowStore, FlowApi, FlowOcr, PhotoOverrides;

class MemoryFlowOcr extends FlowOcr {
  @override
  bool get supportsMemoryFrames => true;
  int frames = 0, photos = 0;
  bool failMemory = false;
  Completer<OcrReading>? pending;
  @override
  Future<OcrReading> read(Map<String, Object> input) async {
    if (input.containsKey('planes')) {
      frames++;
      if (failMemory) throw StateError('Native conversion unavailable');
      if (pending != null) return pending!.future;
    } else {
      photos++;
    }
    return super.read(input);
  }
}

void main() {
  for (final fallback in [false, true]) {
    testWidgets(
      'Continuous frame flow preserves drafts/feedback; fallback=$fallback',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final oldCamera = CameraPlatform.instance, oldIO = IOOverrides.current;
        final camera = FlowCamera(), store = FlowStore(), api = FlowApi();
        final ocr = MemoryFlowOcr()..failMemory = fallback;
        if (!fallback) ocr.pending = Completer<OcrReading>();
        CameraPlatform.instance = camera;
        IOOverrides.global = PhotoOverrides();
        var beeps = 0;
        const feedback = MethodChannel(
          'br.com.henrique.mtg_vault/scan_feedback',
        );
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(feedback, (_) async {
              expect(store.drafts.length, beeps + 1);
              beeps++;
              return null;
            });
        Future<void> frame() async {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 150)),
          );
          camera.frames.add(
            CameraImageData(
              format: const CameraImageFormat(ImageFormatGroup.yuv420, raw: 35),
              width: 1280,
              height: 720,
              planes: [
                CameraImagePlane(
                  bytes: Uint8List.fromList(
                    List.generate(1280 * 720, (i) => 60 + ((i ~/ 32) % 2) * 60),
                  ),
                  bytesPerRow: 1280,
                  bytesPerPixel: 1,
                ),
                CameraImagePlane(
                  bytes: Uint8List(640 * 360),
                  bytesPerRow: 640,
                  bytesPerPixel: 1,
                ),
                CameraImagePlane(
                  bytes: Uint8List(640 * 360),
                  bytesPerRow: 640,
                  bytesPerPixel: 1,
                ),
              ],
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 180));
        }

        try {
          await tester.pumpWidget(
            MaterialApp(
              home: ScannerScreen(
                store: store,
                api: api,
                quick: true,
                ocr: ocr,
              ),
            ),
          );
          await tester.pumpAndSettle();
          for (var i = 0; i < 12 && ocr.frames == 0; i++) {
            await frame();
          }
          expect(ocr.frames, 1);
          if (!fallback) {
            expect(camera.captures, 0);
            expect(store.drafts, isEmpty);
            // A pending OCR does not stop the image stream or accept another read.
            for (var i = 0; i < 3; i++) {
              await frame();
            }
            expect(ocr.frames, 1);
            expect(camera.captures, 0);
            ocr.pending!.complete(
              OcrReading('Lightning Bolt\nC 149 M11', [
                const OcrLine('Lightning Bolt', .05, .05),
                const OcrLine('C 149 M11', .92, .05),
              ]),
            );
          }
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 200)),
          );
          await tester.pumpAndSettle();
          expect(store.drafts.length, 1);
          expect(beeps, 1);
          expect(camera.captures, fallback ? 1 : 0);
          expect(ocr.photos, fallback ? 1 : 0);
          await tester.tap(find.text('Pausar'));
          await tester.pump();
          await frame();
          expect(beeps, 1);
          expect(ocr.frames, 1);
        } finally {
          await tester.pumpWidget(const SizedBox());
          await tester.pump();
          camera.errors.add(const CameraErrorEvent(0, 'test complete'));
          await tester.pump();
          await camera.frames.close();
          await camera.errors.close();
          CameraPlatform.instance = oldCamera;
          IOOverrides.global = oldIO;
          api.close();
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(feedback, null);
        }
      },
    );
  }
}
