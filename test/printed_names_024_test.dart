import 'dart:io';
import 'package:flutter/material.dart';
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/features/scanner/scanner_screen.dart';
import 'quick_scanner_flow_test.dart'
    show FlowCamera, FlowStore, FlowApi, FlowOcr, PhotoOverrides;
import 'package:mtg_vault/recognition/printed_name_index.dart';
import 'package:mtg_vault/recognition/ocr_service.dart';
import 'package:mtg_vault/recognition/evidence.dart';
import 'package:mtg_vault/recognition/print_resolver.dart';
import 'package:mtg_vault/recognition/scan_profile.dart';
import 'package:mtg_vault/domain/card_print.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'printed_names_021_test.dart' show NamesApi;
import 'recognition_test.dart' show fixture;

class LanguageApi extends NamesApi {
  LanguageApi(super.cards);
  @override
  Future<ScryfallResult<List<CardPrint>>> searchPrints(
    String query, {
    int maxPages = 4,
  }) async {
    queries.add(query);
    return ScryfallResult(
      query.startsWith('oracleid:') || query == '"Lightning Bolt" lang:en'
          ? cards
          : [],
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PrintedNameIndex names;
  setUpAll(() async {
    final watch = Stopwatch()..start();
    names = await PrintedNameIndex.load();
    print(
      'NAME_INDEX_024 aliases=${names.aliasCount} cold_linux_ms=${watch.elapsedMilliseconds}; not phone timing',
    );
  });
  const boltOracle = '4457ed35-7c10-48c8-9776-456485fdf070';
  const titles = [
    'Lightning Bolt',
    'Raio',
    'Foudre',
    'Blitzschlag',
    'Fulmine',
    'Relámpago',
    '稲妻',
    '벼락',
    'Удар Молнии',
    '闪电击',
    '閃電擊',
  ];
  for (final title in titles) {
    test(
      'Known printed name becomes EN before edition lookup: $title',
      () async {
        for (final top in [.05, .3]) {
          final input = OcrReading(title, [OcrLine(title, top, .05)]);
          final normalized = names.englishReading(input);
          expect(
            normalized.nameHint,
            title == 'Lightning Bolt' ? null : 'Lightning Bolt',
          );
          expect(normalized.text, title);
          expect(
            CardEvidence.fromReading(normalized, assumeEnglish: true).name,
            'Lightning Bolt',
          );
          if (title != 'Lightning Bolt')
            expect(names.lookup(title)?.oracleId, boltOracle);
        }
        final card = CardPrint({
          ...fixture('bolt', 'm11').raw,
          'oracle_id': boltOracle,
        });
        final api = LanguageApi([card]);
        try {
          final result = await PrintResolver(api, printedNames: names).resolve(
            OcrReading(title, [OcrLine(title, .05, .05)]),
            profile: ScanProfile.balanced,
          );
          expect(result.suggestedPrint?.name, 'Lightning Bolt');
          expect(result.suggestedPrint?.language, 'en');
          expect(result.uniquePrintVerified, true);
        } finally {
          api.close();
        }
      },
    );
  }
  test('Multiline Portuguese full title outranks a real short prefix card', () {
    final reading = OcrReading('Raio\nde Fogo', const [
      OcrLine('Raio', .05, .05),
      OcrLine('de Fogo', .11, .05),
    ]);
    expect(names.selectTitle(reading), 'Firebolt');
    expect(names.englishReading(reading).nameHint, 'Firebolt');
  });
  test(
    'Portuguese and Spanish accents disambiguate different official cards',
    () {
      expect(names.lookup('Relâmpago')?.englishName, 'Thunderbolt');
      expect(names.lookup('Relámpago')?.englishName, 'Lightning Bolt');
      expect(names.lookup('Relampago'), isNull);
    },
  );
  test(
    'Known EN identity survives unavailable edition and keeps ambiguity safe',
    () async {
      final input = OcrReading('Raio', [const OcrLine('Raio', .3, .05)]);
      final normalized = names.englishReading(input);
      final api = NamesApi([]);
      try {
        final result = await PrintResolver(
          api,
          printedNames: names,
        ).resolve(normalized, profile: ScanProfile.balanced);
        expect(normalized.nameHint, 'Lightning Bolt');
        expect(result.suggestedPrint, isNull);
        expect(result.uniquePrintVerified, false);
        expect(api.queries.every((q) => !q.contains('Raio')), true);
      } finally {
        api.close();
      }
      final collision = PrintedNameIndex.decode({
        'format': 2,
        'identities': [
          ['One', '00000000-0000-0000-0000-000000000001'],
          ['Two', '00000000-0000-0000-0000-000000000002'],
        ],
        'entries': [
          ['Nome igual', 0],
          ['Nome igual', 1],
        ],
      });
      expect(collision.lookup('Nome igual'), isNull);
      expect(
        collision
            .englishReading(
              const OcrReading('Nome igual', [OcrLine('Nome igual', .05, .05)]),
            )
            .nameHint,
        isNull,
      );
      expect(
        names
            .englishReading(
              const OcrReading('Invented title xyz', [
                OcrLine('Invented title xyz', .05, .05),
              ]),
            )
            .nameHint,
        isNull,
      );
    },
  );
  test('Single ideographic title normalizes to EN; cache is reused', () async {
    expect(
      names.selectTitle(const OcrReading('島', [OcrLine('島', .05, .05)])),
      'Island',
    );
    expect(identical(names, await PrintedNameIndex.load()), true);
  });
  testWidgets(
    'Scanner persists Portuguese OCR title with EN identity and language',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final oldCamera = CameraPlatform.instance, oldIO = IOOverrides.current;
      final camera = FlowCamera(),
          store = FlowStore(),
          api = FlowApi(),
          ocr = FlowOcr()..name = 'Raio';
      CameraPlatform.instance = camera;
      IOOverrides.global = PhotoOverrides();
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: ScannerScreen(store: store, api: api, quick: true, ocr: ocr),
          ),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Capturar'));
        await tester.runAsync(() async {
          await tester.tap(find.text('Capturar'));
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await tester.pumpAndSettle();
        expect(store.drafts, hasLength(1));
        expect(store.drafts.single.recognizedName, 'Lightning Bolt');
        expect(store.drafts.single.selected?.name, 'Lightning Bolt');
        expect(store.drafts.single.language, 'en');
        expect(store.drafts.single.selected?.language, 'en');
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        camera.errors.add(const CameraErrorEvent(0, 'done'));
        await tester.pump();
        await camera.frames.close();
        await camera.errors.close();
        CameraPlatform.instance = oldCamera;
        IOOverrides.global = oldIO;
        api.close();
      }
    },
  );
}
