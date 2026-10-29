import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mtg_vault/core/scan_performance.dart';
import 'package:mtg_vault/data/api_cache.dart';
import 'package:mtg_vault/data/scan_decision_journal.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/domain/card_print.dart';
import 'package:mtg_vault/domain/scan_draft.dart';
import 'package:mtg_vault/features/scanner/scanner_screen.dart';
import 'package:mtg_vault/recognition/ocr_service.dart';
import 'package:mtg_vault/recognition/print_resolver.dart';
import 'package:mtg_vault/recognition/printed_name_index.dart';
import 'package:mtg_vault/recognition/scan_profile.dart';
import 'quick_scanner_flow_test.dart' show FlowCamera, FlowOcr, PhotoOverrides;
import 'session_workflow_new_test.dart' show UndoStore;
import 'session_actions_023_test.dart' show draft;
import 'recognition_test.dart' show EmptyCache, fixture;

class ExperienceStore extends UndoStore {
  final cache = <String, CacheEntry>{};
  Completer<void>? heldSave;
  bool fail = false;
  @override
  Future<CacheEntry?> readCache(String key) async => cache[key];
  @override
  Future<void> writeCache(String key, CacheEntry value) async {
    cache[key] = value;
  }

  @override
  Future<void> saveScanDraft(ScanDraft row) async {
    await heldSave?.future;
    if (fail) throw StateError('disk full');
    final at = drafts.indexWhere((d) => d.id == row.id);
    if (at >= 0) {
      drafts[at] = row;
    } else {
      drafts.add(row);
    }
  }
}

class IdentityApi extends ScryfallClient {
  IdentityApi(this.card) : super(cache: EmptyCache());
  final CardPrint card;
  final queries = <String>[];
  Completer<void>? heldLookup;
  bool invalidLanguage = false;
  @override
  Future<ScryfallResult<List<CardPrint>>> searchPrints(
    String query, {
    int maxPages = 4,
  }) async {
    queries.add(query);
    await heldLookup?.future;
    return ScryfallResult([card]);
  }

  @override
  Future<ScryfallResult<CardPrint?>> exactPrint(
    String set,
    String number,
    String language,
  ) async => ScryfallResult(
    CardPrint({
      ...card.raw,
      'id': '${card.id}-$language',
      'set': set,
      'collector_number': number,
      'lang': language,
      if (invalidLanguage) 'oracle_id': '00000000-0000-0000-0000-000000000999',
    }),
  );
}

class TitleOcr extends FlowOcr {
  @override
  Future<OcrReading> read(Map<String, Object> request) async =>
      const OcrReading('Defile', [OcrLine('Defile', .05, .05)]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PrintedNameIndex names;
  setUpAll(() async => names = await PrintedNameIndex.load());
  test(
    'Official identity uses one Oracle query and keeps exact-footer path',
    () async {
      final identity = names.lookup('Defile')!;
      final card = CardPrint({
        ...fixture('a', 'm11').raw,
        'oracle_id': identity.oracleId,
        'name': 'Defile',
      });
      final api = IdentityApi(card);
      try {
        final result = await PrintResolver(api, printedNames: names).resolve(
          const OcrReading('Defile', [OcrLine('Defile', .05, .05)]),
          profile: ScanProfile.balanced,
        );
        expect(result.uniquePrintVerified, isTrue);
        expect(api.queries, ['oracleid:${identity.oracleId} lang:en']);
      } finally {
        api.close();
      }
    },
  );
  test(
    'Printed title and language source survive persistence/copy without claiming physical language',
    () {
      final printed = names.printedTitleFor(
        const OcrReading('Macular', [OcrLine('Macular', .04, .05)]),
        'Defile',
      );
      expect(printed, 'Macular');
      final original = ScanDraft(
        id: 'a',
        candidates: [fixture('a', 'm11')],
        date: DateTime.utc(2026),
        identity: [],
        selected: fixture('a', 'm11'),
        language: 'en',
        recognizedName: 'Defile',
        printedTitle: printed,
      );
      final copy = ScanDraft.fromRow(original.duplicate('b').toRow());
      expect(copy.printedTitle, 'Macular');
      expect(copy.language, 'en');
      expect(copy.languageSource, 'default_en');
      final row = original.toRow(),
          body =
              jsonDecode(original.toRow()['body'] as String)
                  as Map<String, dynamic>;
      body.remove('printed_title');
      body.remove('language_source');
      row['body'] = jsonEncode(body);
      expect(ScanDraft.fromRow(row).languageSource, 'legacy');
      expect(
        names.printedTitleFor(
          const OcrReading('Macular', [OcrLine('Macular', .04, .05)]),
          'Lightning Bolt',
        ),
        isNull,
      );
    },
  );
  test(
    'Transport metrics distinguish cache/network and stay local to the observing zone',
    () async {
      final store = ExperienceStore();
      final api = ScryfallClient(
        cache: store,
        client: MockClient(
          (_) async => http.Response(jsonEncode(fixture('a', 'm11').raw), 200),
        ),
      );
      final watch = Stopwatch()..start();
      final perf = ScanPerformance(
        startUs: 0,
        nowUs: () => watch.elapsedMicroseconds,
      );
      try {
        await perf.observe(() async {
          await api.exactPrint('m11', '149', 'en');
          await api.exactPrint('m11', '149', 'en');
        });
        final report = perf.snapshot();
        final counts = report['counts'] as Map;
        expect(counts['api_requests'], 1);
        expect(counts['api_memory_hits'], 1);
        expect((report['phases_ms'] as Map).containsKey('api_network'), isTrue);
        expect(ScanPerformance.current, isNull);
        expect(jsonEncode(report), isNot(contains('Lightning')));
      } finally {
        api.close();
      }
    },
  );
  test(
    'Incomplete native passes are explicit and large diagnostics retain recent rows',
    () async {
      final perf = ScanPerformance(startUs: 0, nowUs: () => 10000);
      for (final row in [
        {'event': 'native_ocr_start', 't_us': 100},
        {'event': 'native_ocr_start', 't_us': 200},
        {'event': 'native_ocr_done', 't_us': 400},
      ]) {
        perf.event(row);
      }
      expect((perf.snapshot()['phase_complete'] as Map)['native_ocr'], isFalse);
      final store = ExperienceStore();
      final journal = ScanDecisionJournal(store);
      for (var i = 0; i < 7; i++) {
        await journal.append(
          session: 'bounded',
          attempt: i,
          profile: 'balanced',
          outcome: 'not_found',
          performance: {'test_payload': List.filled(100000, 'x').join()},
        );
      }
      final report = jsonDecode(await journal.export()) as Map;
      final records = report['records'] as List;
      expect(records, isNotEmpty);
      expect(records.length, lessThan(7));
      expect((records.last as Map)['attempt'], 6);
      expect(
        store.cache[ScanDecisionJournal.key]!.body.length,
        lessThanOrEqualTo(480 * 1024),
      );
    },
  );
  testWidgets(
    'Identity appears while lookup is pending; saving/result frame/audio are separate',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final previous = CameraPlatform.instance, oldIO = IOOverrides.current;
      final camera = FlowCamera(),
          store = ExperienceStore()..heldSave = Completer<void>();
      final api = IdentityApi(
        CardPrint({
          ...fixture('a', 'm11').raw,
          'oracle_id': names.lookup('Defile')!.oracleId,
          'name': 'Defile',
        }),
      )..heldLookup = Completer<void>();
      final sound = Completer<void>();
      CameraPlatform.instance = camera;
      IOOverrides.global = PhotoOverrides();
      const channel = MethodChannel('br.com.henrique.mtg_vault/scan_feedback');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async {
            await sound.future;
            return null;
          });
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: ScannerScreen(
              store: store,
              api: api,
              quick: true,
              ocr: TitleOcr(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          await tester.tap(find.text('Capturar'));
          await Future<void>.delayed(const Duration(milliseconds: 30));
        });
        await tester.pump();
        expect(find.text('Defile'), findsOneWidget);
        expect(find.textContaining('buscando edição'), findsOneWidget);
        expect(store.drafts, isEmpty);
        expect(find.text('1×'), findsNothing);
        expect(find.byType(SnackBar), findsNothing);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 160)),
        );
        api.heldLookup!.complete();
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
        expect(find.text('Salvando…'), findsOneWidget);
        expect(store.drafts, isEmpty);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 160)),
        );
        store.heldSave!.complete();
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pumpAndSettle();
        expect(store.drafts, hasLength(1));
        expect(find.text('1×'), findsOneWidget);
        expect(sound.isCompleted, isFalse);
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Capturar'),
              )
              .onPressed,
          isNotNull,
        );
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        final report =
            jsonDecode(
                  (await tester.runAsync(
                    () => ScanDecisionJournal(store).export(),
                  ))!,
                )
                as Map;
        final row = (report['records'] as List).single as Map;
        final perf = row['performance'] as Map,
            points = perf['milestones_ms'] as Map;
        expect(points['first_result'], lessThan(points['saved'] as num));
        expect(points['first_result_frame'], lessThan(points['saved'] as num));
        expect(points.containsKey('saved_result_frame'), isTrue);
        expect(
          (points['saved'] as num) - (points['first_result'] as num),
          greaterThan(250),
        );
        const output = String.fromEnvironment('SCANNER_029_REPORT_DIR');
        if (output.isNotEmpty) {
          await tester.runAsync(
            () => File('$output/controlled_decisions.json').writeAsString(
              jsonEncode({
                'records': [
                  {'outcome': row['outcome'], 'performance': perf},
                ],
              }),
            ),
          );
        }
      } finally {
        if (!api.heldLookup!.isCompleted) api.heldLookup!.complete();
        if (!store.heldSave!.isCompleted) store.heldSave!.complete();
        if (!sound.isCompleted) sound.complete();
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        camera.errors.add(const CameraErrorEvent(0, 'done'));
        await tester.pump();
        await camera.frames.close();
        await camera.errors.close();
        CameraPlatform.instance = previous;
        IOOverrides.global = oldIO;
        api.close();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
        await tester.pump(const Duration(seconds: 3));
      }
    },
  );
  for (final fail in [false, true])
    testWidgets(
      'Quick language/finish edit is atomic and changes only last saved read; failure=$fail',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final previous = CameraPlatform.instance;
        final camera = FlowCamera();
        CameraPlatform.instance = camera;
        final store = ExperienceStore()
          ..drafts.addAll([draft('one'), draft('one').duplicate('two')]);
        final api = IdentityApi(store.drafts.last.selected!)
          ..invalidLanguage = fail;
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
          expect(find.text('EN*'), findsOneWidget);
          await tester.tap(find.byKey(const ValueKey('scanner-language')));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Português'));
          await tester.pumpAndSettle();
          expect(store.drafts.first.language, 'en');
          expect(store.drafts.last.language, fail ? 'en' : 'pt');
          expect(
            store.drafts.last.languageSource,
            fail ? 'default_en' : 'manual',
          );
          if (fail) {
            expect(find.textContaining('leitura foi mantida'), findsOneWidget);
          } else {
            await tester.tap(find.byKey(const ValueKey('scanner-finish')));
            await tester.pumpAndSettle();
            await tester.tap(find.text('Foil'));
            await tester.pumpAndSettle();
            expect(store.drafts.first.foil, isFalse);
            expect(store.drafts.last.foil, isTrue);
          }
          expect(find.byType(SnackBar), findsNothing);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox());
          await tester.pump();
          camera.errors.add(const CameraErrorEvent(0, 'done'));
          await tester.pump();
          await camera.frames.close();
          await camera.errors.close();
          CameraPlatform.instance = previous;
          api.close();
        }
      },
    );
}
