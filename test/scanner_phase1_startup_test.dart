import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/core/app_theme.dart';
import 'package:mtg_vault/domain/scan_draft.dart';
import 'package:mtg_vault/features/scanner/scanner_screen.dart';
import 'package:mtg_vault/recognition/printed_name_index.dart';

import 'quick_scanner_flow_test.dart'
    show FlowApi, FlowOcr, FlowStore, PhotoOverrides;
import 'scanner_guidance_test.dart' show PreviewCamera;

class _PendingDraftsStore extends FlowStore {
  Completer<List<ScanDraft>>? pendingDrafts;
  @override
  Future<List<ScanDraft>> loadScanDrafts() =>
      pendingDrafts?.future ?? super.loadScanDrafts();
}

class _Phase1Camera extends PreviewCamera {
  int availableCalls = 0;
  bool failAvailable = false;
  bool throwOnSetFocusMode = false;
  double minZoom = 1.0;
  double maxZoom = 4.0;
  final List<double> zoomHistory = [];
  CameraDescription? lastSelected;
  MediaSettings? lastSettings;
  List<CameraDescription> camerasToReturn = const [
    CameraDescription(
      name: '2',
      lensDirection: CameraLensDirection.back,
      sensorOrientation: 90,
    ),
    CameraDescription(
      name: '1',
      lensDirection: CameraLensDirection.front,
      sensorOrientation: 270,
    ),
    CameraDescription(
      name: '0',
      lensDirection: CameraLensDirection.back,
      sensorOrientation: 90,
    ),
  ];

  @override
  Future<List<CameraDescription>> availableCameras() async {
    availableCalls++;
    if (failAvailable) {
      throw PlatformException(
        code: 'cameraError',
        message: 'Transient HAL error',
      );
    }
    return camerasToReturn;
  }

  @override
  Future<int> createCameraWithSettings(
    CameraDescription description,
    MediaSettings settings,
  ) async {
    lastSelected = description;
    lastSettings = settings;
    return super.createCameraWithSettings(description, settings);
  }

  @override
  Future<void> setFocusMode(int id, FocusMode mode) async {
    if (throwOnSetFocusMode) {
      throw PlatformException(code: 'focusUnsupported');
    }
  }

  @override
  Future<double> getMinZoomLevel(int id) async => minZoom;

  @override
  Future<double> getMaxZoomLevel(int id) async => maxZoom;

  @override
  Future<void> setZoomLevel(int id, double zoom) async {
    zoomHistory.add(zoom);
  }

  @override
  Future<XFile> takePicture(int id) async {
    captures++;
    return XFile('/capture-$captures.jpg');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('PrintedNameIndex.load offloads decode, deduplicates, and caches', () async {
    final results = await Future.wait([
      PrintedNameIndex.load(),
      PrintedNameIndex.load(),
    ]);
    expect(identical(results[0], results[1]), isTrue);
    expect(results[0].lookup('Raio')?.englishName, 'Lightning Bolt');
  });

  testWidgets(
    'Camera opens immediately before pending drafts finish while blocking auto-capture until ready',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      ScannerScreen.resetCameraCache();
      addTearDown(ScannerScreen.resetCameraCache);

      final previous = CameraPlatform.instance;
      final oldIO = IOOverrides.current;
      IOOverrides.global = PhotoOverrides();
      const feedbackChannel = MethodChannel(
        'br.com.henrique.mtg_vault/scan_feedback',
      );
      var beeps = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(feedbackChannel, (_) async {
            beeps++;
            return null;
          });
      final camera = _Phase1Camera()..throwOnSetFocusMode = true;
      final store = _PendingDraftsStore()
        ..pendingDrafts = Completer<List<ScanDraft>>();
      final api = FlowApi();
      CameraPlatform.instance = camera;
      Future<void> pushGoodFrame() async {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 140)),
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
                    (n) => 60 + ((n ~/ 32) % 2) * 60,
                  ),
                ),
                bytesPerRow: 1280,
                bytesPerPixel: 1,
              ),
            ],
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
      }

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: ScannerScreen(
              store: store,
              api: api,
              quick: true,
              ocr: FlowOcr(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        // Preview is already live even though loadScanDrafts has not finished.
        expect(find.byType(CameraPreview), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(camera.lastSelected?.name, '0');
        expect(camera.lastSettings?.resolutionPreset, ResolutionPreset.high);

        // High-contrast frames must not trigger auto-capture before _sessionReady.
        for (var i = 0; i < 4; i++) {
          await pushGoodFrame();
        }
        expect(camera.captures, 0);

        store.pendingDrafts!.complete([]);
        await tester.pump();
        await pushGoodFrame();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pumpAndSettle();
        expect(camera.captures, 1);
        expect(store.drafts, hasLength(1));
        expect(beeps, 1);
        expect(tester.takeException(), isNull);
      } finally {
        if (!store.pendingDrafts!.isCompleted) {
          store.pendingDrafts!.complete([]);
        }
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 2));
        camera.errors.add(const CameraErrorEvent(0, 'done'));
        await tester.pump();
        await camera.frames.close();
        await camera.errors.close();
        CameraPlatform.instance = previous;
        IOOverrides.global = oldIO;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(feedbackChannel, null);
        api.close();
      }
    },
  );

  testWidgets(
    'availableCameras is cached across opens, resets on error, and zoom pill cycles within supported range',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      ScannerScreen.resetCameraCache();
      addTearDown(ScannerScreen.resetCameraCache);

      final previous = CameraPlatform.instance;
      final camera = _Phase1Camera()
        ..minZoom = 1.0
        ..maxZoom = 1.8;
      final store = FlowStore();
      final api = FlowApi();
      CameraPlatform.instance = camera;
      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: ScannerScreen(
              store: store,
              api: api,
              quick: true,
              ocr: FlowOcr(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(camera.availableCalls, 1);

        // Supported range [1.0, 1.8] shows 1.0x -> 1.5x -> 1.0x (omits 2.0x).
        final zoomButton = find.byKey(const ValueKey('scanner-zoom'));
        expect(zoomButton, findsOneWidget);
        expect(find.text('1.0x'), findsOneWidget);
        await tester.tap(zoomButton);
        await tester.pumpAndSettle();
        expect(find.text('1.5x'), findsOneWidget);
        expect(camera.zoomHistory, [1.5]);
        await tester.tap(zoomButton);
        await tester.pumpAndSettle();
        expect(find.text('1.0x'), findsOneWidget);
        expect(camera.zoomHistory, [1.5, 1.0]);

        // Reopening scanner reuses cached camera list without re-enumerating.
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: ScannerScreen(
              store: store,
              api: api,
              quick: true,
              ocr: FlowOcr(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(camera.availableCalls, 1);

        // On enumeration error, cache resets and retry re-enumerates cameras.
        ScannerScreen.resetCameraCache();
        camera
          ..failAvailable = true
          ..maxZoom = 4.0;
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: ScannerScreen(
              store: store,
              api: api,
              quick: true,
              ocr: FlowOcr(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(camera.availableCalls, 2);
        camera.failAvailable = false;
        await tester.tap(find.byTooltip('Mais controles'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Tentar câmera novamente'));
        await tester.pumpAndSettle();
        expect(camera.availableCalls, 3);
        expect(find.text('1.0x'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('scanner-zoom')));
        await tester.pumpAndSettle();
        expect(find.text('1.5x'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('scanner-zoom')));
        await tester.pumpAndSettle();
        expect(find.text('2.0x'), findsOneWidget);
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 2));
        camera.errors.add(const CameraErrorEvent(0, 'done'));
        await tester.pump();
        await camera.frames.close();
        await camera.errors.close();
        CameraPlatform.instance = previous;
        api.close();
      }
    },
  );
}
