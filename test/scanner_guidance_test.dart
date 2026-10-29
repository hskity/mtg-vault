import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/core/app_theme.dart';
import 'package:mtg_vault/domain/scan_draft.dart';
import 'package:mtg_vault/recognition/frame_quality.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/features/scanner/scanner_screen.dart';

class UnusedStore implements CollectionStore {
  @override
  Future<List<ScanDraft>> loadScanDrafts() async => [];
  @override
  dynamic noSuchMethod(Invocation invocation) => throw StateError(
    'Scanner consultou armazenamento antes de estar pronto.',
  );
}

class PreviewCamera extends CameraPlatform {
  final frames = StreamController<CameraImageData>.broadcast();
  final errors = StreamController<CameraErrorEvent>.broadcast();
  int captures = 0, focusRequests = 0;
  @override
  Future<List<CameraDescription>> availableCameras() async => [
    const CameraDescription(
      name: 'test',
      lensDirection: CameraLensDirection.back,
      sensorOrientation: 90,
    ),
  ];
  @override
  Future<int> createCameraWithSettings(
    CameraDescription description,
    MediaSettings settings,
  ) async => 0;
  @override
  Stream<DeviceOrientationChangedEvent> onDeviceOrientationChanged() =>
      const Stream.empty();
  @override
  Stream<CameraInitializedEvent> onCameraInitialized(int id) => Stream.value(
    const CameraInitializedEvent(
      0,
      1280,
      720,
      ExposureMode.auto,
      true,
      FocusMode.auto,
      true,
    ),
  );
  @override
  Stream<CameraErrorEvent> onCameraError(int id) => errors.stream;
  @override
  Future<void> initializeCamera(
    int id, {
    ImageFormatGroup imageFormatGroup = ImageFormatGroup.unknown,
  }) async {}
  @override
  Future<void> lockCaptureOrientation(
    int id,
    DeviceOrientation orientation,
  ) async {}
  @override
  bool supportsImageStreaming() => true;
  @override
  Stream<CameraImageData> onStreamedFrameAvailable(
    int id, {
    CameraImageStreamOptions? options,
  }) => frames.stream;
  @override
  Future<void> setFocusMode(int id, FocusMode mode) async {}
  @override
  Future<void> setFocusPoint(int id, Point<double>? point) async {
    focusRequests++;
  }

  @override
  Future<void> setExposurePoint(int id, Point<double>? point) async {}
  @override
  Widget buildPreview(int id) => const ColoredBox(color: Colors.black);
  @override
  Future<XFile> takePicture(int id) async {
    captures++;
    throw StateError('Captura prematura');
  }

  @override
  Future<void> dispose(int id) async {}
}

void main() {
  testWidgets(
    'Guia grande e controles cabem em 320px; vermelho bloqueia captura automática',
    (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.runAsync(() async {
        var folder = File(Platform.resolvedExecutable).parent;
        for (var i = 0; i < 7; i++) {
          final font = File(
            '${folder.path}/artifacts/material_fonts/Roboto-Regular.ttf',
          );
          if (font.existsSync()) {
            final loader = FontLoader('Roboto')
              ..addFont(font.readAsBytes().then(ByteData.sublistView));
            await loader.load();
            break;
          }
          folder = folder.parent;
        }
      });
      final original = CameraPlatform.instance;
      final camera = PreviewCamera();
      CameraPlatform.instance = camera;
      final store = UnusedStore();
      final api = ScryfallClient(cache: store);
      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: ScannerScreen(store: store, api: api, quick: true),
          ),
        );
        await tester.pumpAndSettle();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        camera.frames.add(
          CameraImageData(
            format: const CameraImageFormat(ImageFormatGroup.yuv420, raw: 35),
            width: 1280,
            height: 720,
            planes: [
              CameraImagePlane(
                bytes: Uint8List(1280 * 720),
                bytesPerRow: 1280,
                bytesPerPixel: 1,
              ),
            ],
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 2));
        expect(find.textContaining('Pouca luz'), findsOneWidget);
        expect(camera.captures, 0);
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Capturar'),
              )
              .onPressed,
          isNotNull,
        );
        final guide = find.byWidgetPredicate(
          (widget) =>
              widget is DecoratedBox &&
              widget.decoration is BoxDecoration &&
              (widget.decoration as BoxDecoration).border != null,
        );
        // Controls now reserve their own pane instead of covering the camera.
        expect(tester.getSize(guide).height, greaterThan(240));
        expect(
          tester
              .getRect(guide)
              .overlaps(
                tester.getRect(find.byKey(const ValueKey('scanner-controls'))),
              ),
          isFalse,
        );
        final portrait = tester.getRect(guide);
        final focusRequests = camera.focusRequests;
        await tester.tap(find.byTooltip('Carta deitada / Rooms'));
        await tester.pumpAndSettle();
        final landscape = tester.getRect(guide);
        expect(landscape.width, greaterThan(landscape.height));
        expect((landscape.center - portrait.center).distance, lessThan(.01));
        expect(camera.focusRequests, focusRequests);
        expect(camera.captures, 0);
        await tester.tap(find.byTooltip('Carta em pé'));
        await tester.pumpAndSettle();
        expect(tester.getRect(guide), portrait);
        expect(
          tester.getRect(find.text('Capturar')).top,
          greaterThan(tester.getRect(guide).bottom),
        );
        expect(tester.takeException(), isNull);
        expect(
          tester.getCenter(find.byTooltip('Mais controles')).dy,
          lessThan(700),
        );
        await tester.tap(find.byTooltip('Mais controles'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Ajustes'));
        await tester.pumpAndSettle();
        final mode = find.byType(SegmentedButton<CaptureMode>);
        expect(tester.widget<SegmentedButton<CaptureMode>>(mode).selected, {
          CaptureMode.handheld,
        });
        await tester.ensureVisible(find.text('Alta precisão'));
        await tester.tap(find.text('Alta precisão'));
        await tester.pump();
        expect(tester.widget<SegmentedButton<CaptureMode>>(mode).selected, {
          CaptureMode.precision,
        });
        expect(find.text('Lote foil'), findsNothing);
        await tester.ensureVisible(find.text('Concluir'));
        await tester.tap(find.text('Concluir'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.runAsync(() async {
          await tester.tap(find.text('Capturar'));
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        await tester.pumpAndSettle();
        expect(
          camera.captures,
          1,
        ); // Manual funciona mesmo sem indicador verde.
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        camera.errors.add(const CameraErrorEvent(0, 'test completed'));
        await tester.pump();
        await camera.frames.close();
        await camera.errors.close();
        CameraPlatform.instance = original;
        api.close();
      }
    },
  );
}
