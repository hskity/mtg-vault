import 'package:mtg_vault/features/shared/card_widgets.dart';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mtg_vault/data/api_cache.dart';
import 'package:mtg_vault/data/scan_decision_journal.dart';
import 'package:mtg_vault/data/print_correction_memory.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/domain/card_print.dart';
import 'package:mtg_vault/recognition/ocr_service.dart';
import 'package:mtg_vault/recognition/evidence.dart';
import 'package:mtg_vault/recognition/print_resolver.dart';
import 'package:mtg_vault/recognition/scan_profile.dart';
import 'package:mtg_vault/recognition/print_details.dart';
import 'package:mtg_vault/recognition/batch_print_preference.dart';
import 'package:mtg_vault/features/scanner/print_choice_badge.dart';
import 'package:mtg_vault/features/scanner/session_review_screen.dart';
import 'package:mtg_vault/domain/scan_draft.dart';
import 'session_review_test.dart' show DraftStore;
import 'recognition_test.dart' show fixture, FakeApi;

class Cache025 implements ApiCache {
  final values = <String, CacheEntry>{};
  @override
  Future<CacheEntry?> readCache(String key) async => values[key];
  @override
  Future<void> writeCache(String key, CacheEntry entry) async {
    values[key] = entry;
  }
}

class ReviewStore025 extends DraftStore {
  final cache = Cache025();
  @override
  Future<CacheEntry?> readCache(String key) => cache.readCache(key);
  @override
  Future<void> writeCache(String key, CacheEntry entry) =>
      cache.writeCache(key, entry);
}

class EndpointFailApi025 extends FakeApi {
  EndpointFailApi025({this.stale = false});
  final bool stale;
  @override
  Future<ScryfallResult<CardPrint?>> exactPrint(
    String set,
    String number,
    String language,
  ) async => throw StateError('offline endpoint');
  @override
  Future<ScryfallResult<List<CardPrint>>> searchPrints(
    String query, {
    int maxPages = 4,
  }) async => ScryfallResult([
    fixture('m11', 'm11'),
    fixture('clb', 'clb'),
  ], stale: stale);
}

OcrReading lines025(List<String> footer) =>
    OcrReading('Lightning Bolt\n${footer.join('\n')}', [
      const OcrLine('Lightning Bolt', .05, .05),
      for (final line in footer) OcrLine(line, .91, .05),
    ], nameHint: 'Lightning Bolt');
Uint8List image025(int variant) {
  final image = img.Image(width: 240, height: 336);
  for (var y = 0; y < 336; y++)
    for (var x = 0; x < 240; x++) {
      var value = 190;
      if (y > 54 && y < 178 && x > 24 && x < 216)
        value = (x ~/ 12 + y ~/ 12) % 2 == 0 ? 45 : 220;
      if (x < 24 || x > 216) value = ((y ~/ 14 + variant) % 3) * 90;
      if (x > 184 && y > 171 && y < 225)
        value = ((x ~/ 3 + (variant == 0 ? y ~/ 4 : 2 * (y ~/ 4))) % 2) * 235;
      image.setPixelRgba(x, y, value, value, value, 255);
    }
  return Uint8List.fromList(img.encodeJpg(image, quality: 95));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Isolated collector number requires a set-language pair and excludes years',
    () {
      final good = CardEvidence.fromReading(
        lines025(['0149', 'M11 PT']),
        assumeEnglish: true,
      );
      expect(good.number, '149');
      expect(good.setCode, 'm11');
      expect(good.language, 'en');
      expect(CardEvidence.fromReading(lines025(['149'])).number, isNull);
      expect(
        CardEvidence.fromReading(lines025(['2026', 'M11 EN'])).number,
        isNull,
      );
      expect(
        CardEvidence.fromReading(lines025(['© 2026 Wizards', 'M11 EN'])).number,
        isNull,
      );
      expect(
        CardEvidence.fromReading(
          lines025(['149', '150', 'M11 EN']),
        ).conflicting,
        true,
      );
    },
  );
  test(
    'Complete identity query recovers exact footer after endpoint failure',
    () async {
      final api = EndpointFailApi025();
      final result = await PrintResolver(
        api,
      ).resolve(lines025(['0149', 'CLB PT']), profile: ScanProfile.fast);
      expect(result.suggestedPrint?.id, 'clb');
      expect(result.exactEvidence, true);
      expect(result.standardAssumed, false);
      api.close();
    },
  );
  test(
    'Stale or conflicting complete responses cannot confirm footer',
    () async {
      for (final stale in [true, false]) {
        final api = EndpointFailApi025(stale: stale);
        final result = await PrintResolver(api).resolve(
          lines025(stale ? ['149', 'CLB PT'] : ['149', '150', 'CLB PT']),
          profile: ScanProfile.fast,
        );
        expect(result.exactEvidence, false);
        api.close();
      }
    },
  );
  test(
    'Fast footer selective: known title, partial evidence, singleton and deadline',
    () {
      final known = lines025([]);
      expect(
        needsEditionFooter(known, {
          'enhanceFooter': false,
          'selectiveFooter': true,
        }),
        true,
      );
      expect(
        needsEditionFooter(const OcrReading('???', []), {
          'enhanceFooter': false,
          'selectiveFooter': true,
        }),
        false,
      );
      expect(
        needsEditionFooter(known, {'singlePrintForName': (String _) => true}),
        false,
      );
      expect(
        needsEditionFooter(lines025(['C 149']), {
          'singlePrintForName': (String _) => true,
        }),
        true,
      );
      expect(needsEditionFooter(lines025(['C 149 M11 EN']), {}), false);
      expect(
        needsEditionFooter(known, {
          'deadlineUtcMs': DateTime.now().millisecondsSinceEpoch + 400,
        }),
        false,
      );
    },
  );
  for (final mode in ['fast', 'failure', 'singleton', 'complete', 'deadline']) {
    test(
      'Pinned memory footer $mode releases handle and does not retake photo',
      () async {
        const channel = MethodChannel('br.com.henrique.mtg_vault/scan_image');
        final calls = <String>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              calls.add(call.method);
              if (call.method == 'prepare')
                return {
                  'handle': 7,
                  'width': 240,
                  'height': 336,
                  'luma': Uint8List(96 * 136),
                  'thumbnail': Uint8List(20),
                  'prepare_ms': 1,
                };
              if (call.method == 'release') {
                expect((call.arguments as Map)['handle'], 7);
                return null;
              }
              final a = call.arguments as Map;
              expect(a['handle'], 7);
              if (a['region'] == 'footer') {
                if (mode == 'failure')
                  throw PlatformException(code: 'footer_failed');
                return {
                  'text': '0149\nM11 PT',
                  'lines': [
                    {'text': '0149', 'top': .9, 'left': .1},
                    {'text': 'M11 PT', 'top': .95, 'left': .1},
                  ],
                  'native_ms': 1,
                };
              }
              return {
                'text': 'Raio',
                'lines': [
                  {'text': 'Raio', 'top': .05, 'left': .05},
                  if (mode == 'complete')
                    {'text': 'C 149 M11 PT', 'top': .9, 'left': .1},
                ],
                'native_ms': 1,
              };
            });
        final ocr = OcrService();
        try {
          final value = await ocr.read({
            'planes': <Object>[],
            'enhanceFooter': false,
            'selectiveFooter': true,
            'selectName': (OcrReading _) => 'Lightning Bolt',
            if (mode == 'singleton') 'singlePrintForName': (String _) => true,
            if (mode == 'deadline')
              'deadlineUtcMs': DateTime.now().millisecondsSinceEpoch + 700,
          });
          expect(value.nameHint, 'Lightning Bolt');
          expect(
            calls.where((c) => c == 'recognize').length,
            ['fast', 'failure'].contains(mode) ? 2 : 1,
          );
          expect(calls.last, 'release');
          if (mode == 'fast')
            expect(CardEvidence.fromReading(value).number, '149');
          if (mode == 'failure') expect(value.text, 'Raio');
        } finally {
          await ocr.close();
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null);
        }
      },
    );
  }
  test(
    'Journal survives instance changes, bounded to 200 and excludes photos/full OCR',
    () async {
      final cache = Cache025();
      final journal = ScanDecisionJournal(cache);
      for (var i = 0; i < 205; i++)
        await journal.append(
          session: 's',
          attempt: i,
          profile: 'fast',
          outcome: 'resolved',
          reading: OcrReading(
            'PRIVATE FULL OCR',
            const [
              OcrLine('Raio', .05, .1),
              OcrLine('PRIVATE BODY', .5, .1),
              OcrLine('M11 PT', .9, .1),
            ],
            nameHint: 'Lightning Bolt',
            photo: Uint8List.fromList([1, 2, 3]),
          ),
          result: Recognition([
            PrintCandidate(fixture('a', 'm11'), .9, 'basic'),
          ], standardAssumed: true),
        );
      final export = await ScanDecisionJournal(cache).export();
      final data = jsonDecode(export) as Map;
      expect((data['records'] as List).length, 200);
      expect(data['records'].first['attempt'], 5);
      expect(data['records'].last['english_name'], 'Lightning Bolt');
      expect(data['records'].last['choice_basis'], 'standard_assumed');
      expect(export, contains('Raio'));
      expect(export, contains('M11 PT'));
      expect(export, isNot(contains('PRIVATE')));
      expect(export, isNot(contains('photo')));
    },
  );
  test('Journal corrupted/expired storage cannot block next attempt', () async {
    final cache = Cache025();
    cache.values[ScanDecisionJournal.key] = CacheEntry(
      'corrupt',
      DateTime.now().add(const Duration(days: 1)),
    );
    await ScanDecisionJournal(
      cache,
    ).append(session: 's', attempt: 1, profile: 'fast', outcome: 'empty_ocr');
    expect(
      (jsonDecode(await ScanDecisionJournal(cache).export())['records'] as List)
          .length,
      1,
    );
    cache.values[ScanDecisionJournal.key] = CacheEntry(
      '[{"private":"old"}]',
      DateTime.utc(2000),
    );
    expect(
      jsonDecode(await ScanDecisionJournal(cache).export())['records'],
      isEmpty,
    );
  });
  test(
    'Same art: frame/symbol can rank variants but do not select or claim exactness',
    () {
      final a = image025(0), b = image025(1);
      final ranked = rankPrintDetails({
        'photo': b,
        'references': [
          {'id': 'a', 'bytes': a},
          {'id': 'b', 'bytes': b},
        ],
      });
      expect(ranked.first['id'], 'b');
      expect(ranked.first['score'], 0);
      expect((ranked.last['score'] as double), greaterThan(0));
      final tie = rankPrintDetails({
        'photo': a,
        'references': [
          {'id': 'a', 'bytes': a},
          {'id': 'b', 'bytes': a},
        ],
      });
      expect(tie[0]['score'], tie[1]['score']);
      expect(
        rankPrintDetails({'photo': Uint8List(0), 'references': []}),
        isEmpty,
      );
    },
  );
  test(
    'Correction memory requires same Oracle/printing details and has no auto-pick',
    () async {
      final cache = Cache025();
      final memory = PrintCorrectionMemory(cache);
      final card = fixture('a', 'm11'), other = fixture('b', 'clb');
      await memory.remember(card, image025(0));
      expect(
        await PrintCorrectionMemory(
          cache,
        ).hints(card.oracleId, image025(0), [card, other]),
        {'a'},
      );
      expect(await memory.hints('different', image025(0), [card]), isEmpty);
      expect(
        await memory.hints(card.oracleId, image025(1), [card, other]),
        isEmpty,
      );
      expect(await memory.hints(card.oracleId, image025(0), [other]), isEmpty);
      expect(
        await memory.hints(card.oracleId, image025(0), [
          CardPrint({...card.raw, 'collector_number': '150'}),
        ]),
        isEmpty,
      );
    },
  );
  test(
    'Batch preference only changes an assumed basic without contradicting physical footer',
    () {
      final a = fixture('a', 'm11'), b = fixture('b', 'clb');
      final base = Recognition([
        PrintCandidate(a, .9, 'basic'),
        PrintCandidate(b, .6, 'other'),
      ], standardAssumed: true);
      final hint = preferBatchSet(
        base,
        const CardEvidence(name: 'Lightning Bolt'),
        'clb',
      );
      expect(hint.suggestedPrint?.id, 'b');
      expect(hint.choiceBasis, 'standard_assumed');
      expect(hint.exactEvidence, false);
      expect(
        identical(
          preferBatchSet(base, const CardEvidence(setCode: 'm11'), 'clb'),
          base,
        ),
        true,
      );
      expect(
        identical(preferBatchSet(base, const CardEvidence(), 'dsk'), base),
        true,
      );
      final exact = Recognition([
        PrintCandidate(a, .97, 'footer'),
      ], exactEvidence: true);
      expect(
        identical(preferBatchSet(exact, const CardEvidence(), 'clb'), exact),
        true,
      );
    },
  );
  testWidgets(
    'Edition choice basis labels never call inventory defaults confirmed',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                PrintChoiceBadge(basis: 'exact_footer'),
                PrintChoiceBadge(basis: 'unique_catalogue'),
                PrintChoiceBadge(basis: 'standard_assumed'),
                PrintChoiceBadge(basis: 'manual'),
              ],
            ),
          ),
        ),
      );
      expect(find.text('Edição confirmada · rodapé'), findsOneWidget);
      expect(
        find.text('Única no catálogo · não lida no rodapé'),
        findsOneWidget,
      );
      expect(
        find.text('Impressão básica assumida · edição física não lida'),
        findsOneWidget,
      );
      expect(find.text('Edição escolhida por você'), findsOneWidget);
    },
  );
  testWidgets(
    'Diagnostic export requires explicit action and never changes the collection',
    (tester) async {
      final store = ReviewStore025(), api = FakeApi();
      await ScanDecisionJournal(store).append(
        session: 'test',
        attempt: 1,
        profile: 'fast',
        outcome: 'not_found',
      );
      final exports = <Map>[];
      const channel = MethodChannel('br.com.henrique.mtg_vault/files');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            expect(call.method, 'saveDiagnostic');
            exports.add(call.arguments as Map);
            return true;
          });
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: SessionReviewScreen(store: store, api: api, drafts: []),
          ),
        );
        expect(exports, isEmpty);
        await tester.tap(find.byTooltip('Exportar diagnóstico'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();
        expect(exports, isEmpty);
        await tester.tap(find.byTooltip('Exportar diagnóstico'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Salvar diagnóstico'));
        await tester.pumpAndSettle();
        expect(exports.length, 1);
        expect(exports.single['name'], endsWith('.json'));
        expect(
          jsonDecode(
            utf8.decode(exports.single['bytes'] as Uint8List),
          )['records'][0]['outcome'],
          'not_found',
        );
        expect(store.commits, 0);
        expect(store.writes, 0);
      } finally {
        api.close();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      }
    },
  );
  testWidgets(
    'Offline comparison leaves choice manual and records corrected printing',
    (tester) async {
      final store = ReviewStore025(), api = FakeApi();
      final a = fixture('a', 'm11'), b = fixture('b', 'clb');
      final draft = ScanDraft(
        id: 'd',
        candidates: [a, b],
        date: DateTime.now(),
        identity: [a.oracleId],
        selected: a,
        recognizedName: 'Lightning Bolt',
        printChoiceBasis: 'standard_assumed',
        photo: image025(0),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: SessionReviewScreen(store: store, api: api, drafts: [draft]),
        ),
      );
      await tester.tap(find.text('Alterar edição'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Comparar símbolo e moldura'));
      await tester.pumpAndSettle();
      expect(
        find.text('Sem referências disponíveis. Escolha pela edição e número.'),
        findsOneWidget,
      );
      expect(draft.selected?.id, 'a');
      expect(store.writes, 0);
      final option = find.byWidgetPredicate(
        (w) => w is PrintOption && w.card.id == 'b',
      );
      await tester.scrollUntilVisible(
        option,
        300,
        scrollable: find.byType(Scrollable).last,
      );
      final select = find.descendant(
        of: option,
        matching: find.text('Selecionar'),
      );
      await tester.ensureVisible(select);
      await tester.tap(select);
      await tester.pumpAndSettle();
      expect(draft.selected?.id, 'b');
      expect(draft.printChoiceBasis, 'manual');
      expect(store.writes, 1);
      final report =
          jsonDecode(await ScanDecisionJournal(store).export()) as Map;
      expect(report['records'].last['choice_basis'], 'manual');
      expect(report['records'].last['draft_id'], 'd');
      expect(report['records'].last['print_id'], 'b');
      api.close();
    },
  );
  testWidgets(
    'Read footer with deferred reprint checks is not labeled confirmed',
    (tester) async {
      final api = FakeApi(), store = DraftStore();
      final card = fixture('a', 'm11');
      await tester.pumpWidget(
        MaterialApp(
          home: SessionReviewScreen(
            store: store,
            api: api,
            drafts: [
              ScanDraft(
                id: 'a',
                candidates: [card],
                selected: card,
                date: DateTime.now(),
                identity: [card.oracleId],
                printChoiceBasis: 'exact_footer',
                needsPrintCheck: true,
              ),
            ],
          ),
        ),
      );

      expect(
        find.text('Rodapé lido · edição ainda em revisão'),
        findsOneWidget,
      );
      expect(find.text('Edição confirmada · rodapé'), findsNothing);
      api.close();
    },
  );
}
