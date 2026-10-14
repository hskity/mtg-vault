import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/domain/scan_draft.dart';
import 'package:mtg_vault/domain/named_collection.dart';
import 'package:mtg_vault/features/scanner/session_review_screen.dart';

import 'recognition_test.dart' show FakeApi, fixture;

class DraftStore implements CollectionStore {
  int commits = 0, writes = 0;
  @override
  Future<void> saveScanDraft(ScanDraft d) async {
    writes++;
  }

  @override
  Future<List<NamedCollection>> collections() async => [
    const NamedCollection(1, 'Minha coleção'),
    const NamedCollection(2, 'Trocas'),
  ];
  int? destination;
  @override
  Future<int> commitScanDrafts({int collectionId = 1}) async {
    destination = collectionId;
    commits++;
    return 1;
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  testWidgets(
    'Edição ambígua bloqueia lote; escolher e marcar foil só salva no fim',
    (tester) async {
      final store = DraftStore(), api = FakeApi();
      final d = ScanDraft(
        id: '1',
        candidates: [fixture('a', 'm11'), fixture('b', 'clb')],
        date: DateTime.utc(2026),
        identity: ['bolt'],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: SessionReviewScreen(store: store, api: api, drafts: [d]),
        ),
      );
      final save = find.widgetWithText(
        FilledButton,
        'Confirmar e adicionar 1 cartas',
      );
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      expect(
        tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isFalse,
      );
      await tester.tap(find.text('Escolher edição'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Selecionar').first);
      await tester.pumpAndSettle();
      expect(store.commits, 0);
      expect(store.writes, 1);
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();
      expect(d.foil, isTrue);
      expect(store.writes, 2);
      await tester.tap(save);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(store.commits, 0);
      expect(find.text('Em qual coleção deseja salvar?'), findsOneWidget);
      await tester.tap(find.text('Trocas'));
      await tester.pumpAndSettle();
      expect(store.commits, 1);
      expect(store.destination, 2);
      api.close();
    },
  );
}
