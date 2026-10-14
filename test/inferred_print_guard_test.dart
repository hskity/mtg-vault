import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/domain/scan_draft.dart';
import 'package:mtg_vault/features/scanner/session_review_screen.dart';
import 'recognition_test.dart' show fixture, FakeApi;
import 'session_review_test.dart' show DraftStore;
import 'session_workflow_new_test.dart' show BatchStore;

class FailingChoiceStore extends DraftStore {
  @override
  Future<void> saveScanDraft(ScanDraft draft) async =>
      throw StateError('disk failed');
}

ScanDraft inferredDraft() => ScanDraft(
  id: 'inferred',
  candidates: [fixture('b', 'clb')],
  selected: fixture('b', 'clb'),
  inferred: true,
  date: DateTime.utc(2026),
  identity: ['print:b'],
);

void main() {
  sqfliteFfiInit();
  test(
    'Inference survives JSON and +1; blocked batch leaves both drafts and collection intact',
    () async {
      databaseFactory = databaseFactoryFfi;
      final dir = await Directory.systemTemp.createTemp('mtg_inferred_013_');
      final path = '${dir.path}/session.db';
      var store = await CollectionStore.open(databasePath: path);
      final uncertain = inferredDraft();
      final known = ScanDraft(
        id: 'known',
        candidates: [fixture('a', 'm11')],
        selected: fixture('a', 'm11'),
        date: DateTime.utc(2026),
        identity: ['print:a'],
      );
      try {
        final restored = ScanDraft.fromRow(uncertain.toRow());
        expect(restored.finishValid, true);
        expect(restored.ready, false);
        final copy = restored.duplicate('copy');
        expect(copy.inferred, true);
        expect(() => copy.toCollection(), throwsStateError);
        await store.saveScanDrafts([known, restored]);
        await expectLater(store.commitScanDrafts(), throwsStateError);
        expect(await store.totalQuantity(), 0);
        await store.close();
        store = await CollectionStore.open(databasePath: path);
        final recovered = await store.loadScanDrafts();
        expect(recovered, hasLength(2));
        final pending = recovered.singleWhere((d) => d.inferred);
        expect(pending.ready, false);
        pending.foil = true; // Finish changes do not acknowledge the printing.
        expect(pending.ready, false);
        pending.inferred =
            false; // Explicit edition choice, as performed by the UI.
        await store.saveScanDraft(pending);
        expect(await store.commitScanDrafts(), 2);
        expect(await store.totalQuantity(), 2);
        expect(await store.commitScanDrafts(), 0);
      } finally {
        await store.close();
        await dir.delete(recursive: true);
      }
    },
  );
  for (final writeFails in [false, true]) {
    testWidgets(
      'Inferred edition requires persisted explicit choice; write fails=$writeFails',
      (tester) async {
        final store = writeFails ? FailingChoiceStore() : DraftStore();
        final api = FakeApi();
        final draft = inferredDraft();
        try {
          await tester.pumpWidget(
            MaterialApp(
              home: SessionReviewScreen(
                store: store,
                api: api,
                drafts: [draft],
              ),
            ),
          );
          final confirm = find.widgetWithText(
            FilledButton,
            'Confirmar e adicionar 1 cartas',
          );
          expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
          expect(
            find.text(
              'Escolha a edição para confirmar esta impressão sugerida.',
            ),
            findsOneWidget,
          );
          expect(find.textContaining('Acabamento indisponível'), findsNothing);
          await tester.tap(find.byType(CheckboxListTile));
          await tester.pumpAndSettle();
          expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
          await tester.tap(find.text('Escolher edição'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Selecionar'));
          await tester.pumpAndSettle();
          expect(
            tester.widget<FilledButton>(confirm).onPressed,
            writeFails ? isNull : isNotNull,
          );
          expect(store.commits, 0);
          if (writeFails) {
            expect(
              find.text(
                'Escolha a edição para confirmar esta impressão sugerida.',
              ),
              findsOneWidget,
            );
          } else {
            expect(draft.inferred, false);
            expect(store.writes, 2); // Finish edit and edition selection.
          }
        } finally {
          api.close();
        }
      },
    );
  }
  testWidgets(
    'Checking reprints does not replace explicit choice for inferred evidence',
    (tester) async {
      final store = BatchStore(), api = FakeApi();
      final draft = inferredDraft()..needsPrintCheck = true;
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: SessionReviewScreen(store: store, api: api, drafts: [draft]),
          ),
        );
        await tester.tap(find.text('Verificar reimpressões (1)'));
        await tester.pumpAndSettle();
        expect(store.edited.single.needsPrintCheck, false);
        expect(store.edited.single.inferred, true);
        expect(store.edited.single.ready, false);
        final confirm = find.widgetWithText(
          FilledButton,
          'Confirmar e adicionar 1 cartas',
        );
        expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
        await tester.tap(find.text('Escolher edição'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Selecionar'));
        await tester.pumpAndSettle();
        expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
        expect(store.commits, 0);
      } finally {
        api.close();
      }
    },
  );
}
