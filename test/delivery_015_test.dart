import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mtg_vault/data/edition_library.dart';
import 'package:mtg_vault/data/api_cache.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/domain/card_print.dart';
import 'package:mtg_vault/domain/scan_draft.dart';
import 'package:mtg_vault/features/scanner/session_review_screen.dart';
import 'package:mtg_vault/features/shared/card_widgets.dart';
import 'package:mtg_vault/recognition/evidence.dart';
import 'package:mtg_vault/recognition/print_resolver.dart';
import 'package:mtg_vault/recognition/scan_profile.dart';
import 'edition_library_test.dart' show MemoryCache;
import 'recognition_test.dart' show reading, fixture;
import 'session_review_test.dart' show DraftStore;

ScanDraft draft(
  String id,
  CardPrint? selected, {
  bool inferred = false,
  bool checks = false,
}) => ScanDraft(
  id: id,
  candidates: selected == null ? [] : [selected],
  selected: selected,
  date: DateTime.utc(2026),
  identity: [],
  inferred: inferred,
  needsPrintCheck: checks,
  recognizedName: selected?.name,
);

void main() {
  test(
    'Pending reasons distinguish missing card, edition, inference, check and finish',
    () {
      final foil = CardPrint({
        ...fixture('foil', 'm11').raw,
        'finishes': ['foil'],
      });
      final d = draft('d', foil, inferred: true, checks: true);
      expect(d.pendingReasons, [
        ScanPendingReason.inferred,
        ScanPendingReason.reprints,
        ScanPendingReason.finish,
      ]);
      expect(d.ready, false);
      d.foil = true;
      expect(d.pendingReasons, [
        ScanPendingReason.inferred,
        ScanPendingReason.reprints,
      ]);
      d.inferred = d.needsPrintCheck = false;
      expect(d.ready, true);
      final restored = ScanDraft.fromRow(d.toRow());
      expect(restored.recognizedName, 'Lightning Bolt');
      expect(restored.ready, true);
      expect(draft('empty', null).pendingReasons, [
        ScanPendingReason.unidentified,
      ]);
      final edition = draft('edition', null)..candidates.add(foil);
      expect(edition.pendingReasons, [ScanPendingReason.edition]);
      final old = d.toRow();
      final body = jsonDecode(old['body'] as String) as Map<String, dynamic>;
      body.remove('recognized_name');
      old['body'] = jsonEncode(body);
      expect(ScanDraft.fromRow(old).recognizedName, isNull);
    },
  );

  test(
    'English policy ignores detected language but keeps set and suffix; legacy data still parses',
    () {
      final e = CardEvidence.fromReading(
        reading('C 149★ M11 DE PT'),
        assumeEnglish: true,
      );
      expect(e.language, 'en');
      expect(e.setCode, 'm11');
      expect(e.number, '149★');
      expect(CardEvidence.fromReading(reading('C 149 M11 PT')).language, 'pt');
    },
  );

  for (final mode in [
    'unique',
    'multiple',
    'stale',
    'partial-local',
    'wrong-name',
    'wrong-oracle',
    'truncated',
  ]) {
    test(
      'Unique printing requires complete fresh global English coverage: $mode',
      () async {
        final c = fixture('00000000-0000-0000-0000-000000000002', 'm11');
        var global = 0;
        final cache = MemoryCache();
        final client = MockClient((r) async {
          final q = r.url.queryParameters['q'] ?? '';
          expect(q, contains('lang:en'));
          final complete = q.contains('oracleid:');
          if (complete) global++;
          if (complete && (mode == 'partial-local' || mode == 'stale'))
            throw http.ClientException('offline');
          final cards = [
            c.raw,
            if (complete && mode == 'multiple')
              {...c.raw, 'id': '00000000-0000-0000-0000-000000000003'},
          ];
          if (complete && mode == 'wrong-oracle')
            cards[0] = {
              ...c.raw,
              'oracle_id': '00000000-0000-0000-0000-000000000099',
            };
          return http.Response(
            jsonEncode({
              'data': cards,
              'has_more': complete && mode == 'truncated',
              if (complete && mode == 'truncated')
                'next_page':
                    'https://api.scryfall.com/cards/search?q=oracleid:${c.oracleId}%20lang:en&page=${global + 1}',
            }),
            200,
          );
        });
        final api = ScryfallClient(cache: cache, client: client);
        final library = EditionLibrary(MemoryCache());
        await library.select({'m11'});
        await library.save('m11', [c]);
        if (mode == 'stale') {
          final uri = Uri.https('api.scryfall.com', '/cards/search', {
            'q': '(oracleid:${c.oracleId} lang:en) game:paper',
            'unique': 'prints',
            'include_multilingual': 'true',
            'include_variations': 'true',
            'order': 'released',
            'dir': 'desc',
          });
          // A failed fetch may use expired cache, but cannot establish uniqueness.
          cache.entries[uri.toString()] = CacheEntry(
            jsonEncode({
              'data': [c.raw],
              'has_more': false,
            }),
            DateTime.utc(2020),
          );
        }
        try {
          final r = await PrintResolver(api).resolve(
            reading(
              '',
              name: mode == 'wrong-name' ? 'Wrong Card' : 'Lightning Bolt',
            ),
            profile: ScanProfile.balanced,
            library: mode == 'partial-local' ? library : null,
          );
          expect(r.uniquePrintVerified, mode == 'unique');
          if (mode == 'unique') {
            expect(r.suggestedPrint?.id, c.id);
            expect(r.eligibleForAuto, true);
          }
          if (mode == 'wrong-name') expect(global, 0);
          if (mode == 'truncated') expect(global, 4);
        } finally {
          api.close();
          client.close();
        }
      },
    );
  }

  test('Face names are indexed locally without merging printing IDs', () async {
    final cache = MemoryCache(), library = EditionLibrary(MemoryCache());
    final c = CardPrint({
      ...fixture('adventure', 'm11').raw,
      'name': 'Bird // Secrets',
      'card_faces': [
        {'name': 'Bird'},
        {'name': 'Secrets'},
      ],
    });
    await library.select({'m11'});
    await library.save('m11', [c]);
    expect(
      library
          .candidates(
            CardEvidence.fromReading(
              reading('', name: 'Bird'),
              assumeEnglish: true,
            ),
          )
          .single
          .id,
      c.id,
    );
    expect(c.recognitionNames, containsAll(['Bird', 'Secrets']));
    expect(cache.entries, isEmpty);
  });

  testWidgets(
    'Pending filter exposes two cards, all reasons and original positions, preserves data',
    (tester) async {
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = ScryfallClient(cache: MemoryCache());
      final store = DraftStore();
      final ready = draft('ready', fixture('ready', 'm11'));
      final a = draft(
        'a',
        CardPrint({
          ...fixture('a', 'm11').raw,
          'name': 'Subterranean Schooner',
          'finishes': ['foil'],
        }),
      );
      final b = draft(
        'b',
        CardPrint({
          ...fixture('b', 'm11').raw,
          'name': 'Waterbender Ascension',
        }),
        inferred: true,
        checks: true,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: SessionReviewScreen(
            store: store,
            api: api,
            drafts: [ready, a, b],
          ),
        ),
      );
      expect(find.text('3 leituras · 2 pendentes de revisão'), findsOneWidget);
      await tester.tap(find.text('Ver pendências (2)'));
      await tester.pumpAndSettle();
      expect(find.text('2. Subterranean Schooner'), findsOneWidget);
      expect(find.text('3. Waterbender Ascension'), findsOneWidget);
      expect(
        find.byType(CardPicture),
        findsOneWidget,
      ); // Inferred item shows photo, not an arbitrary official printing.
      expect(find.text('1. Lightning Bolt'), findsNothing);
      expect(
        find.textContaining('Acabamentos disponíveis: Foil.'),
        findsOneWidget,
      );
      expect(find.text(ScanPendingReason.finish.label), findsOneWidget);
      expect(find.text(ScanPendingReason.inferred.label), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(
                FilledButton,
                'Confirmar e adicionar 3 cartas',
              ),
            )
            .onPressed,
        isNull,
      );
      await tester.tap(find.byType(CheckboxListTile).first);
      await tester.pumpAndSettle();
      expect(a.ready, true);
      expect(find.text('2. Subterranean Schooner'), findsNothing);
      expect(store.commits, 0);
      expect(store.writes, 1);
      api.close();
    },
  );
  testWidgets(
    'Phone-sized review exposes finish correction without overflow or automatic foil',
    (tester) async {
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = ScryfallClient(cache: MemoryCache());
      final store = DraftStore();
      final d = draft(
        'phone',
        CardPrint({
          ...fixture('foil', 'm11').raw,
          'name': 'Subterranean Schooner',
          'finishes': ['foil'],
        }),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: SessionReviewScreen(store: store, api: api, drafts: [d]),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(d.foil, false);
      expect(store.writes, 0);
      await tester.ensureVisible(find.text('Corrigir acabamento'));
      await tester.tap(find.text('Corrigir acabamento'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Foil').last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(d.foil, true);
      expect(d.ready, true);
      expect(store.writes, 1);
      expect(store.commits, 0);
      api.close();
    },
  );
  testWidgets(
    'Filtering and fixing a pending card cannot keep hidden batch selections',
    (tester) async {
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = ScryfallClient(cache: MemoryCache());
      final store = DraftStore();
      final ready = draft('ready', fixture('r', 'm11'));
      final pending = draft(
        'pending',
        CardPrint({
          ...fixture('p', 'm11').raw,
          'finishes': ['foil'],
        }),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: SessionReviewScreen(
            store: store,
            api: api,
            drafts: [ready, pending],
          ),
        ),
      );
      await tester.tap(find.byType(Checkbox).first);
      await tester.pump();
      expect(find.text('Editar 1 selecionadas'), findsOneWidget);
      await tester.tap(find.text('Ver pendências (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Editar 1 selecionadas'), findsNothing);
      await tester.tap(find.byType(Checkbox).first);
      await tester.pump();
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();
      expect(pending.ready, true);
      expect(find.text('Editar 1 selecionadas'), findsNothing);
      expect(store.writes, 1);
      expect(store.commits, 0);
      api.close();
    },
  );
}
