import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mtg_vault/core/app_theme.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/domain/deck.dart';
import 'package:mtg_vault/domain/deck_categorizer.dart';
import 'package:mtg_vault/domain/deck_external_sync.dart';
import 'package:mtg_vault/domain/deck_url_importer.dart';
import 'package:mtg_vault/features/decks/deck_picker.dart';
import 'package:mtg_vault/features/decks/decks_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Map<String, dynamic> _cardJson({
  required String id,
  required String oracleId,
  required String name,
  required String setCode,
  required String collectorNumber,
  required String typeLine,
  String oracleText = '',
  String manaCost = '{1}',
  double cmc = 1.0,
  List<String> colors = const [],
  List<String> colorIdentity = const [],
}) => {
  'id': id,
  'oracle_id': oracleId,
  'name': name,
  'set': setCode,
  'set_name': setCode.toUpperCase(),
  'collector_number': collectorNumber,
  'lang': 'en',
  'type_line': typeLine,
  'oracle_text': oracleText,
  'mana_cost': manaCost,
  'cmc': cmc,
  'colors': colors,
  'color_identity': colorIdentity,
  'games': const ['paper'],
  'finishes': const ['nonfoil', 'foil'],
};

http.Response _jsonResponse(Object payload, [int statusCode = 200]) =>
    http.Response.bytes(
      utf8.encode(jsonEncode(payload)),
      statusCode,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

ScryfallClient _buildMockScryfall(
  CollectionStore store,
  List<Map<String, dynamic>> cards,
) {
  return ScryfallClient(
    cache: store,
    client: MockClient((request) async {
      final path = request.url.path;
      if (path.startsWith('/cards/') &&
          path != '/cards/search' &&
          path != '/cards/named') {
        final id = path.split('/').last.toLowerCase();
        for (final c in cards) {
          if ((c['id'] as String).toLowerCase() == id) {
            return _jsonResponse(c);
          }
        }
        return _jsonResponse({}, 404);
      }
      if (path == '/cards/search') {
        final q = (request.url.queryParameters['q'] ?? '').toLowerCase();
        final matches = cards.where((c) {
          final name = (c['name'] as String).toLowerCase();
          final set = (c['set'] as String).toLowerCase();
          if (!q.contains(name)) return false;
          final setMatch = RegExp(r'set:([a-z0-9]+)').firstMatch(q);
          if (setMatch != null && set != setMatch.group(1)) return false;
          return true;
        }).toList();
        return _jsonResponse({'data': matches, 'has_more': false});
      }
      if (path == '/cards/named') {
        final fuzzy = (request.url.queryParameters['fuzzy'] ?? '').toLowerCase();
        for (final c in cards) {
          if ((c['name'] as String).toLowerCase() == fuzzy) {
            return _jsonResponse(c);
          }
        }
      }
      return _jsonResponse({}, 404);
    }),
  );
}

Future<void> _settleAsync(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 60; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump(const Duration(milliseconds: 50));
    if (find.byType(LinearProgressIndicator).evaluate().isEmpty &&
        find.byType(CircularProgressIndicator).evaluate().isEmpty) {
      break;
    }
  }
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await tester.pumpAndSettle();
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  final atraxa = _cardJson(
    id: '11111111-1111-1111-1111-111111111111',
    oracleId: 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
    name: "Atraxa, Praetors' Voice",
    setCode: 'cmm',
    collectorNumber: '1',
    typeLine: 'Legendary Creature — Phyrexian Angel Horror',
    oracleText: 'Flying, vigilance, deathtouch, lifelink',
    manaCost: '{G}{W}{U}{B}',
    cmc: 4,
    colors: const ['G', 'W', 'U', 'B'],
    colorIdentity: const ['G', 'W', 'U', 'B'],
  );
  final solRing = _cardJson(
    id: '22222222-2222-2222-2222-222222222222',
    oracleId: 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
    name: 'Sol Ring',
    setCode: 'cmm',
    collectorNumber: '410',
    typeLine: 'Artifact',
    oracleText: '{T}: Add {C}{C}.',
    manaCost: '{1}',
    cmc: 1,
  );
  final bolt = _cardJson(
    id: '33333333-3333-3333-3333-333333333333',
    oracleId: 'cccccccc-cccc-cccc-cccc-cccccccccccc',
    name: 'Lightning Bolt',
    setCode: 'm11',
    collectorNumber: '149',
    typeLine: 'Instant',
    oracleText: 'Lightning Bolt deals 3 damage to any target.',
    manaCost: '{R}',
    cmc: 1,
    colors: const ['R'],
    colorIdentity: const ['R'],
  );
  final restInPeace = _cardJson(
    id: '44444444-4444-4444-4444-444444444444',
    oracleId: 'dddddddd-dddd-dddd-dddd-dddddddddddd',
    name: 'Rest in Peace',
    setCode: 'rtr',
    collectorNumber: '18',
    typeLine: 'Enchantment',
    oracleText: 'When Rest in Peace enters, exile all graveyards.',
    manaCost: '{1}{W}',
    cmc: 2,
    colors: const ['W'],
    colorIdentity: const ['W'],
  );
  final rhysticStudy = _cardJson(
    id: '55555555-5555-5555-5555-555555555555',
    oracleId: 'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee',
    name: 'Rhystic Study',
    setCode: 'pcy',
    collectorNumber: '45',
    typeLine: 'Enchantment',
    oracleText: 'Whenever an opponent casts a spell, you may draw a card.',
    manaCost: '{2}{U}',
    cmc: 3,
    colors: const ['U'],
    colorIdentity: const ['U'],
  );

  final catalogCards = [atraxa, solRing, bolt, restInPeace, rhysticStudy];

  group('DeckExternalSync Source Link Persistence', () {
    test('saveSourceLink, loadSourceLink e clearSourceLink persistem e limpam corretamente', () async {
      final store = await CollectionStore.open(
        databasePath: inMemoryDatabasePath,
      );
      try {
        expect(DeckExternalSync.sourceLinkCacheKey(42), 'mtg-local:deck:42:source_url');
        expect(await DeckExternalSync.loadSourceLink(store, 42), isNull);

        final syncedAt = DateTime.utc(2026, 12, 16, 14, 30, 0);
        await DeckExternalSync.saveSourceLink(
          store,
          42,
          DeckSourceLink(
            url: '  https://archidekt.com/decks/98765/atraxa  ',
            source: 'Archidekt',
            lastSyncedAt: syncedAt,
          ),
        );

        final loaded = await DeckExternalSync.loadSourceLink(store, 42);
        expect(loaded, isNotNull);
        expect(loaded!.url, 'https://archidekt.com/decks/98765/atraxa');
        expect(loaded.source, 'Archidekt');
        expect(loaded.lastSyncedAt, syncedAt);

        await DeckExternalSync.clearSourceLink(store, 42);
        expect(await DeckExternalSync.loadSourceLink(store, 42), isNull);
      } finally {
        await store.close();
      }
    });
  });

  group('DeckExternalSync computeDiff e applyExternalSync', () {
    test('computeDiff normaliza nome e zona, soma duplicatas e calcula added/removed/changed/unchanged', () {
      final currentCards = [
        DeckCard(
          id: 1,
          deckId: 10,
          scryfallId: atraxa['id'] as String,
          name: "Atraxa, Praetors' Voice",
          setCode: 'cmm',
          collectorNumber: '1',
          zone: DeckZone.commander,
          quantity: 1,
          primaryCategory: 'Commander',
        ),
        // Duplicata no mainboard (ex: duas edições de Lightning Bolt = 2 + 1 = 3)
        DeckCard(
          id: 2,
          deckId: 10,
          scryfallId: bolt['id'] as String,
          name: 'Lightning Bolt',
          setCode: 'm11',
          collectorNumber: '149',
          zone: DeckZone.mainboard,
          quantity: 2,
          primaryCategory: 'Removal',
        ),
        DeckCard(
          id: 3,
          deckId: 10,
          scryfallId: '33333333-3333-3333-3333-000000000000',
          name: '  lightning bolt ',
          setCode: '2x2',
          collectorNumber: '117',
          zone: DeckZone.mainboard,
          quantity: 1,
          primaryCategory: 'Removal',
        ),
        DeckCard(
          id: 4,
          deckId: 10,
          scryfallId: solRing['id'] as String,
          name: 'Sol Ring',
          setCode: 'cmm',
          collectorNumber: '410',
          zone: DeckZone.mainboard,
          quantity: 1,
          primaryCategory: 'Ramp',
        ),
        DeckCard(
          id: 5,
          deckId: 10,
          scryfallId: restInPeace['id'] as String,
          name: 'Rest in Peace',
          setCode: 'rtr',
          collectorNumber: '18',
          zone: DeckZone.sideboard,
          quantity: 2,
          primaryCategory: 'Outros',
        ),
      ];

      final incomingEntries = [
        // Commander inalterado (case diferente)
        const ParsedDeckEntry(
          quantity: 1,
          name: "  atraxa, praetors' voice ",
          zone: DeckZone.commander,
        ),
        // Lightning Bolt duplicado somando 4 (era 3 -> changed)
        const ParsedDeckEntry(
          quantity: 2,
          name: 'Lightning Bolt',
          zone: DeckZone.mainboard,
        ),
        const ParsedDeckEntry(
          quantity: 2,
          name: 'Lightning Bolt',
          zone: DeckZone.mainboard,
        ),
        // Sol Ring agora no sideboard em vez de mainboard (mainboard removed, sideboard added)
        const ParsedDeckEntry(
          quantity: 1,
          name: 'Sol Ring',
          zone: DeckZone.sideboard,
          category: 'Ramp',
        ),
        // Nova carta no maybeboard
        const ParsedDeckEntry(
          quantity: 1,
          name: 'Rhystic Study',
          zone: DeckZone.maybeboard,
          category: 'Draw',
        ),
        // Rest in Peace permanece 2 no sideboard -> unchanged
        const ParsedDeckEntry(
          quantity: 2,
          name: 'Rest in Peace',
          zone: DeckZone.sideboard,
        ),
      ];

      final diff = DeckExternalSync.computeDiff(currentCards, incomingEntries);

      expect(diff.hasChanges, isTrue);
      expect(diff.unchangedCount, 2); // Atraxa (commander) + Rest in Peace (sideboard)

      expect(diff.changed, hasLength(1));
      expect(diff.changed.single.name, 'Lightning Bolt');
      expect(diff.changed.single.zone, DeckZone.mainboard);
      expect(diff.changed.single.oldQty, 3);
      expect(diff.changed.single.newQty, 4);
      expect(diff.changed.single.incomingEntry?.quantity, 4);

      expect(diff.removed, hasLength(1));
      expect(diff.removed.single.name, 'Sol Ring');
      expect(diff.removed.single.zone, DeckZone.mainboard);
      expect(diff.removed.single.oldQty, 1);
      expect(diff.removed.single.newQty, 0);

      expect(diff.added, hasLength(2));
      expect(diff.added[0].name, 'Sol Ring');
      expect(diff.added[0].zone, DeckZone.sideboard);
      expect(diff.added[0].newQty, 1);
      expect(diff.added[1].name, 'Rhystic Study');
      expect(diff.added[1].zone, DeckZone.maybeboard);

      expect(diff.summaryLabel(), '+2 adicionadas · 1 alterada · -1 removida');

      final emptyDiff = DeckExternalSync.computeDiff(
        [currentCards.first],
        [
          const ParsedDeckEntry(
            quantity: 1,
            name: "Atraxa, Praetors' Voice",
            zone: DeckZone.commander,
          ),
        ],
      );
      expect(emptyDiff.hasChanges, isFalse);
      expect(emptyDiff.unchangedCount, 1);
      expect(emptyDiff.summaryLabel(), contains('Sem alterações'));
    });

    test('applyExternalSync aplica adições, atualizações, remoções e atualiza lastSyncedAt', () async {
      final store = await CollectionStore.open(
        databasePath: inMemoryDatabasePath,
      );
      final api = _buildMockScryfall(store, catalogCards);
      try {
        final deck = await store.createDeck(
          name: 'Sync Test',
          format: DeckFormat.commander,
        );
        await store.addCardToDeck(
          DeckCard(
            deckId: deck.id!,
            scryfallId: atraxa['id'] as String,
            name: "Atraxa, Praetors' Voice",
            setCode: 'cmm',
            collectorNumber: '1',
            zone: DeckZone.commander,
            quantity: 1,
            primaryCategory: 'Commander',
          ),
        );
        await store.addCardToDeck(
          DeckCard(
            deckId: deck.id!,
            scryfallId: bolt['id'] as String,
            name: 'Lightning Bolt',
            setCode: 'm11',
            collectorNumber: '149',
            zone: DeckZone.mainboard,
            quantity: 2,
            primaryCategory: 'Burn Custom',
          ),
        );
        await store.addCardToDeck(
          DeckCard(
            deckId: deck.id!,
            scryfallId: restInPeace['id'] as String,
            name: 'Rest in Peace',
            setCode: 'rtr',
            collectorNumber: '18',
            zone: DeckZone.sideboard,
            quantity: 1,
            primaryCategory: 'Outros',
          ),
        );

        final oldSync = DateTime.utc(2025, 1, 1);
        await DeckExternalSync.saveSourceLink(
          store,
          deck.id!,
          DeckSourceLink(
            url: 'https://archidekt.com/decks/555',
            source: 'Archidekt',
            lastSyncedAt: oldSync,
          ),
        );

        final currentCards = await store.deckCards(deck.id!);
        final incoming = [
          ParsedDeckEntry(
            quantity: 1,
            name: "Atraxa, Praetors' Voice",
            scryfallId: atraxa['id'] as String,
            zone: DeckZone.commander,
          ),
          // Lightning Bolt alterado de 2 para 4
          ParsedDeckEntry(
            quantity: 4,
            name: 'Lightning Bolt',
            scryfallId: bolt['id'] as String,
            zone: DeckZone.mainboard,
          ),
          // Sol Ring adicionado no mainboard; Rest in Peace removido
          ParsedDeckEntry(
            quantity: 1,
            name: 'Sol Ring',
            scryfallId: solRing['id'] as String,
            zone: DeckZone.mainboard,
            category: 'Ramp',
          ),
        ];

        final result = await DeckExternalSync.applyExternalSync(
          store: store,
          api: api,
          deck: deck,
          currentCards: currentCards,
          incomingEntries: incoming,
        );

        expect(result.hasChanges, isTrue);
        expect(result.addedCount, 1);
        expect(result.updatedCount, 1);
        expect(result.removedCount, 1);
        expect(result.notFoundNames, isEmpty);
        expect(result.sourceLink, isNotNull);
        expect(result.sourceLink!.lastSyncedAt!.isAfter(oldSync), isTrue);

        final updatedCards = await store.deckCards(deck.id!);
        expect(updatedCards, hasLength(3));
        final updatedBolt = updatedCards.firstWhere(
          (c) => c.name == 'Lightning Bolt',
        );
        expect(updatedBolt.quantity, 4);
        // Preserva categoria personalizada existente ao atualizar quantidade
        expect(updatedBolt.primaryCategory, 'Burn Custom');

        final addedSol = updatedCards.firstWhere((c) => c.name == 'Sol Ring');
        expect(addedSol.zone, DeckZone.mainboard);
        expect(addedSol.primaryCategory, 'Ramp');

        expect(
          updatedCards.any((c) => c.name == 'Rest in Peace'),
          isFalse,
        );

        final persistedLink = await DeckExternalSync.loadSourceLink(
          store,
          deck.id!,
        );
        expect(persistedLink?.lastSyncedAt?.isAfter(oldSync), isTrue);
      } finally {
        api.close();
        await store.close();
      }
    });
  });

  group('DeckExternalSync Multi-Platform Exporters', () {
    final sampleCards = [
      DeckCard(
        deckId: 1,
        scryfallId: atraxa['id'] as String,
        name: "Atraxa, Praetors' Voice",
        setCode: 'cmm',
        collectorNumber: '1',
        zone: DeckZone.commander,
        quantity: 1,
        primaryCategory: 'Commander',
      ),
      DeckCard(
        deckId: 1,
        scryfallId: solRing['id'] as String,
        name: 'Sol Ring',
        setCode: 'cmm',
        collectorNumber: '410',
        zone: DeckZone.mainboard,
        quantity: 1,
        primaryCategory: 'Ramp',
      ),
      DeckCard(
        deckId: 1,
        scryfallId: bolt['id'] as String,
        name: 'Lightning Bolt',
        setCode: 'm11',
        collectorNumber: '149',
        zone: DeckZone.mainboard,
        quantity: 4,
        primaryCategory: 'Removal',
      ),
      DeckCard(
        deckId: 1,
        scryfallId: restInPeace['id'] as String,
        name: 'Rest in Peace',
        setCode: 'rtr',
        collectorNumber: '18',
        zone: DeckZone.sideboard,
        quantity: 2,
        primaryCategory: 'Outros',
      ),
      DeckCard(
        deckId: 1,
        scryfallId: rhysticStudy['id'] as String,
        name: 'Rhystic Study',
        setCode: 'pcy',
        collectorNumber: '45',
        zone: DeckZone.maybeboard,
        quantity: 1,
        primaryCategory: 'Draw',
      ),
    ];

    test('todos os DeckExportPlatform expõem label e hint não vazios', () {
      expect(DeckExportPlatform.values, hasLength(5));
      for (final platform in DeckExportPlatform.values) {
        expect(platform.label, isNotEmpty);
        expect(platform.hint, isNotEmpty);
      }
    });

    test('exportDeck formata corretamente para Archidekt, Moxfield, Arena, MTGGoldfish e LigaMagic', () {
      final archidekt = DeckExternalSync.exportDeck(
        sampleCards,
        DeckExportPlatform.archidekt,
      );
      expect(
        archidekt,
        "1x Atraxa, Praetors' Voice (cmm) 1 [Commander]\n"
        '1x Sol Ring (cmm) 410 [Ramp]\n'
        '4x Lightning Bolt (m11) 149 [Removal]\n'
        '\n'
        'Sideboard\n'
        '2x Rest in Peace (rtr) 18 [Outros]\n'
        '\n'
        'Maybeboard\n'
        '1x Rhystic Study (pcy) 45 [Draw]',
      );

      final moxfield = DeckExternalSync.exportDeck(
        sampleCards,
        DeckExportPlatform.moxfield,
      );
      expect(
        moxfield,
        '1 Sol Ring (CMM) 410\n'
        '4 Lightning Bolt (M11) 149\n'
        '\n'
        'SIDEBOARD:\n'
        '2 Rest in Peace (RTR) 18\n'
        '\n'
        'COMMANDER:\n'
        "1 Atraxa, Praetors' Voice (CMM) 1",
      );
      expect(moxfield, isNot(contains('Rhystic Study')));
      // Round-trip via DeckListCodec.parse preserva zonas no formato Moxfield
      final parsedMoxfield = DeckListCodec.parse(moxfield);
      expect(
        parsedMoxfield.where((e) => e.zone == DeckZone.commander).single.name,
        "Atraxa, Praetors' Voice",
      );
      expect(
        parsedMoxfield.where((e) => e.zone == DeckZone.sideboard).single.name,
        'Rest in Peace',
      );
      expect(
        parsedMoxfield.where((e) => e.zone == DeckZone.mainboard),
        hasLength(2),
      );

      final arena = DeckExternalSync.exportDeck(
        sampleCards,
        DeckExportPlatform.arena,
      );
      expect(
        arena,
        'Commander\n'
        "1 Atraxa, Praetors' Voice\n"
        '\n'
        'Deck\n'
        '1 Sol Ring\n'
        '4 Lightning Bolt\n'
        '\n'
        'Sideboard\n'
        '2 Rest in Peace',
      );
      expect(arena, isNot(contains('Rhystic Study')));

      final mtggoldfish = DeckExternalSync.exportDeck(
        sampleCards,
        DeckExportPlatform.mtggoldfish,
      );
      expect(
        mtggoldfish,
        "1 Atraxa, Praetors' Voice\n"
        '1 Sol Ring\n'
        '4 Lightning Bolt\n'
        '\n'
        'Sideboard\n'
        '2 Rest in Peace',
      );
      expect(mtggoldfish, isNot(contains('Rhystic Study')));

      final ligamagic = DeckExternalSync.exportDeck(
        sampleCards,
        DeckExportPlatform.ligamagic,
      );
      expect(
        ligamagic,
        "1 Atraxa, Praetors' Voice\n"
        '1 Sol Ring\n'
        '4 Lightning Bolt\n'
        '\n'
        '// Sideboard\n'
        '2 Rest in Peace',
      );
      expect(ligamagic, isNot(contains('Rhystic Study')));
      expect(ligamagic, isNot(contains('(CMM)')));
    });
  });

  group('DeckExternalSync Archidekt Public Profile Lookup', () {
    test('fetchArchidektUserDecks roteia direto no nativo e interpreta results', () async {
      final visited = <Uri>[];
      final client = MockClient((request) async {
        visited.add(request.url);
        expect(
          request.url.toString(),
          'https://archidekt.com/api/decks/v3/?ownerUsername=skity+user&pageSize=30',
        );
        expect(request.headers['User-Agent'], isNotNull);
        return _jsonResponse({
          'count': 2,
          'results': [
            {
              'id': 112233,
              'name': 'Atraxa Superfriends',
              'size': 100,
              'deckFormat': 3,
              'featured': 'https://cards.scryfall.io/art_crop/front/a/t/atraxa.jpg',
            },
            {
              'id': '445566',
              'name': 'Boros Burn',
              'size': 60,
              'deckFormat': 2,
              'featured': '',
            },
          ],
        });
      });

      final decks = await DeckExternalSync.fetchArchidektUserDecks(
        ' skity user ',
        client: client,
        useWebProxy: false,
      );

      expect(visited, hasLength(1));
      expect(decks, hasLength(2));
      expect(decks[0].id, '112233');
      expect(decks[0].name, 'Atraxa Superfriends');
      expect(decks[0].url, 'https://archidekt.com/decks/112233');
      expect(decks[0].format, DeckFormat.commander);
      expect(decks[0].cardCount, 100);
      expect(
        decks[0].featuredImage,
        'https://cards.scryfall.io/art_crop/front/a/t/atraxa.jpg',
      );

      expect(decks[1].id, '445566');
      expect(decks[1].format, DeckFormat.modern);
      expect(decks[1].cardCount, 60);
      expect(decks[1].featuredImage, isNull);
    });

    test('fetchArchidektUserDecks roteia pelo proxy na Web (padrão e customizado)', () async {
      final visited = <Uri>[];
      final client = MockClient((request) async {
        visited.add(request.url);
        expect(request.headers.containsKey('User-Agent'), isFalse);
        return _jsonResponse({'results': const []});
      });

      await DeckExternalSync.fetchArchidektUserDecks(
        'edhrec',
        client: client,
        useWebProxy: true,
      );
      expect(
        visited.single.toString(),
        '${DeckUrlImporter.defaultWebProxyBaseUrl}/proxy/deck?url=${Uri.encodeComponent('https://archidekt.com/api/decks/v3/?ownerUsername=edhrec&pageSize=30')}',
      );

      visited.clear();
      await DeckExternalSync.fetchArchidektUserDecks(
        'edhrec',
        client: client,
        useWebProxy: true,
        proxyBaseUrl: 'http://10.0.0.5:8090/',
      );
      expect(
        visited.single.toString(),
        'http://10.0.0.5:8090/proxy/deck?url=${Uri.encodeComponent('https://archidekt.com/api/decks/v3/?ownerUsername=edhrec&pageSize=30')}',
      );
    });
  });

  group('Persistência de URL e Importação de Perfil Archidekt (UI)', () {
    testWidgets(
      'createDeckWithImportDialog persiste DeckSourceLink ao importar via URL e não salva para texto puro',
      (tester) async {
        final store = (await tester.runAsync(
          () => CollectionStore.open(databasePath: inMemoryDatabasePath),
        ))!;
        final api = _buildMockScryfall(store, catalogCards);
        final deckHttp = MockClient((request) async {
          expect(
            request.url.toString(),
            'https://archidekt.com/api/decks/77777/',
          );
          return _jsonResponse({
            'name': 'Archidekt Linked Deck',
            'deckFormat': 3,
            'cards': [
              {
                'quantity': 1,
                'categories': ['Commander'],
                'card': {
                  'uid': atraxa['id'],
                  'collectorNumber': '1',
                  'edition': {'editioncode': 'cmm'},
                  'oracleCard': {'name': "Atraxa, Praetors' Voice"},
                },
              },
              {
                'quantity': 1,
                'categories': ['Ramp'],
                'card': {
                  'uid': solRing['id'],
                  'collectorNumber': '410',
                  'edition': {'editioncode': 'cmm'},
                  'oracleCard': {'name': 'Sol Ring'},
                },
              },
            ],
          });
        });

        try {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.dark,
              home: Builder(
                builder: (context) => Scaffold(
                  body: Center(
                    child: FilledButton(
                      onPressed: () => createDeckWithImportDialog(
                        context,
                        store,
                        api: api,
                        httpClient: deckHttp,
                      ),
                      child: const Text('Abrir diálogo'),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // 1. Import via URL -> deve salvar DeckSourceLink
          await tester.tap(find.text('Abrir diálogo'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Importar por URL / Lista'));
          await tester.pumpAndSettle();
          await tester.enterText(
            find.widgetWithText(TextField, 'URL ou lista de cartas'),
            'https://archidekt.com/decks/77777/atraxa',
          );
          await tester.tap(find.text('Importar e criar'));
          await _settleAsync(tester);

          final decksAfterUrl = (await tester.runAsync(store.decks))!;
          expect(decksAfterUrl, hasLength(1));
          final savedLink = (await tester.runAsync(
            () => DeckExternalSync.loadSourceLink(store, decksAfterUrl.single.id!),
          ));
          expect(savedLink, isNotNull);
          expect(savedLink!.url, 'https://archidekt.com/decks/77777/atraxa');
          expect(savedLink.source, 'Archidekt');
          expect(savedLink.lastSyncedAt, isNotNull);

          // 2. Import via lista de texto -> não deve salvar DeckSourceLink
          await tester.tap(find.text('Abrir diálogo'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Importar por URL / Lista'));
          await tester.pumpAndSettle();
          await tester.enterText(
            find.widgetWithText(TextField, 'URL ou lista de cartas'),
            '// Name: Texto Puro\n4 Lightning Bolt',
          );
          await tester.tap(find.text('Importar e criar'));
          await _settleAsync(tester);

          final allDecks = (await tester.runAsync(store.decks))!;
          expect(allDecks, hasLength(2));
          final textDeck = allDecks.firstWhere((d) => d.name == 'Texto Puro');
          final textDeckLink = (await tester.runAsync(
            () => DeckExternalSync.loadSourceLink(store, textDeck.id!),
          ));
          expect(textDeckLink, isNull);
        } finally {
          deckHttp.close();
          api.close();
          await tester.runAsync(store.close);
        }
      },
    );

    testWidgets(
      'DecksScreen importa decks selecionados de um perfil público do Archidekt, salva source links e atualiza a lista',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final store = (await tester.runAsync(
          () => CollectionStore.open(databasePath: inMemoryDatabasePath),
        ))!;
        final api = _buildMockScryfall(store, catalogCards);

        final deckFetchGate = Completer<void>();
        var importedDetailCalls = 0;

        final mockHttp = MockClient((request) async {
          final urlStr = request.url.toString();
          if (request.url.path == '/api/decks/v3/') {
            expect(request.url.queryParameters['ownerUsername'], 'skity');
            expect(request.url.queryParameters['pageSize'], '30');
            return _jsonResponse({
              'results': [
                {
                  'id': 101,
                  'name': 'Atraxa Command',
                  'size': 2,
                  'deckFormat': 3,
                  'featured': null,
                },
                {
                  'id': 202,
                  'name': 'Boros Burn',
                  'size': 4,
                  'deckFormat': 2,
                  'featured': null,
                },
              ],
            });
          }
          if (urlStr == 'https://archidekt.com/api/decks/101/') {
            importedDetailCalls += 1;
            await deckFetchGate.future;
            return _jsonResponse({
              'name': 'Atraxa Command',
              'deckFormat': 3,
              'cards': [
                {
                  'quantity': 1,
                  'categories': ['Commander'],
                  'card': {
                    'uid': atraxa['id'],
                    'collectorNumber': '1',
                    'edition': {'editioncode': 'cmm'},
                    'oracleCard': {'name': "Atraxa, Praetors' Voice"},
                  },
                },
                {
                  'quantity': 1,
                  'categories': ['Ramp'],
                  'card': {
                    'uid': solRing['id'],
                    'collectorNumber': '410',
                    'edition': {'editioncode': 'cmm'},
                    'oracleCard': {'name': 'Sol Ring'},
                  },
                },
              ],
            });
          }
          if (urlStr == 'https://archidekt.com/api/decks/202/') {
            importedDetailCalls += 1;
            return _jsonResponse({
              'name': 'Boros Burn',
              'deckFormat': 2,
              'cards': [
                {
                  'quantity': 4,
                  'categories': ['Removal'],
                  'card': {
                    'uid': bolt['id'],
                    'collectorNumber': '149',
                    'edition': {'editioncode': 'm11'},
                    'oracleCard': {'name': 'Lightning Bolt'},
                  },
                },
              ],
            });
          }
          return _jsonResponse({}, 404);
        });

        try {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.dark,
              home: DecksScreen(
                store: store,
                api: api,
                httpClient: mockHttp,
              ),
            ),
          );
          await _settleAsync(tester);

          final importButton = find.byKey(
            const Key('decks-import-profile-button'),
          );
          expect(importButton, findsOneWidget);
          await tester.tap(importButton);
          await tester.pumpAndSettle();

          expect(find.text('Importar perfil Archidekt'), findsOneWidget);

          await tester.enterText(
            find.widgetWithText(TextField, 'Usuário do Archidekt'),
            'skity',
          );
          await tester.tap(find.text('Buscar decks'));
          await _settleAsync(tester);

          expect(find.text('Atraxa Command'), findsOneWidget);
          expect(find.text('Commander / EDH · 2 cartas'), findsOneWidget);
          expect(find.text('Boros Burn'), findsOneWidget);
          expect(find.text('Modern · 4 cartas'), findsOneWidget);

          // Seleciona apenas o primeiro deck e inicia importação
          await tester.tap(find.text('Atraxa Command'));
          await tester.pumpAndSettle();

          await tester.tap(find.text('Importar selecionados'));
          await tester.pump();

          // Progress indicator visível enquanto importa
          expect(find.byType(LinearProgressIndicator), findsOneWidget);
          expect(find.textContaining('Atraxa Command'), findsWidgets);

          deckFetchGate.complete();
          await _settleAsync(tester);

          // Diálogo fechou e DecksScreen atualizou exibindo o deck importado
          expect(find.text('Importar selecionados'), findsNothing);
          expect(find.text('Atraxa Command'), findsOneWidget);
          expect(find.text('Boros Burn'), findsNothing);
          expect(importedDetailCalls, 1);

          final savedDecks = (await tester.runAsync(store.decks))!;
          expect(savedDecks, hasLength(1));
          expect(savedDecks.single.name, 'Atraxa Command');
          expect(savedDecks.single.format, DeckFormat.commander);

          final savedCards = (await tester.runAsync(
            () => store.deckCards(savedDecks.single.id!),
          ))!;
          expect(savedCards, hasLength(2));

          final savedLink = (await tester.runAsync(
            () => DeckExternalSync.loadSourceLink(store, savedDecks.single.id!),
          ));
          expect(savedLink, isNotNull);
          expect(savedLink!.url, 'https://archidekt.com/decks/101');
          expect(savedLink.source, 'Archidekt');
          expect(savedLink.lastSyncedAt, isNotNull);
        } finally {
          mockHttp.close();
          api.close();
          await tester.runAsync(store.close);
        }
      },
    );
  });
}
