import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/features/scanner/scanner_screen.dart';
import 'quick_scanner_flow_test.dart'
    show FlowCamera, FlowStore, FlowApi, FlowOcr, PhotoOverrides;

class PendingFocusCamera extends FlowCamera {
  final pending = Completer<void>();
  int points = 0;
  @override
  Future<void> setFocusMode(int id, FocusMode mode) => pending.future;
  @override
  Future<void> setFocusPoint(int id, Point<double>? point) async {
    points++;
  }
}

void main() {
  for (final leave in [false, true]) {
    testWidgets(
      'Focus excludes capture; late completion after leaving=$leave',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final old = CameraPlatform.instance, oldIO = IOOverrides.current;
        final camera = PendingFocusCamera(),
            store = FlowStore(),
            api = FlowApi();
        CameraPlatform.instance = camera;
        IOOverrides.global = PhotoOverrides();
        try {
          await tester.pumpWidget(
            MaterialApp(
              home: ScannerScreen(
                store: store,
                api: api,
                quick: true,
                ocr: FlowOcr(),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Capturar'));
          await tester.pump();
          expect(camera.captures, 0);
          expect(store.drafts, isEmpty);
          if (leave) {
            await tester.pumpWidget(const SizedBox());
            await tester.pump();
          }
          camera.pending.complete();
          await tester.pumpAndSettle();
          expect(camera.points, leave ? 0 : 1);
          if (!leave) {
            await tester.runAsync(() async {
              await tester.tap(find.text('Capturar'));
              await Future<void>.delayed(const Duration(milliseconds: 100));
            });
            await tester.pumpAndSettle();
            expect(camera.captures, 1);
          }
          expect(tester.takeException(), isNull);
        } finally {
          if (!camera.pending.isCompleted) camera.pending.complete();
          await tester.pumpWidget(const SizedBox());
          await tester.pump();
          camera.errors.add(const CameraErrorEvent(0, 'done'));
          await tester.pump();
          await camera.frames.close();
          await camera.errors.close();
          CameraPlatform.instance = old;
          IOOverrides.global = oldIO;
          api.close();
        }
      },
    );
  }
}
