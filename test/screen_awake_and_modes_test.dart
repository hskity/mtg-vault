import 'dart:io';
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/data/api_cache.dart';
import 'package:mtg_vault/core/app_theme.dart';
import 'package:mtg_vault/features/scanner/scanner_screen.dart';
import 'package:mtg_vault/recognition/screen_awake.dart';
import 'quick_scanner_flow_test.dart'
    show FlowStore, FlowApi, FlowOcr, FlowCamera, PhotoOverrides;

class SettingsStore extends FlowStore {
  final cache = <String, CacheEntry>{};
  @override
  Future<CacheEntry?> readCache(String key) async => cache[key];
  @override
  Future<void> writeCache(String key, CacheEntry value) async {
    cache[key] = value;
  }
}

void main() {
  testWidgets(
    'Tela acordada somente em scanner ativo; modo visível, salvo e restaurado',
    (tester) async {
      final originalIO = IOOverrides.current,
          originalCamera = CameraPlatform.instance;
      IOOverrides.global = PhotoOverrides();
      final camera = FlowCamera();
      CameraPlatform.instance = camera;
      final store = SettingsStore(), api = FlowApi(), ocr = FlowOcr();
      final awake = <bool>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(ScreenAwake.channel, (call) async {
            expect(call.method, 'setEnabled');
            awake.add((call.arguments as Map)['enabled'] as bool);
            return null;
          });
      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: ScannerScreen(store: store, api: api, quick: true, ocr: ocr),
          ),
        );
        await tester.pumpAndSettle();
        expect(awake.last, true);
        await tester.tap(find.byTooltip('Mais controles'));
        await tester.pumpAndSettle();
        expect(find.text('Modo: Equilibrado'), findsOneWidget);
        await tester.tap(find.text('Recolher menu'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Pausar'));
        await tester.pump();
        expect(awake.last, false);
        await tester.tap(find.text('Retomar'));
        await tester.pump();
        expect(awake.last, true);
        await tester.tap(find.byTooltip('Mais controles'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Modo: Equilibrado'));
        await tester.pumpAndSettle();
        expect(awake.last, false);
        await tester.tap(find.text('Rápido'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Mais controles'));
        await tester.pumpAndSettle();
        expect(find.text('Modo: Rápido'), findsOneWidget);
        await tester.tap(find.text('Recolher menu'));
        await tester.pumpAndSettle();
        expect(store.cache['mtg-local:scanner:profile']!.body, 'fast');
        expect(awake.last, true);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        expect(awake.last, false);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(awake.last, true);
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        expect(awake.last, false);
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
        await tester.tap(find.byTooltip('Mais controles'));
        await tester.pumpAndSettle();
        expect(find.text('Modo: Rápido'), findsOneWidget);
        await tester.tap(find.text('Recolher menu'));
        await tester.pumpAndSettle();
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        camera.errors.add(const CameraErrorEvent(0, 'done'));
        await tester.pump();
        await camera.frames.close();
        await camera.errors.close();
        CameraPlatform.instance = originalCamera;
        IOOverrides.global = originalIO;
        api.close();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(ScreenAwake.channel, null);
      }
    },
  );
}
