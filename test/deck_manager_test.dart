import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/domain/card_print.dart';
import 'package:mtg_vault/domain/collection_card.dart';
import 'package:mtg_vault/domain/deck.dart';
import 'package:mtg_vault/domain/deck_categorizer.dart';
import 'package:mtg_vault/domain/deck_url_importer.dart';
import 'package:mtg_vault/domain/external_card_resolver.dart';
import 'package:mtg_vault/domain/match_record.dart';
import 'package:mtg_vault/domain/scan_draft.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('DeckCategorizer', () {
    test('categoriza ramp, draw, remoção, board wipe e terrenos com tipos secundários', () {
      expect(
        DeckCategorizer.categorize(
          typeLine: 'Artifact',
          oracleText: '{T}: Add {C}{C}.',
        ),
        ['Ramp', 'Artifacts'],
      );
      expect(
        DeckCategorizer.categorize(
          typeLine: 'Creature — Elf Druid',
          oracleText: '{T}: Add {G}.',
        ),
        ['Ramp', 'Creatures'],
      );
      expect(
        DeckCategorizer.categorize(
          typeLine: 'Instant',
          oracleText: 'Exile target creature. Its controller gains life equal to its power.',
        ),
        ['Removal', 'Instants'],
      );
      expect(
        DeckCategorizer.categorize(
          typeLine: 'Sorcery',
          oracleText: 'Destroy all creatures. They cannot be regenerated.',
        ),
        ['Board Wipes', 'Sorceries'],
      );
      expect(
        DeckCategorizer.categorize(
          typeLine: 'Sorcery',
          oracleText: 'You draw two cards and you lose 2 life.',
        ),
        ['Draw', 'Sorceries'],
      );
      expect(
        DeckCategorizer.categorize(
          typeLine: 'Basic Land — Forest',
          oracleText: '({T}: Add {G}.)',
        ),
        ['Lands'],
      );
      expect(
        DeckCategorizer.categorize(
          typeLine: 'Legendary Creature — Phyrexian Angel',
          oracleText: 'Flying, vigilance',
          zone: DeckZone.commander,
        ),
        ['Commander', 'Creatures'],
      );
    });
  });

  group('DeckListCodec', () {
    test('interpreta zonas, edição e categorias inline estilo Archidekt', () {
      const sample = '''
// Commander
1 Atraxa, Praetors' Voice (CMM) 1 [Commander]

// Mainboard
1 Sol Ring (CMM) 410 [Ramp]
2 Lightning Bolt #Removal

// Sideboard
1 Rest in Peace
''';
      final parsed = DeckListCodec.parse(sample);
      expect(parsed.length, 4);
      expect(parsed[0].zone, DeckZone.commander);
      expect(parsed[0].name, "Atraxa, Praetors' Voice");
      expect(parsed[0].category, 'Commander');
      expect(parsed[1].zone, DeckZone.mainboard);
      expect(parsed[1].setCode, 'cmm');
      expect(parsed[1].collectorNumber, '410');
      expect(parsed[1].category, 'Ramp');
      expect(parsed[2].quantity, 2);
      expect(parsed[2].category, 'Removal');
      expect(parsed[3].zone, DeckZone.sideboard);
    });

    test('interpreta LigaMagic, Moxfield *F*, Archidekt múltiplas categorias e CSV ManaBox', () {
      const textSample = '''
COMMANDER:
1 Atraxa, Praetors' Voice (CMM) 1 *F* [Commander{top}] ^Core,#37d67a^
1x [CMM] Sol Ring (CMM) 410 [Ramp,Artifacts]
4 Lightning Bolt (Foil)
''';
      final textParsed = DeckListCodec.parse(textSample);
      expect(textParsed.length, 3);
      expect(textParsed[0].zone, DeckZone.commander);
      expect(textParsed[0].name, "Atraxa, Praetors' Voice");
      expect(textParsed[0].categories, ['Commander']);
      expect(textParsed[1].setCode, 'cmm');
      expect(textParsed[1].categories, ['Ramp', 'Artifacts']);
      expect(textParsed[2].quantity, 4);
      expect(textParsed[2].name, 'Lightning Bolt');

      const manaboxCsv = '''
Name,Set code,Set name,Collector number,Foil,Rarity,Quantity,ManaBox ID,Scryfall ID
"Sol Ring",cmm,Commander Masters,410,normal,uncommon,1,123,abc-sol-ring
"Arcane Signet",cmm,Commander Masters,367,foil,common,2,124,abc-signet
''';
      final csvParsed = DeckListCodec.parse(manaboxCsv);
      expect(csvParsed.length, 2);
      expect(csvParsed[0].name, 'Sol Ring');
      expect(csvParsed[0].setCode, 'cmm');
      expect(csvParsed[0].collectorNumber, '410');
      expect(csvParsed[0].scryfallId, 'abc-sol-ring');
      expect(csvParsed[1].quantity, 2);
    });
  });

  group('CollectionStore Decks', () {
    test('cria deck, gerencia cartas, categorias múltiplas e cruza com coleção', () async {
      final store = await CollectionStore.open(
        databasePath: inMemoryDatabasePath,
      );
      try {
        await store.add(
          CollectionCard(
            scryfallId: 'sol-ring-1',
            name: 'Sol Ring',
            setName: 'Commander Masters',
            setCode: 'cmm',
            collectorNumber: '410',
            language: 'en',
            finish: CardFinish.nonfoil,
            quantity: 2,
            dateAdded: DateTime.utc(2026),
          ),
        );

        final deck = await store.createDeck(
          name: 'Atraxa Superfriends',
          format: DeckFormat.commander,
          tags: ['Planeswalkers', 'Ramp'],
        );
        expect(deck.id, isNotNull);

        final added = await store.addCardToDeck(
          DeckCard(
            deckId: deck.id!,
            scryfallId: 'sol-ring-1',
            name: 'Sol Ring',
            setCode: 'cmm',
            collectorNumber: '410',
            primaryCategory: 'Ramp',
            categories: ['Ramp', 'Artifacts'],
            colorTag: DeckCardTag.core,
          ),
        );
        expect(added.quantity, 1);

        // Adiciona mesma carta na mesma zona incrementa quantidade
        final incremented = await store.addCardToDeck(
          DeckCard(
            deckId: deck.id!,
            scryfallId: 'sol-ring-1',
            name: 'Sol Ring',
            setCode: 'cmm',
            collectorNumber: '410',
          ),
        );
        expect(incremented.quantity, 2);

        final owned = await store.collectionQuantitiesByName();
        expect(owned['sol ring'], 2);

        final counts = await store.deckCardCounts();
        expect(counts[deck.id], 2);

        await store.deleteDeck(deck.id!);
        expect(await store.decks(), isEmpty);
        expect(await store.deckCards(deck.id!), isEmpty);
      } finally {
        await store.close();
      }
    });
  });

  group('ExternalCardResolver', () {
    test('reconhece links do Scryfall, EDHREC, LigaMagic e imagem CDN', () {
      final scryfall = ExternalCardResolver.parse(
        'https://scryfall.com/card/cmm/410/sol-ring',
      )!;
      expect(scryfall.source, 'Scryfall');
      expect(scryfall.scryfallQuery, 'set:cmm number:410');
      expect(scryfall.fallbackName, 'sol ring');

      final edhrec = ExternalCardResolver.parse(
        'https://edhrec.com/cards/rhystic-study',
      )!;
      expect(edhrec.source, 'EDHREC');
      expect(edhrec.scryfallQuery, '!"rhystic study"');

      final liga = ExternalCardResolver.parse(
        'https://www.ligamagic.com.br/?view=cards/card&card=Arcane+Signet',
      )!;
      expect(liga.source, 'LigaMagic');
      expect(liga.scryfallQuery, '!"Arcane Signet"');

      final cdn = ExternalCardResolver.parse(
        'https://cards.scryfall.io/normal/front/1/2/12345678-1234-1234-1234-123456789abc.jpg',
      )!;
      expect(cdn.scryfallId, '12345678-1234-1234-1234-123456789abc');
    });

    test('DeckListCodec.parseOcrText limpa ruído e lê linhas sem quantidade', () {
      const ocr = '''
l Sol Ring
• Arcane Signet
Rhystic Study
4x Lightning Bolt
''';
      final entries = DeckListCodec.parseOcrText(ocr);
      expect(entries.length, 4);
      expect(entries[0].quantity, 1);
      expect(entries[0].name, 'Sol Ring');
      expect(entries[1].name, 'Arcane Signet');
      expect(entries[2].name, 'Rhystic Study');
      expect(entries[3].quantity, 4);
      expect(entries[3].name, 'Lightning Bolt');
    });
  });

  group('Integração Scanner e Coleção -> Deck', () {
    test('commitScanDraftsToDeck e createDeckFromCollection auto-categorizam', () async {
      final store = await CollectionStore.open(
        databasePath: inMemoryDatabasePath,
      );
      try {
        final print = CardPrint({
          'id': 'sol-ring-cmm',
          'name': 'Sol Ring',
          'set': 'cmm',
          'set_name': 'Commander Masters',
          'collector_number': '410',
          'lang': 'en',
          'type_line': 'Artifact',
          'oracle_text': '{T}: Add {C}{C}.',
          'games': ['paper'],
          'finishes': ['nonfoil'],
        });
        await store.saveScanDraft(
          ScanDraft(
            id: 'draft-1',
            candidates: [print],
            date: DateTime.utc(2026),
            identity: [print.name],
            selected: print,
          ),
        );
        final deck = await store.createDeck(name: 'Scan Deck');
        final committed = await store.commitScanDraftsToDeck(deckId: deck.id!);
        expect(committed, 1);
        expect(await store.loadScanDrafts(), isEmpty);
        final deckCards = await store.deckCards(deck.id!);
        expect(deckCards.single.name, 'Sol Ring');
        expect(deckCards.single.primaryCategory, 'Ramp');

        final fromCol = await store.createDeckFromCollection(
          name: 'Lista Pronta',
          cards: [
            CollectionCard(
              scryfallId: 'bolt-m11',
              name: 'Lightning Bolt',
              setName: 'Magic 2011',
              setCode: 'm11',
              collectorNumber: '149',
              language: 'en',
              finish: CardFinish.nonfoil,
              quantity: 4,
              dateAdded: DateTime.utc(2026),
            ),
          ],
        );
        final colDeckCards = await store.deckCards(fromCol.id!);
        expect(colDeckCards.single.quantity, 4);

        final snapshot = await store.exportDecksSnapshot();
        expect((snapshot['decks'] as List).length, 2);

        final tempDir = await Directory.systemTemp.createTemp('mtg_sync_test_');
        final target = await CollectionStore.open(
          databasePath: '${tempDir.path}/target.db',
        );
        try {
          final imported = await target.importDecksSnapshot(snapshot);
          expect(imported, 2);
          final syncedDecks = await target.decks();
          expect(syncedDecks.length, 2);
        } finally {
          await target.close();
          await tempDir.delete(recursive: true);
        }
      } finally {
        await store.close();
      }
    });
  });

  group('Edições de Deck, Histórico de Partidas e Archidekt URL', () {
    test('deduplica edição por hash, calcula diff e vincula partida', () async {
      final store = await CollectionStore.open(
        databasePath: inMemoryDatabasePath,
      );
      try {
        final deck = await store.createDeck(name: 'Atraxa V1');
        await store.addCardToDeck(
          DeckCard(
            deckId: deck.id!,
            scryfallId: 'sol-ring',
            name: 'Sol Ring',
            setCode: 'cmm',
            collectorNumber: '410',
            primaryCategory: 'Ramp',
          ),
        );

        final rev1a = await store.ensureDeckRevision(deck.id!);
        final rev1b = await store.ensureDeckRevision(deck.id!);
        expect(rev1a.id, rev1b.id);
        expect(rev1a.deckHash, rev1b.deckHash);

        final match = await store.saveMatch(
          MatchRecord(
            deckId: deck.id,
            revisionId: rev1a.id,
            playedAt: DateTime.utc(2026, 11, 27),
            durationSeconds: 2400,
            winnerName: 'skity',
            winType: WinType.combo,
            playerCount: 4,
            participants: const [
              MatchParticipant(
                name: 'skity',
                commander: 'Atraxa',
                isWinner: true,
                isSelf: true,
              ),
            ],
            updatedAt: DateTime.utc(2026, 11, 27),
          ),
        );
        expect(match.id, isNotNull);

        await store.addCardToDeck(
          DeckCard(
            deckId: deck.id!,
            scryfallId: 'arcane-signet',
            name: 'Arcane Signet',
            setCode: 'cmm',
            collectorNumber: '367',
            primaryCategory: 'Ramp',
          ),
        );
        final rev2 = await store.ensureDeckRevision(deck.id!);
        expect(rev2.id, isNot(rev1a.id));

        final diff = DeckRevision.diff(rev1a.cardsText, rev2.cardsText);
        expect(diff.added, ['+1 Arcane Signet']);
        expect(diff.removed, isEmpty);

        final histSnap = await store.exportHistorySnapshot();
        expect((histSnap['revisions'] as List).length, 2);
        expect((histSnap['matches'] as List).length, 1);
      } finally {
        await store.close();
      }
    });

    test('parseArchidektJson lê cartas, quantidades e categorias', () {
      const sample = '''
{
  "cards": [
    {
      "quantity": 1,
      "categories": ["Ramp", "Artifact"],
      "card": {
        "uid": "uuid-sol",
        "collectorNumber": "410",
        "edition": {"editioncode": "CMM"},
        "oracleCard": {"name": "Sol Ring"}
      }
    }
  ]
}
''';
      final parsed = DeckUrlImporter.parseArchidektJson(sample);
      expect(parsed.length, 1);
      expect(parsed.single.name, 'Sol Ring');
      expect(parsed.single.setCode, 'cmm');
      expect(parsed.single.categories, ['Ramp', 'Artifact']);
    });
  });
}
