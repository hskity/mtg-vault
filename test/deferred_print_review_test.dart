import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/domain/card_print.dart';
import 'package:mtg_vault/domain/scan_draft.dart';
import 'package:mtg_vault/features/scanner/session_review_screen.dart';
import 'session_workflow_new_test.dart' show BatchStore;
import 'recognition_test.dart' show FakeApi, fixture;

class DelayedCheckApi extends FakeApi {
  final check = Completer<ScryfallResult<List<CardPrint>>>();
  int calls = 0;
  @override
  Future<ScryfallResult<List<CardPrint>>> possibleReprints(CardPrint card) {
    calls++;
    return check.future;
  }
}

void main() {
  for (final cancelled in [false, true]) {
    testWidgets(
      'Dados vencidos/cancelamento mantêm revisão pendente: $cancelled',
      (tester) async {
        final api = DelayedCheckApi(), store = BatchStore();
        final draft = ScanDraft(
          id: 'a',
          candidates: [fixture('original', 'm11')],
          selected: fixture('original', 'm11'),
          date: DateTime.now(),
          identity: [],
          needsPrintCheck: true,
        );
        await tester.pumpWidget(
          MaterialApp(
            home: SessionReviewScreen(
              store: store,
              api: api,
              drafts: [draft, draft.duplicate('b')],
            ),
          ),
        );
        await tester.tap(find.text('Verificar reimpressões (2)'));
        await tester.pump();
        if (cancelled) {
          await tester.tap(find.text('Cancelar verificação'));
          await tester.pump();
        }
        api.check.complete(ScryfallResult(<CardPrint>[], stale: !cancelled));
        await tester.pumpAndSettle();
        expect(api.calls, 1);
        expect(store.edited, isEmpty);
        expect(find.text('Verificar reimpressões (2)'), findsOneWidget);
        expect(
          tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
          isNull,
        );
        api.close();
      },
    );
  }
  for (final alternatives in [false, true]) {
    testWidgets('Verificação adiada na revisão: alternativas=$alternatives', (
      tester,
    ) async {
      final store = BatchStore(), api = FakeApi(reprints: alternatives);
      final d = ScanDraft(
        id: 'a',
        candidates: [fixture('original', 'm11')],
        selected: fixture('original', 'm11'),
        date: DateTime.now(),
        identity: [],
        needsPrintCheck: true,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: SessionReviewScreen(store: store, api: api, drafts: [d]),
        ),
      );
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      await tester.tap(find.text('Verificar reimpressões (1)'));
      await tester.pumpAndSettle();
      expect(store.edited.single.needsPrintCheck, false);
      if (alternatives) {
        expect(store.edited.single.selected, isNull);
        expect(store.edited.single.candidates, hasLength(2));
        expect(
          tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
          isNull,
        );
        await tester.tap(find.text('Escolher edição'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Selecionar').first);
        await tester.pumpAndSettle();
      }
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNotNull,
      );
      api.close();
    });
  }
}
