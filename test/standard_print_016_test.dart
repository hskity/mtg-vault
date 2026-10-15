import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/data/edition_library.dart';
import 'package:mtg_vault/domain/card_print.dart';
import 'package:mtg_vault/domain/scan_draft.dart';
import 'package:mtg_vault/features/scanner/session_review_screen.dart';
import 'package:mtg_vault/recognition/print_resolver.dart';
import 'package:mtg_vault/recognition/scan_profile.dart';
import 'package:mtg_vault/recognition/standard_print_policy.dart';
import 'recognition_test.dart' show FakeApi, fixture, reading;
import 'edition_library_test.dart' show MemoryCache;
import 'session_workflow_new_test.dart' show BatchStore;

class PolicyApi extends FakeApi {
  PolicyApi(
    this.cards, {
    this.stale = false,
    this.named,
    this.exact,
    this.offline = false,
  });
  final List<CardPrint> cards;
  final CardPrint? named, exact;
  final bool stale, offline;
  int searches = 0;
  @override
  Future<ScryfallResult<List<CardPrint>>> searchPrints(
    String query, {
    int maxPages = 4,
  }) async {
    searches++;
    if (offline) throw const ScryfallException('offline');
    return ScryfallResult(
      query.contains('oracleid:') || named == null ? cards : <CardPrint>[],
      stale: stale,
    );
  }

  @override
  Future<ScryfallResult<CardPrint?>> fuzzyName(String name) async =>
      ScryfallResult(named, stale: stale);
  @override
  Future<ScryfallResult<CardPrint?>> exactPrint(
    String set,
    String number,
    String language,
  ) async => ScryfallResult(exact, stale: stale);
}

class CancelPolicyApi extends PolicyApi {
  CancelPolicyApi(super.cards);
  final pending = Completer<void>();
  @override
  Future<ScryfallResult<List<CardPrint>>> searchPrints(
    String query, {
    int maxPages = 4,
  }) async {
    searches++;
    await pending.future;
    return ScryfallResult(cards);
  }
}

class FailureBatch extends BatchStore {
  @override
  Future<void> saveScanDrafts(List<ScanDraft> drafts) async =>
      throw StateError('disk failed');
}

List<CardPrint> real(String name) =>
    (jsonDecode(File('test/fixtures/prints_016.json').readAsStringSync())
            as Map<String, dynamic>)[name]
        .map<CardPrint>(
          (raw) => CardPrint(Map<String, dynamic>.from(raw as Map)),
        )
        .toList();

void main() {
  for (final profile in [ScanProfile.balanced, ScanProfile.fast]) {
    for (final entry in {
      'Attercop': '116',
      'Down in the Valley': '124',
      'Roll-Roll-Roll-Roll': '54',
      'The Master of Lake-town': '77',
      'Bilbo, Thief in the Night': '33',
    }.entries) {
      test(
        '${profile.name}: ${entry.key} uses sole/basic printing despite conflicting footer',
        () async {
          final cards = real(entry.key),
              api = PolicyApi(cards.reversed.toList());
          final result = await PrintResolver(api).resolve(
            reading('C 999 HOB EN C 555 HOB EN', name: entry.key),
            profile: profile,
          );
          expect(result.suggestedPrint?.collectorNumber, entry.value);
          expect(result.requireReview, false);
          expect(result.deferredPrintCheck, false);
          expect(result.uniquePrintVerified, cards.length == 1);
          expect(result.standardAssumed, cards.length != 1);
          expect(result.candidates, hasLength(cards.length));
          expect(
            result.exactEvidence,
            false,
          ); // Chosen inventory default is not a read footer.
          api.close();
        },
      );
    }
  }
  test('Readable exact alternate outranks ordinary default', () async {
    final cards = real('Bilbo, Thief in the Night');
    final alternate = cards.firstWhere((c) => c.collectorNumber == '219');
    final api = PolicyApi(cards, exact: alternate);
    final result = await PrintResolver(api).resolve(
      reading('R 219 HOB EN', name: alternate.name),
      profile: ScanProfile.balanced,
    );
    expect(result.suggestedPrint?.id, alternate.id);
    expect(result.exactEvidence, true);
    expect(result.standardAssumed, false);
    expect(api.searches, 0);
    api.close();
  });
  test(
    'Partial edition containing only alternate needs global list and selects ordinary',
    () async {
      final cards = real('Bilbo, Thief in the Night'),
          api = PolicyApi(real('Bilbo, Thief in the Night'));
      final library = EditionLibrary(MemoryCache());
      await library.select({'hob'});
      await library.save('hob', [cards.last]);
      final result = await PrintResolver(api).resolve(
        reading('', name: cards.first.name),
        profile: ScanProfile.balanced,
        library: library,
      );
      expect(result.suggestedPrint?.collectorNumber, '33');
      expect(result.uniquePrintVerified, false);
      expect(api.searches, 1);
      api.close();
    },
  );
  for (final mode in [
    'stale',
    'offline',
    'different-identity',
    'two-oracles',
    'no-basic',
  ]) {
    test('Cannot assume default from $mode', () async {
      final base = fixture('a', 'm11');
      final cards = mode == 'no-basic'
          ? [
              CardPrint({...base.raw, 'full_art': true}),
              CardPrint({
                ...base.raw,
                'id': 'b',
                'frame_effects': ['extendedart'],
              }),
            ]
          : [
              base,
              if (mode == 'two-oracles')
                CardPrint({
                  ...base.raw,
                  'id': 'b',
                  'oracle_id': '00000000-0000-0000-0000-000000000088',
                }),
            ];
      final api = PolicyApi(
        cards,
        stale: mode == 'stale',
        offline: mode == 'offline',
        named: mode == 'different-identity'
            ? CardPrint({...base.raw, 'name': 'Harried Artisan'})
            : null,
      );
      final result = await PrintResolver(api).resolve(
        reading(
          '',
          name: mode == 'different-identity' ? 'Attercop' : base.name,
        ),
        profile: ScanProfile.balanced,
      );
      expect(result.suggestedPrint, isNull);
      expect(result.standardAssumed, false);
      expect(result.uniquePrintVerified, false);
      api.close();
    });
  }
  test(
    'Catalogued translated name and minor OCR repair map to English printing',
    () async {
      final base = fixture('a', 'm11');
      for (final title in ['Raio', 'Lightning Bo1t']) {
        final api = PolicyApi(
          [base],
          named: CardPrint({...base.raw, 'printed_name': 'Raio', 'lang': 'pt'}),
        );
        final result = await PrintResolver(
          api,
        ).resolve(reading('', name: title), profile: ScanProfile.balanced);
        expect(result.suggestedPrint?.language, 'en');
        expect(result.uniquePrintVerified, true);
        api.close();
      }
    },
  );
  test(
    'Basic selection excludes treatments/promos; mechanics are not treatments and prices never rank',
    () {
      final base = fixture('z', 'm11');
      final basic = CardPrint({
        ...base.raw,
        'frame_effects': ['legendary', 'enchantment'],
        'prices': {'usd': '9999'},
        'released_at': '2010-01-01',
      });
      final variants = [
        for (final raw in [
          {'full_art': true},
          {'promo': true},
          {'variation': true},
          {'border_color': 'borderless'},
          {
            'frame_effects': ['extendedart'],
          },
          {
            'frame_effects': ['showcase'],
          },
          {
            'promo_types': ['confettifoil'],
          },
          {'set_type': 'promo'},
        ])
          CardPrint({
            ...base.raw,
            ...raw,
            'id': raw.toString(),
            'prices': {'usd': '.01'},
          }),
      ];
      expect(StandardPrintPolicy.choose([...variants, basic])?.id, basic.id);
      final reprint = CardPrint({
        ...basic.raw,
        'id': 'new',
        'set': 'new',
        'released_at': '2026-01-01',
      });
      expect(StandardPrintPolicy.choose([reprint, basic])?.id, basic.id);
      expect(
        StandardPrintPolicy.choose([reprint, basic], preferredSet: 'new')?.id,
        reprint.id,
      );
    },
  );
  test(
    'Default provenance survives recovery/copy and does not remove finish conflict',
    () {
      final c = CardPrint({
        ...fixture('a', 'm11').raw,
        'finishes': ['foil'],
      });
      final d = ScanDraft(
        id: 'd',
        candidates: [c],
        selected: c,
        date: DateTime.utc(2026),
        identity: [],
        printChoiceBasis: 'standard_assumed',
      );
      final restored = ScanDraft.fromRow(d.toRow()).duplicate('copy');
      expect(restored.printChoiceBasis, 'standard_assumed');
      expect(restored.ready, false);
      restored.foil = true;
      expect(restored.ready, true);
    },
  );
  test(
    'Canceled default resolution stops before the global follow-up query',
    () async {
      final api = CancelPolicyApi([fixture('a', 'm11')]);
      var active = true;
      final result = PrintResolver(
        api,
      ).resolveDefaultName('Lightning Bolt', stillCurrent: () => active);
      active = false;
      api.pending.complete();
      await expectLater(result, throwsA(isA<ResolutionSuperseded>()));
      expect(api.searches, 1);
      api.close();
    },
  );
  for (final fail in [false, true]) {
    testWidgets(
      'Explicit bulk applies to pending only and preserves finish/manual/data; failure=$fail',
      (tester) async {
        tester.view.physicalSize = const Size(900, 1600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final cards = real('Bilbo, Thief in the Night'),
            api = PolicyApi(real('Bilbo, Thief in the Night'));
        final store = fail ? FailureBatch() : BatchStore();
        final pending = ScanDraft(
          id: 'pending',
          candidates: cards,
          date: DateTime.utc(2026),
          identity: ['id'],
          recognizedName: cards.first.name,
          inferred: true,
          foil: true,
        );
        final manual = ScanDraft(
          id: 'manual',
          candidates: [cards.last],
          selected: cards.last,
          date: DateTime.utc(2026),
          identity: [],
          foil: true,
          printChoiceBasis: 'manual',
        );
        await tester.pumpWidget(
          MaterialApp(
            home: SessionReviewScreen(
              store: store,
              api: api,
              drafts: [pending, manual],
            ),
          ),
        );
        await tester.tap(find.text('Aplicar impressão básica às pendentes'));
        await tester.pumpAndSettle();
        expect(manual.selected?.id, cards.last.id);
        expect(manual.printChoiceBasis, 'manual');
        expect(store.commits, 0);
        if (fail) {
          expect(store.edited, isEmpty);
          expect(pending.selected, isNull);
          expect(
            find.textContaining('As leituras foram preservadas'),
            findsOneWidget,
          );
        } else {
          expect(store.edited, hasLength(1));
          final d = store.edited.single;
          expect(d.selected?.collectorNumber, '33');
          expect(d.foil, true);
          expect(d.ready, true);
          expect(
            find.text('Impressão básica assumida · edição física não lida'),
            findsOneWidget,
          );
        }
        api.close();
      },
    );
  }
}
