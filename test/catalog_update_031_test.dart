import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/data/local_catalog.dart';
import 'package:mtg_vault/recognition/printed_name_index.dart';
import 'edition_library_test.dart' show MemoryCache;
import 'scanner_017_test.dart' show package, starter;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Trek English supplement matches the dated official snapshot without claiming complete histories',
    () async {
      final info = jsonDecode(
        File('assets/catalogs/catalog_031_info.json').readAsStringSync(),
      );
      final body = jsonDecode(
        jsonDecode(
          File('assets/catalogs/star_trek_031.json').readAsStringSync(),
        )['payload'],
      );
      final cards = body['cards'] as List;
      expect(cards.length, info['english_prints_bundled']);
      expect(cards.map((c) => c['id']).toSet().length, cards.length);
      expect(cards.every((c) => c['lang'] == 'en'), isTrue);
      expect(body['complete_oracles'], isEmpty);
      for (final set in (info['sets'] as List).where(
        (s) => (info['selected_sets'] as List).contains(s['code']),
      )) {
        expect(
          cards.where((c) => c['set'] == set['code']).length,
          set['languages']['en'],
        );
        expect(set['downloaded_unique_ids'], set['query_total']);
        // Set metadata counts collector-number printings; the lang:any query
        // contains separate IDs for every available translation.
        expect(set['query_total'], greaterThanOrEqualTo(set['metadata_count']));
      }
      final names = await PrintedNameIndex.load();
      final index = jsonDecode(
        File('assets/catalogs/printed_names_031.json').readAsStringSync(),
      );
      final ids = index['identities'] as List;
      final byTitle = <String, Set<String>>{};
      for (final row in index['entries'] as List) {
        (byTitle[printedNameKey(row[0] as String)] ??= {}).add(
          ids[row[1]][1] as String,
        );
      }
      for (final card in cards) {
        final title = card['name'] as String;
        final candidates = byTitle[printedNameKey(title)]!;
        expect(candidates, contains(card['oracle_id']), reason: title);
        // Existing reverse-print names such as Plains // Plains legitimately
        // collide with Plains. The update must keep those names ambiguous.
        final match = names.lookup(title);
        if (candidates.length == 1) {
          expect(match?.oracleId, card['oracle_id'], reason: title);
        } else {
          expect(match, isNull, reason: title);
        }
      }
    },
  );
  for (final corrupt in [false, true])
    test(
      'Bundled Trek survives ${corrupt ? 'corrupt' : 'older'} installed catalog without rewriting it',
      () async {
        final dir = await Directory.systemTemp.createTemp('catalog031_');
        try {
          final old = starter();
          old['created_utc'] = '2026-10-15T00:00:00Z';
          final extra = Map<String, dynamic>.from((old['cards'] as List).first);
          extra['id'] = '11111111-1111-4111-8111-111111111111';
          (old['cards'] as List).add(extra);
          final file = File('${dir.path}/active.json');
          final bytes = corrupt ? utf8.encode('broken snapshot') : package(old);
          await file.writeAsBytes(bytes);
          final catalog = LocalCatalog(MemoryCache(), folder: dir);
          await catalog.load();
          expect(
            catalog.cards.values.where((c) => c.setCode == 'trk').length,
            576,
          );
          expect(
            catalog.cards.values.where((c) => c.setCode == 'trc').length,
            556,
          );
          expect(
            catalog.cards.values.where((c) => c.setCode == 'sds').length,
            30,
          );
          expect(catalog.cards.containsKey(extra['id']), !corrupt);
          expect(await file.readAsBytes(), bytes);
          expect(
            catalog.hasVerifiedCompleteOracle(extra['oracle_id']),
            isFalse,
          );
        } finally {
          await dir.delete(recursive: true);
        }
      },
    );
  test(
    'A set adding a print invalidates an older uniqueness proof only for that Oracle',
    () {
      final old = starter(),
          raw = Map<String, dynamic>.from((old['cards'] as List).first);
      final oracle = raw['oracle_id'] as String, name = raw['name'] as String;
      final previous = LocalCatalog.decode(
        MemoryCache(),
        package(old),
        trustedCoverage: true,
      );
      expect(previous.hasVerifiedCompleteOracle(oracle), isTrue);
      raw['id'] = '22222222-2222-4222-8222-222222222222';
      final partial = {
        'version': 'new set',
        'created_utc': DateTime.now().toUtc().toIso8601String(),
        'cards': [raw],
        'complete_oracles': [],
        'aliases': {
          oracle: [name],
        },
        'references': [],
        'descriptor': 'gray-art-title-512-v1',
      };
      final supplement = LocalCatalog.decode(
        MemoryCache(),
        package(partial),
        trustedCoverage: true,
      );
      final merged = LocalCatalog(MemoryCache())
        ..activatePackages([previous, supplement]);
      expect(merged.cards.containsKey(raw['id']), isTrue);
      expect(merged.hasVerifiedCompleteOracle(oracle), isFalse);
      expect(merged.identity(name), isEmpty);
      final untouched = (old['complete_oracles'] as List).firstWhere(
        (id) => id != oracle,
      );
      expect(merged.hasVerifiedCompleteOracle(untouched), isTrue);
    },
  );
}
