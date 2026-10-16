import 'dart:async';
import 'dart:io';
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/domain/card_print.dart';
import 'package:mtg_vault/domain/collection_card.dart';
import 'package:mtg_vault/domain/scan_draft.dart';
import 'package:mtg_vault/features/scanner/scanner_screen.dart';
import 'package:mtg_vault/features/scanner/session_review_screen.dart';
import 'package:mtg_vault/recognition/ocr_service.dart';
import 'quick_scanner_flow_test.dart'
    show FlowApi, FlowCamera, FlowOcr, PhotoOverrides;
import 'session_workflow_new_test.dart' show DelayedCopyStore, BatchStore;
import 'recognition_test.dart' show FakeApi, fixture;

class HoldingOcr extends FlowOcr {
  final pending = Completer<OcrReading>();
  int reads = 0;
  @override
  Future<OcrReading> read(Map<String, Object> request) {
    reads++;
    return pending.future;
  }
}

class FailingBatch extends BatchStore {
  @override
  Future<void> saveScanDrafts(List<ScanDraft> drafts) async =>
      throw StateError('disk full');
}

ScanDraft draft(String id, {bool supportsFoil = true}) => ScanDraft(
  id: id,
  candidates: [fixture(id, 'm11')],
  selected: CardPrint({
    ...fixture(id, 'm11').raw,
    'finishes': supportsFoil ? ['nonfoil', 'foil'] : ['nonfoil'],
  }),
  date: DateTime.utc(2026),
  identity: ['print:$id'],
  language: 'en',
  condition: CardCondition.nm,
);

void main() {
  for (final fail in [false, true]) {
    testWidgets(
      '+1 during pending OCR saves independently; fail=$fail, late OCR is discarded',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final oldCamera = CameraPlatform.instance, oldIO = IOOverrides.current;
        final camera = FlowCamera(),
            store = DelayedCopyStore()..drafts.add(draft('original')),
            api = FlowApi(),
            ocr = HoldingOcr();
        CameraPlatform.instance = camera;
        IOOverrides.global = PhotoOverrides();
        var beeps = 0;
        const feedback = MethodChannel(
          'br.com.henrique.mtg_vault/scan_feedback',
        );
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(feedback, (_) async {
              beeps++;
              expect(store.drafts.length, 2);
              return null;
            });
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
          await tester.ensureVisible(find.text('Capturar'));
          await tester.runAsync(() async {
            await tester.tap(find.text('Capturar'));
            await Future<void>.delayed(const Duration(milliseconds: 80));
          });
          await tester.pump();
          expect(ocr.reads, 1);
          await tester.ensureVisible(find.text('+1 cópia igual'));
          final button = find.widgetWithText(TextButton, '+1 cópia igual');
          expect(tester.widget<TextButton>(button).onPressed, isNotNull);
          store.pending = Completer<void>();
          store.fail = fail;
          await tester.tap(button);
          await tester.pump();
          expect(tester.widget<TextButton>(button).onPressed, isNull);
          expect(beeps, 0);
          store.pending!.complete();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 80)),
          );
          await tester.pump();
          expect(ocr.pending.isCompleted, false);
          expect(store.drafts.length, fail ? 1 : 2);
          expect(beeps, fail ? 0 : 1);
          expect(tester.widget<TextButton>(button).onPressed, isNotNull);
          ocr.pending.complete(
            const OcrReading('Island\nC 234 M11', [
              OcrLine('Island', .05, .05),
              OcrLine('C 234 M11', .92, .05),
            ]),
          );
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)),
          );
          await tester.pumpAndSettle();
          expect(store.drafts.length, fail ? 1 : 2);
          expect(beeps, fail ? 0 : 1);
          expect(store.drafts.every((d) => d.selected?.id == 'original'), true);
        } finally {
          if (!ocr.pending.isCompleted)
            ocr.pending.complete(const OcrReading('', []));
          await tester.pumpWidget(const SizedBox());
          await tester.pump();
          camera.errors.add(const CameraErrorEvent(0, 'done'));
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
  for (final mode in ['success', 'incompatible', 'failure']) {
    testWidgets('Foil selection is atomic and preserves other fields: $mode', (
      tester,
    ) async {
      final api = FakeApi(),
          store = mode == 'failure' ? FailingBatch() : BatchStore();
      final drafts = [
        draft('a'),
        draft('b', supportsFoil: mode != 'incompatible'),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: SessionReviewScreen(store: store, api: api, drafts: drafts),
        ),
      );
      await tester.tap(find.text('Selecionar todas'));
      await tester.pump();
      expect(find.text('Marcar 2 como foil'), findsOneWidget);
      await tester.tap(find.text('Marcar 2 como foil'));
      await tester.pumpAndSettle();
      if (mode == 'success') {
        expect(store.edited.map((d) => d.id), ['a', 'b']);
        expect(
          store.edited.every(
            (d) =>
                d.foil &&
                !d.etched &&
                d.language == 'en' &&
                d.condition == CardCondition.nm &&
                d.ready,
          ),
          true,
        );
        expect(store.commits, 0);
      } else {
        expect(store.edited, isEmpty);
        expect(drafts.every((d) => !d.foil), true);
        expect(
          mode == 'incompatible'
              ? find.descendant(
                  of: find.byType(AlertDialog),
                  matching: find.textContaining('2. Lightning Bolt'),
                )
              : find.textContaining('O lote não foi alterado'),
          findsOneWidget,
        );
      }
      api.close();
    });
  }
  testWidgets(
    'Select all respects pending filter and preserves edition review',
    (tester) async {
      final store = BatchStore(), api = FakeApi();
      final pending = draft('pending')..inferred = true;
      await tester.pumpWidget(
        MaterialApp(
          home: SessionReviewScreen(
            store: store,
            api: api,
            drafts: [draft('ready'), pending],
          ),
        ),
      );
      await tester.tap(find.text('Somente pendentes'));
      await tester.pump();
      await tester.tap(find.text('Selecionar todas'));
      await tester.pump();
      await tester.tap(find.text('Marcar 1 como foil'));
      await tester.pumpAndSettle();
      expect(store.edited.map((d) => d.id), ['pending']);
      expect(store.edited.single.inferred, true);
      expect(store.edited.single.ready, false);
      api.close();
    },
  );
  testWidgets('Foil affects selected rows only', (tester) async {
    final store = BatchStore(), api = FakeApi();
    await tester.pumpWidget(
      MaterialApp(
        home: SessionReviewScreen(
          store: store,
          api: api,
          drafts: [draft('a'), draft('b')],
        ),
      ),
    );
    await tester.tap(find.byType(Checkbox).first);
    await tester.pump();
    await tester.tap(find.text('Marcar 1 como foil'));
    await tester.pumpAndSettle();
    expect(store.edited.map((d) => d.id), ['a']);
    api.close();
  });
}
