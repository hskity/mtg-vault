import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/data/local_catalog.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/domain/card_print.dart';
import 'package:mtg_vault/recognition/frame_quality.dart';
import 'package:mtg_vault/recognition/quick_scan_gate.dart';
import 'package:mtg_vault/recognition/ocr_service.dart';
import 'package:mtg_vault/recognition/memory_capture.dart';
import 'package:mtg_vault/recognition/print_resolver.dart';
import 'package:mtg_vault/recognition/scan_profile.dart';
import 'edition_library_test.dart' show MemoryCache;
import 'recognition_test.dart' show reading;

FrameSample structure(int kind, {int shift = 0, int light = 0}) => FrameSample(
  Uint8List.fromList([
    for (var y = 0; y < 136; y++)
      for (var x = 0; x < 96; x++)
        (128 +
                light +
                ((kind == 0 ? (x + shift) % 4 < 2 : (y + shift) % 4 < 2)
                    ? 40
                    : -40))
            .clamp(0, 255),
  ]),
  96,
  136,
);
Uint8List package(Map<String, dynamic> data) {
  final payload = jsonEncode(data);
  return Uint8List.fromList(
    utf8.encode(
      jsonEncode({
        'format': 1,
        'sha256': sha256.convert(utf8.encode(payload)).toString(),
        'payload': payload,
      }),
    ),
  );
}

Map<String, dynamic> starter() =>
    jsonDecode(
            jsonDecode(
                  File('assets/catalogs/starter_017.json').readAsStringSync(),
                )['payload']
                as String,
          )
          as Map<String, dynamic>
      ..['created_utc'] = DateTime.now().toUtc().toIso8601String();

class NoNetwork extends ScryfallClient {
  NoNetwork() : super(cache: MemoryCache());
  @override
  Future<ScryfallResult<List<CardPrint>>> searchPrints(
    String query, {
    int maxPages = 4,
  }) => throw StateError('No network allowed');
  @override
  Future<ScryfallResult<CardPrint?>> exactPrint(String a, String b, String c) =>
      throw StateError('No network allowed');
}

class CatalogApi extends ScryfallClient {
  CatalogApi(this.cards, {this.stale = false}) : super(cache: MemoryCache());
  final List<CardPrint> cards;
  final bool stale;
  @override
  Future<ScryfallResult<CardPrint?>> fuzzyName(String name) async =>
      ScryfallResult(null);
  @override
  Future<ScryfallResult<List<CardPrint>>> searchPrints(
    String query, {
    int maxPages = 4,
  }) async => ScryfallResult(
    cards.where((c) => query.contains(c.oracleId)).toList(),
    stale: stale,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Same block averages and brightness still reveal a changed card within500ms',
    () {
      final a = structure(0), b = structure(1);
      expect(a.handheldDifference(b), 0);
      expect(a.structuralDifference(b), greaterThan(18));
      final gate = QuickScanGate()
        ..accept(['print:a', 'oracle:a'], a)
        ..probed(Duration.zero);
      gate.observe(b, const Duration(milliseconds: 100));
      gate.observe(b, const Duration(milliseconds: 300));
      expect(gate.changedCard, true);
      expect(gate.shouldRead(b, const Duration(milliseconds: 300)), true);
      expect(gate.canAccept(['print:b', 'oracle:b']), true);
      gate.accept(['print:b', 'oracle:b'], b);
      expect(gate.canAccept(['print:b', 'oracle:b']), false);
    },
  );
  test(
    'Lighting and small translation do not change structure or duplicate same printing',
    () {
      final a = structure(0), b = structure(0, shift: 2, light: 24);
      expect(a.structuralDifference(b), lessThan(.1));
      final gate = QuickScanGate()..accept(['print:a'], a);
      for (var ms = 0; ms < 1200; ms += 100) {
        gate.observe(b, Duration(milliseconds: ms));
        expect(gate.canAccept(['print:a']), false);
      }
    },
  );
  test(
    'Package integrity, unknown references and incomplete coverage are rejected',
    () {
      final bytes = File('assets/catalogs/starter_017.json').readAsBytesSync();
      final decoded = LocalCatalog.decode(
        MemoryCache(),
        bytes,
        trustedCoverage: true,
      );
      expect(decoded.identityCount, 20);
      expect(decoded.cards.length, 59);
      expect(decoded.referenceCount, 70);
      final outer = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      outer['payload'] += ' ';
      expect(
        () => LocalCatalog.decode(
          MemoryCache(),
          Uint8List.fromList(utf8.encode(jsonEncode(outer))),
        ),
        throwsFormatException,
      );
      final data = starter();
      (data['references'] as List).first['id'] = 'missing';
      expect(
        () => LocalCatalog.decode(MemoryCache(), package(data)),
        throwsFormatException,
      );
      final other = starter();
      other['complete_oracles'] = ['unknown'];
      expect(
        () => LocalCatalog.decode(MemoryCache(), package(other)),
        throwsFormatException,
      );
    },
  );
  test(
    'Fresh bundled complete identities resolve unique/basic prints fully offline and preserve variants',
    () async {
      final c = LocalCatalog.decode(
        MemoryCache(),
        package(starter()),
        trustedCoverage: true,
      );
      final api = NoNetwork();
      for (final name in [
        'Attercop',
        'Down in the Valley',
        'Roll-Roll-Roll-Roll',
        'The Master of Lake-town',
        'Bilbo, Thief in the Night',
      ]) {
        final r = await PrintResolver(api).resolve(
          reading('C 999 HOB EN C 998 HOB EN', name: name),
          profile: ScanProfile.balanced,
          catalog: c,
        );
        expect(r.suggestedPrint, isNotNull, reason: name);
        if (name.startsWith('Bilbo')) {
          expect(r.suggestedPrint!.collectorNumber, '33');
          expect(r.candidates, hasLength(3));
        }
      }
      expect(c.identity('Bolha Consumidora'), isNotEmpty);
      expect(c.identity('Outside catalog'), isEmpty);
      api.close();
    },
  );
  test(
    'An imported claim alone and expired bundled data cannot establish uniqueness offline',
    () {
      final data = starter();
      final c = LocalCatalog.decode(MemoryCache(), package(data));
      expect(c.identity('Attercop'), isEmpty);
      data['created_utc'] = '2020-01-01T00:00:00Z';
      final old = LocalCatalog.decode(
        MemoryCache(),
        package(data),
        trustedCoverage: true,
      );
      expect(old.verified, false);
      expect(old.identity('Attercop'), isEmpty);
    },
  );
  test('Unknown flat input is not a forced nearest visual match', () {
    final c = LocalCatalog.decode(
      MemoryCache(),
      File('assets/catalogs/starter_017.json').readAsBytesSync(),
      trustedCoverage: true,
    );
    final m = c.match(
      FrameSample(Uint8List.fromList(List.filled(96 * 136, 128)), 96, 136),
    );
    expect(m.accepted, false);
    expect(m.cards, isEmpty);
  });
  for (final mode in [
    'success',
    'cancel',
    'stale',
    'incomplete',
    'corrupt',
    'metadata',
    'alias',
  ]) {
    test(
      'Atomic import preserves prior package and collection-independent files: $mode',
      () async {
        final dir = await Directory.systemTemp.createTemp('mtg_catalog_');
        final cache = MemoryCache();
        final initial = starter();
        final bytes = package(initial);
        final catalog = LocalCatalog.decode(
          cache,
          bytes,
          trustedCoverage: true,
          folder: dir,
        );
        final active = File('${dir.path}/active.json');
        await active.writeAsBytes(bytes);
        final collection = File('${dir.path}/collection_sentinel');
        await collection.writeAsString('preserve');
        final raw = starter();
        raw['version'] = 'updated';
        if (mode == 'metadata')
          (raw['cards'] as List).first['name'] = 'Invented identity';
        if (mode == 'alias')
          (raw['aliases'] as Map)[catalog.cards.values.first.oracleId] = [
            'Invented alias',
          ];
        final update = package(raw);
        final api = CatalogApi(
          mode == 'incomplete' ? [] : catalog.cards.values.toList(),
          stale: mode == 'stale',
        );
        try {
          if (mode == 'success') {
            await catalog.importPackage(update, api: api, current: () => true);
            expect(catalog.version, 'updated');
            final reloaded = LocalCatalog(cache, folder: dir);
            await reloaded.load();
            expect(reloaded.verified, true);
            expect(reloaded.packageCount, 3);
            expect(reloaded.cards.keys, containsAll(catalog.cards.keys));
            final persisted = jsonDecode(
              await File('${dir.path}/active.json').readAsString(),
            );
            expect(jsonDecode(persisted['payload'])['version'], 'updated');
          } else {
            await expectLater(
              catalog.importPackage(
                mode == 'corrupt' ? Uint8List.fromList([1]) : update,
                api: api,
                current: () => mode != 'cancel',
              ),
              throwsA(anything),
            );
            expect(catalog.version, initial['version']);
            expect(await active.readAsBytes(), bytes);
          }
          expect(await collection.readAsString(), 'preserve');
          expect(
            dir.listSync().where((f) => f.path.contains('staging-')),
            isEmpty,
          );
        } finally {
          api.close();
          await dir.delete(recursive: true);
        }
      },
    );
  }
  for (final mode in ['unique', 'multiple', 'wrong-title', 'failed']) {
    test(
      'Memory OCR is directed, serialized and always releases native image: $mode',
      () async {
        final calls = <String>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(MemoryImageBridge.channel, (call) async {
              calls.add(
                call.method == 'recognize'
                    ? 'recognize:${(call.arguments as Map)['region']}'
                    : call.method,
              );
              if (call.method == 'prepare')
                return {
                  'handle': 1,
                  'width': 632,
                  'height': 883,
                  'luma': Uint8List(96 * 136),
                  'thumbnail': Uint8List.fromList([1, 2]),
                };
              if (call.method == 'release') return null;
              final region = (call.arguments as Map)['region'];
              if (mode == 'failed')
                throw PlatformException(code: 'native_failure');
              return {
                'text': region == 'footer'
                    ? 'C 149 M11 EN'
                    : mode == 'wrong-title' && region == 'title'
                    ? 'Wrong'
                    : 'Lightning Bolt',
                'lines': [
                  {
                    'text': region == 'footer'
                        ? 'C 149 M11 EN'
                        : mode == 'wrong-title' && region == 'title'
                        ? 'Wrong'
                        : 'Lightning Bolt',
                    'top': region == 'footer' ? .92 : .05,
                    'left': .05,
                  },
                ],
              };
            });
        final service = OcrService();
        try {
          final request = <String, Object>{
            'planes': [],
            'enhanceFooter': true,
            'onPrepared': (FrameSample q, Uint8List t) async => MemoryReadPlan(
              titleNames: ['Lightning Bolt'],
              singleVerifiedPrint: mode == 'unique',
            ),
          };
          if (mode == 'failed')
            await expectLater(
              service.read(request),
              throwsA(isA<PlatformException>()),
            );
          else {
            final result = await service.read(request);
            expect(result.lines.first.text, contains('Lightning'));
            expect(calls.contains('recognize:footer'), mode != 'unique');
            expect(calls.contains('recognize:full'), mode == 'wrong-title');
          }
          expect(calls.last, 'release');
        } finally {
          await service.close();
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(MemoryImageBridge.channel, null);
        }
      },
    );
  }
}
