import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/domain/card_print.dart';
import 'package:mtg_vault/domain/scan_draft.dart';
import 'package:mtg_vault/data/local_catalog.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/recognition/printed_name_index.dart';
import 'package:mtg_vault/recognition/print_resolver.dart';
import 'package:mtg_vault/recognition/scan_profile.dart';
import 'recognition_test.dart' show FakeApi, reading;
import 'edition_library_test.dart' show MemoryCache;
import 'scanner_017_test.dart' show package;

class NamesApi extends FakeApi {
  NamesApi(this.cards, {this.stale = false});
  final List<CardPrint> cards;
  final bool stale;
  final queries = <String>[];
  @override
  Future<ScryfallResult<List<CardPrint>>> searchPrints(
    String query, {
    int maxPages = 4,
  }) async {
    queries.add(query);
    return ScryfallResult(
      query.startsWith('oracleid:') ? cards : <CardPrint>[],
      stale: stale,
    );
  }

  @override
  Future<ScryfallResult<CardPrint?>> exactPrint(
    String set,
    String number,
    String lang,
  ) async => const ScryfallResult(null);
  @override
  Future<ScryfallResult<CardPrint?>> fuzzyName(String name) async =>
      const ScryfallResult(null);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PrintedNameIndex names;
  late List<CardPrint> official;
  setUpAll(() async {
    names = await PrintedNameIndex.load();
    official =
        (jsonDecode(
                  File(
                    'test/fixtures/printed_names_021.json',
                  ).readAsStringSync(),
                )['cards']
                as List)
            .map((c) => CardPrint(Map<String, dynamic>.from(c as Map)))
            .toList();
  });
  for (final entry in {
    'Acólito de Aclazotz': 'Acolyte of Aclazotz',
    'Lutador Malamet': 'Malamet Brawler',
  }.entries) {
    for (final profile in ScanProfile.values) {
      test(
        '${profile.name}: ${entry.key} resolves sole EN printing despite unread footer',
        () async {
          final card = official.singleWhere((c) => c.name == entry.value);
          final api = NamesApi([card]);
          final result = await PrintResolver(api, printedNames: names).resolve(
            reading('C 1 SANGUE PT C 999 LCI PT', name: entry.key),
            profile: profile,
          );
          expect(result.uniquePrintVerified, true);
          expect(result.suggestedPrint?.id, card.id);
          expect(result.suggestedPrint?.language, 'en');
          expect(api.queries, ['oracleid:${card.oracleId} lang:en']);
          final draft = ScanDraft(
            id: 'test',
            candidates: [card],
            selected: result.suggestedPrint,
            date: DateTime.now(),
            identity: [card.oracleId],
            language: 'en',
          );
          expect(draft.pendingReasons, isEmpty);
          expect(draft.toCollection().language, 'en');
          api.close();
        },
      );
    }
  }
  test(
    'Alias does not assert uniqueness over multiple English printings',
    () async {
      final card = official.first;
      final variant = CardPrint({
        ...card.raw,
        'id': 'variant',
        'full_art': true,
      });
      final title = card.name == 'Acolyte of Aclazotz'
          ? 'Acólito de Aclazotz'
          : 'Lutador Malamet';
      final api = NamesApi([variant, card]);
      final normal = await PrintResolver(
        api,
        printedNames: names,
      ).resolve(reading('', name: title), profile: ScanProfile.balanced);
      expect(normal.uniquePrintVerified, false);
      expect(normal.standardAssumed, true);
      expect(normal.suggestedPrint?.id, card.id);
      final strict = await PrintResolver(
        api,
        printedNames: names,
      ).resolve(reading('', name: title), profile: ScanProfile.rigorous);
      expect(strict.suggestedPrint, isNull);
      api.close();
    },
  );
  test('Alias uses trusted complete local identity without network', () async {
    final card = official.singleWhere((c) => c.name == 'Acolyte of Aclazotz');
    final catalog = LocalCatalog.decode(
      MemoryCache(),
      package({
        'version': 'test',
        'descriptor': 'gray-art-title-512-v1',
        'created_utc': DateTime.now().toUtc().toIso8601String(),
        'cards': [card.raw],
        'references': [],
        'complete_oracles': [card.oracleId],
      }),
      trustedCoverage: true,
    );
    final api = NamesApi([]);
    final result = await PrintResolver(api, printedNames: names).resolve(
      reading('', name: 'Acolito de Aclazotz'),
      profile: ScanProfile.balanced,
      catalog: catalog,
    );
    expect(result.uniquePrintVerified, true);
    expect(api.queries, isEmpty);
    api.close();
  });
  test(
    'Stale, foreign or inconsistent identity cannot become an English singleton',
    () async {
      final card = official.singleWhere((c) => c.name == 'Acolyte of Aclazotz');
      for (final kind in ['stale', 'foreign', 'wrong']) {
        final api = NamesApi([
          kind == 'foreign'
              ? CardPrint({...card.raw, 'lang': 'pt'})
              : kind == 'wrong'
              ? CardPrint({
                  ...card.raw,
                  'oracle_id': '00000000-0000-0000-0000-000000000001',
                })
              : card,
        ], stale: kind == 'stale');
        final r = await PrintResolver(api, printedNames: names).resolve(
          reading('', name: 'Acólito de Aclazotz'),
          profile: ScanProfile.balanced,
        );
        expect(r.uniquePrintVerified, false);
        expect(r.suggestedPrint, isNull);
        api.close();
      }
    },
  );
  test(
    'Accents and a single spurious leading digit work; collisions do not',
    () {
      expect(
        names.lookup('Acolito de Aclazotz')?.englishName,
        'Acolyte of Aclazotz',
      );
      expect(
        names.lookup('9Introdução à Aniquilação')?.englishName,
        'Introduction to Annihilation',
      );
      expect(names.lookup('Invented Portuguese title'), isNull);
      expect(
        names.titlesFor(['324d2aa8-6dea-4b0d-898d-1e52ed187565']),
        contains('Acólito de Aclazotz'),
      );
      expect(
        names.titlesFor(['00000000-0000-0000-0000-000000000000']),
        isEmpty,
      );
      final collision = PrintedNameIndex.decode({
        'format': 1,
        'entries': [
          ['Mesmo Nome', 'A', '00000000-0000-0000-0000-000000000001'],
          ['Mesmo Nome', 'B', '00000000-0000-0000-0000-000000000002'],
        ],
      });
      expect(collision.lookup('Mesmo Nome'), isNull);
    },
  );
  test(
    'Cancellation after identity request cannot return a suggestion',
    () async {
      final api = NamesApi(official);
      var checks = 0;
      await expectLater(
        PrintResolver(api, printedNames: names).resolve(
          reading('', name: 'Acólito de Aclazotz'),
          profile: ScanProfile.balanced,
          stillCurrent: () => ++checks == 1,
        ),
        throwsA(isA<ResolutionSuperseded>()),
      );
      api.close();
    },
  );
}
