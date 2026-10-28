import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/recognition/ocr_service.dart';
import 'package:mtg_vault/recognition/memory_capture.dart';
import 'package:mtg_vault/recognition/printed_name_index.dart';
import 'package:mtg_vault/recognition/print_resolver.dart';
import 'package:mtg_vault/recognition/scan_profile.dart';
import 'package:mtg_vault/domain/card_print.dart';
import 'package:mtg_vault/data/local_catalog.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'printed_names_021_test.dart' show NamesApi;
import 'edition_library_test.dart' show MemoryCache;
import 'scanner_017_test.dart' show package, NoNetwork;

class ReferenceApi extends NamesApi {
  ReferenceApi(super.cards, {this.expired = false});
  final bool expired;
  @override
  Future<ScryfallResult<CardPrint?>> exactPrint(
    String set,
    String number,
    String lang,
  ) async {
    final found = cards.where(
      (c) =>
          c.setCode == set && c.collectorNumber == number && c.language == lang,
    );
    return ScryfallResult(found.isEmpty ? null : found.single, stale: expired);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PrintedNameIndex names;
  setUpAll(() async => names = await PrintedNameIndex.load());
  OcrReading title(List<String> lines) => OcrReading(lines.join('\n'), [
    for (var i = 0; i < lines.length; i++)
      OcrLine(lines[i], .03 + i * .06, .06),
  ]);
  test(
    'Japanese voicing, width and English capitalization retain identity',
    () {
      expect(printedNameKey('パ'), printedNameKey('ハ\u309a'));
      expect(printedNameKey('パ'), printedNameKey('ﾊﾟ'));
      expect(printedNameKey('パ'), isNot(printedNameKey('ハ')));
      expect(printedNameKey('が'), printedNameKey('か\u3099'));
      expect(printedNameKey('ＷＥＢＳＴＲＩＫＥ'), printedNameKey('webstrike'));
      expect(names.lookup('燃えがら蔦')?.englishName, 'Cindervines');
      expect(
        names.lookup('Defiled Crypt')?.englishName,
        'Defiled Crypt // Cadaver Lab',
      );
    },
  );
  test(
    'Complete multiline title and bounded OCR repair; no partial-title guess',
    () {
      expect(
        names.selectTitle(title(['WEBSTRIKE', 'ELITE'])),
        'Webstrike Elite',
      );
      expect(
        names.selectTitle(title(['WEDSTRIKE', 'ELITE'])),
        'Webstrike Elite',
      );
      expect(names.selectTitle(title(['WEBSTRIKE'])), isNull);
      expect(names.selectTitle(title(['も', '燃えがら蔦'])), 'Cindervines');
      final ambiguous = PrintedNameIndex.decode({
        'format': 1,
        'entries': [
          ['Abcdefghij', 'One', '00000000-0000-0000-0000-000000000001'],
          ['Abcdefghik', 'Two', '00000000-0000-0000-0000-000000000002'],
        ],
      });
      expect(ambiguous.selectTitle(title(['Abcdefghix'])), isNull);
    },
  );
  for (final mode in ['known', 'rotated', 'japanese', 'unknown', 'failure']) {
    test('Memory OCR bounded retries and release: $mode', () async {
      final calls = <Map>[];
      var released = false;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(MemoryImageBridge.channel, (
        call,
      ) async {
        if (call.method == 'prepare') {
          expect((call.arguments as Map).containsKey('selectName'), false);
          return {
            'handle': 7,
            'luma': Uint8List(96 * 136),
            'thumbnail': Uint8List(20),
            'width': 632,
            'height': 883,
          };
        }
        if (call.method == 'release') {
          released = true;
          return null;
        }
        final args = Map.from(call.arguments as Map);
        calls.add(args);
        if (mode == 'failure' && args['rotation'] == 90)
          throw PlatformException(code: 'test');
        final known =
            mode == 'known' ||
            mode == 'rotated' && args['rotation'] == 90 ||
            mode == 'japanese' && args['script'] == 'japanese';
        final text = known ? 'Webstrike Elite' : 'Unknown';
        return {
          'text': text,
          'lines': [
            {'text': text, 'top': .03, 'left': .06},
          ],
          'native_ms': 1.0,
        };
      });
      final ocr = OcrService();
      try {
        final reading = await ocr.read({
          'planes': <Object>[],
          'selectName': names.selectTitle,
          'enhanceFooter': false,
        });
        expect(
          reading.nameHint,
          ['known', 'rotated', 'japanese'].contains(mode)
              ? 'Webstrike Elite'
              : null,
        );
        expect(
          calls.length,
          mode == 'known'
              ? 1
              : mode == 'rotated'
              ? 5
              : mode == 'japanese'
              ? 3
              : 6,
        );
        expect(released, true);
        if (mode == 'japanese') expect(calls.last['script'], 'japanese');
      } finally {
        await ocr.close();
        messenger.setMockMethodCallHandler(MemoryImageBridge.channel, null);
      }
    });
  }
  const reportPath = String.fromEnvironment('OCR_REFERENCE_REPORT');
  test(
    'Requested identities retain singleton/basic/exact variant rules in EN',
    () async {
      final cards =
          (jsonDecode(
                    File('test/fixtures/prints_022.json').readAsStringSync(),
                  )['cards']
                  as List)
              .map((r) => CardPrint(Map<String, dynamic>.from(r as Map)))
              .toList();
      final catalog = LocalCatalog.decode(
        MemoryCache(),
        package({
          'version': 'reference-test',
          'descriptor': 'gray-art-title-512-v1',
          'created_utc': DateTime.now().toUtc().toIso8601String(),
          'cards': [for (final c in cards) c.raw],
          'references': [],
          'complete_oracles': cards.map((c) => c.oracleId).toSet().toList(),
        }),
        trustedCoverage: true,
      );
      final api = NoNetwork();
      try {
        final resolver = PrintResolver(api, printedNames: names);
        Future<Recognition> resolve(String title, [String footer = '']) =>
            resolver.resolve(
              OcrReading(
                '$title\n$footer',
                [
                  OcrLine(title, .03, .06),
                  if (footer.isNotEmpty) OcrLine(footer, .92, .06),
                ],
                nameHint: names.selectTitle(
                  OcrReading(title, [OcrLine(title, .03, .06)]),
                ),
              ),
              catalog: catalog,
              profile: ScanProfile.balanced,
            );
        final room = await resolve('Defiled Crypt');
        expect(room.uniquePrintVerified, true);
        expect(room.suggestedPrint?.collectorNumber, '91');
        final japanese = await resolve('燃えがら蔦');
        expect(japanese.suggestedPrint?.name, 'Cindervines');
        expect(japanese.suggestedPrint?.language, 'en');
        expect(japanese.standardAssumed, true);
        final basic = await resolve('Webstrike Elite');
        expect(basic.standardAssumed, true);
        expect(basic.suggestedPrint?.collectorNumber, '186');
        final variant = await resolve('Webstrike Elite', 'R 0345 DFT EN');
        expect(variant.exactEvidence, true);
        expect(variant.suggestedPrint?.collectorNumber, '345');
      } finally {
        api.close();
      }
    },
  );
  test('Actual S22 public-reference OCR resolves all six identities', () async {
    final reports = reportPath.isEmpty
        ? jsonDecode(
                File('test/fixtures/native_ocr_022.json').readAsStringSync(),
              )['reports']
              as List
        : File(reportPath)
              .readAsLinesSync()
              .where((l) => l.contains('OCR_REFERENCE '))
              .map((l) => jsonDecode(l.split('OCR_REFERENCE ').last))
              .toList();
    expect(reports.length, 15);
    final cards =
        (jsonDecode(
                  File('test/fixtures/prints_022.json').readAsStringSync(),
                )['cards']
                as List)
            .map((r) => CardPrint(Map<String, dynamic>.from(r as Map)))
            .toList();
    final catalog = LocalCatalog.decode(
      MemoryCache(),
      package({
        'version': 'reference-test',
        'descriptor': 'gray-art-title-512-v1',
        'created_utc': DateTime.now().toUtc().toIso8601String(),
        'cards': [for (final c in cards) c.raw],
        'references': [],
        'complete_oracles': cards.map((c) => c.oracleId).toSet().toList(),
      }),
      trustedCoverage: true,
    );
    final api = ReferenceApi(cards);
    try {
      for (final file in [
        'dsk91.jpg',
        'dft186.jpg',
        'dft345.jpg',
        'dft472.jpg',
        'dft544.jpg',
        'rna161ja.jpg',
      ]) {
        final results = <String?>[];
        for (final r in reports.where((r) => r['file'] == file)) {
          final lines = [
            for (final l in r['lines'] as List)
              OcrLine(
                l['text'] as String,
                (l['top'] as num).toDouble(),
                (l['left'] as num).toDouble(),
              ),
          ];
          final initial = OcrReading(r['text'] as String, lines);
          final reading = OcrReading(
            initial.text,
            lines,
            nameHint: names.selectTitle(initial),
          );
          final resolved = await PrintResolver(
            api,
            printedNames: names,
          ).resolve(reading, catalog: catalog, profile: ScanProfile.balanced);
          results.add(resolved.suggestedPrint?.name);
        }
        expect(
          results,
          contains(reports.firstWhere((r) => r['file'] == file)['expected']),
          reason: '$file: $results',
        );
      }
      // One glyph alone is insufficient: stale, wrong or absent footer proof is rejected.
      final jp = OcrReading('燃えがら薫', [const OcrLine('燃えがら薫', .05, .08)]);
      expect(names.selectTitle(jp), isNull);
      final noFooter = await PrintResolver(
        api,
        printedNames: names,
      ).resolve(jp, profile: ScanProfile.balanced);
      expect(noFooter.suggestedPrint, isNull);
      final staleApi = ReferenceApi(cards, expired: true);
      final withFooter = OcrReading('燃えがら薫\n161/259 R RNA JP', [
        ...jp.lines,
        const OcrLine('161/259 R RNA JP', .94, .06),
      ]);
      final stale = await PrintResolver(
        staleApi,
        printedNames: names,
      ).resolve(withFooter, profile: ScanProfile.balanced);
      expect(stale.suggestedPrint, isNull);
      staleApi.close();
    } finally {
      api.close();
    }
  });
}
