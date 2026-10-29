import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/core/app_theme.dart';
import 'package:mtg_vault/features/scanner/scanner_screen.dart';
import 'quick_scanner_flow_test.dart' show FlowCamera, FlowApi, FlowOcr;
import 'session_workflow_new_test.dart' show UndoStore;
import 'session_actions_023_test.dart' show draft;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const baseline = bool.fromEnvironment('SCANNER_028_BASELINE');
  const proofDir = String.fromEnvironment('SCANNER_028_PROOF_DIR');
  const fontPath = String.fromEnvironment('SCANNER_028_FONT');
  const iconPath = String.fromEnvironment('SCANNER_028_ICONS');
  setUpAll(() async {
    if (fontPath.isNotEmpty) {
      final loader = FontLoader('Roboto')
        ..addFont(
          Future.value(
            ByteData.sublistView(await File(fontPath).readAsBytes()),
          ),
        );
      await loader.load();
      if (iconPath.isNotEmpty) {
        final icons = FontLoader('MaterialIcons')
          ..addFont(
            Future.value(
              ByteData.sublistView(await File(iconPath).readAsBytes()),
            ),
          );
        await icons.load();
      }
    }
  });
  for (final size in [const Size(320, 640), const Size(390, 844)]) {
    testWidgets(
      'Compact controls preserve capture geometry when menu opens on $size',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final previous = CameraPlatform.instance;
        final camera = FlowCamera(),
            store = UndoStore()..drafts.add(draft('original')),
            api = FlowApi();
        CameraPlatform.instance = camera;
        final boundary = GlobalKey();
        try {
          await tester.pumpWidget(
            RepaintBoundary(
              key: boundary,
              child: MaterialApp(
                theme: AppTheme.dark,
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
            ),
          );
          await tester.pumpAndSettle();
          final guide = find.byKey(const ValueKey('capture-guide'));
          final preview = find.byKey(const ValueKey('scanner-preview'));
          final captureActions = find.byKey(
            const ValueKey('scanner-capture-actions'),
          );
          final controls = find.byKey(const ValueKey('scanner-controls'));
          final before = tester.getRect(guide),
              viewport = tester.getRect(preview);
          final metrics = {
            'version': baseline ? '0.1.27' : '0.1.29',
            'size': [size.width, size.height],
            'preview': [viewport.width, viewport.height],
            'guide': [before.left, before.top, before.width, before.height],
            'controls_height': tester.getSize(controls).height,
          };
          debugPrint('SCANNER_028_GEOMETRY ${jsonEncode(metrics)}');
          Future<void> proof(String suffix) async {
            if (proofDir.isEmpty) return;
            await tester.runAsync(() async {
              final image =
                  await (boundary.currentContext!.findRenderObject()!
                          as RenderRepaintBoundary)
                      .toImage(pixelRatio: 1);
              try {
                final bytes = await image.toByteData(
                  format: ui.ImageByteFormat.png,
                );
                final name =
                    '${baseline ? '027' : '028'}_${size.width.toInt()}_$suffix';
                await File(
                  '$proofDir/$name.png',
                ).writeAsBytes(bytes!.buffer.asUint8List());
                await File(
                  '$proofDir/$name.json',
                ).writeAsString(jsonEncode(metrics));
              } finally {
                image.dispose();
              }
            });
          }

          await proof('compact');
          if (!baseline) {
            expect(tester.getSize(controls).height, lessThanOrEqualTo(112));
            expect(viewport.height / size.height, greaterThan(.68));
            expect(before.width / size.width, greaterThan(.77));
            expect(before.overlaps(tester.getRect(captureActions)), isFalse);
            expect(before.overlaps(tester.getRect(controls)), isFalse);
            await tester.tap(find.byTooltip('Mais controles'));
            await tester.pumpAndSettle();
            expect(find.text('Controles do scanner'), findsOneWidget);
            expect(tester.getRect(guide), before);
            expect(tester.getRect(preview), viewport);
            expect(find.text('Modo: Equilibrado'), findsOneWidget);
            await proof('menu');
            await tester.tap(find.text('Recolher menu'));
            await tester.pumpAndSettle();
            expect(tester.getRect(guide), before);
            expect(tester.getRect(preview), viewport);
            await tester.tap(find.byTooltip('Carta deitada / Rooms'));
            await tester.pumpAndSettle();
            final room = tester.getRect(guide);
            expect(room.width, greaterThan(room.height));
            expect(room.overlaps(tester.getRect(controls)), isFalse);
            await tester.tap(find.byTooltip('Mais controles'));
            await tester.pumpAndSettle();
            expect(tester.getRect(guide), room);
            await tester.tap(find.text('Recolher menu'));
            await tester.pumpAndSettle();
            expect(tester.getRect(guide), room);
          }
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
        }
      },
    );
  }
}
