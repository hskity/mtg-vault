import 'dart:io';
import 'dart:async';
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/core/app_theme.dart';
import 'package:mtg_vault/domain/scan_draft.dart';
import 'package:mtg_vault/domain/collection_card.dart';
import 'package:mtg_vault/features/scanner/scanner_screen.dart';
import 'package:mtg_vault/features/scanner/session_review_screen.dart';
import 'quick_scanner_flow_test.dart'
    show FlowStore, FlowApi, FlowOcr, FlowCamera, PhotoOverrides, MemoryPhoto;
import 'session_review_test.dart' show DraftStore;
import 'recognition_test.dart' show FakeApi, fixture;

class UndoStore extends FlowStore {
  @override
  Future<void> removeScanDraft(String id) async {
    drafts.removeWhere((d) => d.id == id);
  }
}

class BatchStore extends DraftStore {
  List<ScanDraft> edited = [];
  @override
  Future<void> saveScanDrafts(List<ScanDraft> drafts) async {
    edited = List.of(drafts);
  }
}

class DelayedCopyStore extends UndoStore {
  Completer<void>? pending;
  @override
  Future<void> saveScanDraft(ScanDraft draft) async {
    await pending?.future;
    await super.saveScanDraft(draft);
  }
}

class ValidMemoryPhoto extends MemoryPhoto {
  ValidMemoryPhoto(super.path, this.bytes);
  final Uint8List bytes;
  @override
  Future<Uint8List> readAsBytes() async => bytes;
}

final class ValidPhotoOverrides extends IOOverrides {
  ValidPhotoOverrides(this.bytes);
  final Uint8List bytes;
  @override
  File createFile(String path) => path.startsWith('/capture-')
      ? ValidMemoryPhoto(path, bytes)
      : super.createFile(path);
}

void main() {
  testWidgets(
    'Última leitura mostra set/número; +1 salva antes do beep e desfazer preserva original',
    (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final originalIO = IOOverrides.current,
          originalCamera = CameraPlatform.instance;
      IOOverrides.global = PhotoOverrides();
      final camera = FlowCamera();
      CameraPlatform.instance = camera;
      final store = UndoStore(), api = FlowApi(), ocr = FlowOcr();
      var beeps = 0;
      const channel = MethodChannel('br.com.henrique.mtg_vault/scan_feedback');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async {
            beeps++;
            expect(store.drafts.length, beeps);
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
        await tester.ensureVisible(find.text('Capturar'));
        await tester.runAsync(() async {
          await tester.tap(find.text('Capturar'));
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        await tester.pumpAndSettle();
        expect(beeps, 1);
        expect(find.textContaining('M11 · #149'), findsOneWidget);
        await tester.ensureVisible(find.text('+1 cópia igual'));
        await tester.runAsync(() async {
          await tester.tap(find.text('+1 cópia igual'));
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        await tester.pumpAndSettle();
        expect(store.drafts, hasLength(2));
        expect(beeps, 2);
        expect(store.drafts.first.selected!.id, store.drafts.last.selected!.id);
        await tester.tap(find.text('Desfazer'));
        await tester.pumpAndSettle();
        expect(store.drafts, hasLength(1));
        expect(beeps, 2);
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
            .setMockMethodCallHandler(channel, null);
      }
    },
  );
  testWidgets(
    'Foto não resolvida é exibida sem candidato fictício e bloqueia confirmação',
    (tester) async {
      final store = DraftStore(), api = FakeApi();
      final draft = ScanDraft(
        id: 'photo',
        candidates: [],
        date: DateTime.now(),
        identity: [],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: SessionReviewScreen(store: store, api: api, drafts: [draft]),
        ),
      );
      expect(find.text('1. Carta não identificada'), findsOneWidget);
      expect(find.text('Escolher edição'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      expect(tester.takeException(), isNull);
      api.close();
    },
  );
  testWidgets(
    'Acabamento incompatível bloqueia lote sem alterar idioma/condição',
    (tester) async {
      final store = BatchStore(), api = FakeApi();
      final d = ScanDraft(
        id: 'a',
        candidates: [fixture('a', 'm11')],
        selected: fixture('a', 'm11'),
        date: DateTime.now(),
        identity: [],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: SessionReviewScreen(store: store, api: api, drafts: [d]),
        ),
      );
      await tester.tap(find.byType(Checkbox).first);
      await tester.pump();
      await tester.tap(find.text('Editar 1 selecionadas'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButtonFormField<CardFinish>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Etched Foil').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Aplicar'));
      await tester.pumpAndSettle();
      expect(store.edited, isEmpty);
      expect(d.finish, CardFinish.nonfoil);
      expect(find.textContaining('Nada foi alterado'), findsOneWidget);
      api.close();
    },
  );
  testWidgets(
    'Idioma incompatível exige escolher a impressão correta antes da edição em lote',
    (tester) async {
      final store = BatchStore(), api = FakeApi();
      final d = ScanDraft(
        id: 'a',
        candidates: [fixture('a', 'm11')],
        selected: fixture('a', 'm11'),
        date: DateTime.now(),
        identity: [],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: SessionReviewScreen(store: store, api: api, drafts: [d]),
        ),
      );
      await tester.tap(find.byType(Checkbox).first);
      await tester.pump();
      await tester.tap(find.text('Editar 1 selecionadas'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Português').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Aplicar'));
      await tester.pumpAndSettle();
      expect(store.edited, isEmpty);
      expect(d.language, 'und');
      expect(find.textContaining('Nada foi alterado'), findsOneWidget);
      api.close();
    },
  );
  testWidgets('Pausa durante +1 remove gravação atrasada sem beep', (
    tester,
  ) async {
    final originalIO = IOOverrides.current,
        originalCamera = CameraPlatform.instance;
    IOOverrides.global = PhotoOverrides();
    final camera = FlowCamera();
    CameraPlatform.instance = camera;
    final store = DelayedCopyStore(), api = FlowApi(), ocr = FlowOcr();
    var beeps = 0;
    store.drafts.add(
      ScanDraft(
        id: 'original',
        candidates: [fixture('a', 'm11')],
        selected: fixture('a', 'm11'),
        date: DateTime.now(),
        identity: ['print:a'],
      ),
    );
    const channel = MethodChannel('br.com.henrique.mtg_vault/scan_feedback');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async {
          beeps++;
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
      store.pending = Completer<void>();
      await tester.ensureVisible(find.text('+1 cópia igual'));
      await tester.tap(find.text('+1 cópia igual'));
      await tester.pump();
      await tester.tap(find.text('Pausar'));
      await tester.pump();
      store.pending!.complete();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      expect(store.drafts, hasLength(1));
      expect(store.drafts.single.id, 'original');
      expect(beeps, 0);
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
          .setMockMethodCallHandler(channel, null);
    }
  });
  testWidgets(
    'Falha de OCR mantém foto reduzida para revisão sem identificar nem apitar',
    (tester) async {
      final bytes = (await tester.runAsync(
        () => File('test/fixtures/visual_pilot/reference_0.jpg').readAsBytes(),
      ))!;
      final originalIO = IOOverrides.current,
          originalCamera = CameraPlatform.instance;
      IOOverrides.global = ValidPhotoOverrides(bytes);
      final camera = FlowCamera();
      CameraPlatform.instance = camera;
      final store = UndoStore(),
          api = FlowApi(),
          ocr = FlowOcr()..failOnce = true;
      var beeps = 0;
      const channel = MethodChannel('br.com.henrique.mtg_vault/scan_feedback');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async {
            beeps++;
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
        await tester.ensureVisible(find.text('Capturar'));
        await tester.tap(find.text('Capturar'));
        // Real image computation must finish before advancing fake animation time.
        for (
          var i = 0;
          i < 100 && find.text('Guardar foto para revisão').evaluate().isEmpty;
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pump();
        }
        expect(find.text('Guardar foto para revisão'), findsOneWidget);
        await tester.pumpAndSettle();
        expect(store.drafts, isEmpty);
        expect(beeps, 0);
        await tester.ensureVisible(find.text('Guardar foto para revisão'));
        await tester.tap(find.text('Guardar foto para revisão'));
        await tester.pumpAndSettle();
        expect(store.drafts.single.unresolved, true);
        expect(store.drafts.single.photo, isNotNull);
        expect(store.drafts.single.candidates, isEmpty);
        expect(beeps, 0);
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
            .setMockMethodCallHandler(channel, null);
      }
    },
  );
}
