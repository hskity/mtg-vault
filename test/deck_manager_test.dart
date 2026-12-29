import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/core/app_theme.dart';
import 'package:mtg_vault/data/collection_schema.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/domain/card_print.dart';
import 'package:mtg_vault/domain/collection_card.dart';
import 'package:mtg_vault/domain/deck.dart';
import 'package:mtg_vault/domain/deck_categorizer.dart';
import 'package:mtg_vault/domain/deck_url_importer.dart';
import 'package:mtg_vault/domain/external_card_resolver.dart';
import 'package:mtg_vault/domain/match_record.dart';
import 'package:mtg_vault/domain/scan_draft.dart';
import 'package:mtg_vault/features/decks/decks_screen.dart';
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

  group('Gerenciamento de categorias no CollectionStore e DeckCategorizer', () {
    test('cria, renomeia, reordena e exclui categorias preservando cartas', () async {
      final store = await CollectionStore.open(
        databasePath: inMemoryDatabasePath,
      );
      try {
        var deck = await store.createDeck(name: 'Brago Blink');
        await store.addCardToDeck(
          DeckCard(
            deckId: deck.id!,
            scryfallId: 'ephemerate-1',
            name: 'Ephemerate',
            setCode: 'mh1',
            collectorNumber: '7',
            primaryCategory: 'Blink',
            categories: ['Blink', 'Protection'],
          ),
        );
        await store.addCardToDeck(
          DeckCard(
            deckId: deck.id!,
            scryfallId: 'sol-ring-1',
            name: 'Sol Ring',
            setCode: 'cmm',
            collectorNumber: '410',
            primaryCategory: 'Ramp',
            categories: ['Ramp', 'Blink'],
          ),
        );

        deck = await store.createDeckCategory(deck.id!, 'Blink');
        deck = await store.createDeckCategory(deck.id!, 'Tokens');
        expect(deck.customCategories, ['Blink', 'Tokens']);

        // Deduplicação case-insensitive
        deck = await store.createDeckCategory(deck.id!, 'blink');
        expect(deck.customCategories, ['Blink', 'Tokens']);

        // Renomear atualiza customCategories, primaryCategory e categories secundárias
        deck = await store.renameDeckCategory(
          deckId: deck.id!,
          oldName: 'Blink',
          newName: 'Flicker',
        );
        expect(deck.customCategories, ['Flicker', 'Tokens']);

        var cards = await store.deckCards(deck.id!);
        final ephemerate = cards.firstWhere((c) => c.name == 'Ephemerate');
        final solRing = cards.firstWhere((c) => c.name == 'Sol Ring');
        expect(ephemerate.primaryCategory, 'Flicker');
        expect(ephemerate.categories, containsAll(['Flicker', 'Protection']));
        expect(ephemerate.categories, isNot(contains('Blink')));
        expect(solRing.primaryCategory, 'Ramp');
        expect(solRing.categories, containsAll(['Ramp', 'Flicker']));
        expect(solRing.categories, isNot(contains('Blink')));

        // Reordenar coloca Tokens e Flicker antes de Ramp
        deck = await store.reorderDeckCategories(
          deckId: deck.id!,
          orderedCategories: ['Tokens', 'Flicker', 'Ramp'],
        );
        expect(deck.customCategories, ['Tokens', 'Flicker', 'Ramp']);
        expect(
          DeckCategorizer.compareCategories(
            'Tokens',
            'Ramp',
            customOrder: deck.customCategories,
          ),
          lessThan(0),
        );
        expect(
          DeckCategorizer.compareCategories(
            'Flicker',
            'Ramp',
            customOrder: deck.customCategories,
          ),
          lessThan(0),
        );

        // Excluir Flicker move primaryCategory para Outros e remove de secundárias
        deck = await store.deleteDeckCategory(
          deckId: deck.id!,
          categoryName: 'Flicker',
        );
        expect(deck.customCategories, ['Tokens', 'Ramp']);

        cards = await store.deckCards(deck.id!);
        final ephAfter = cards.firstWhere((c) => c.name == 'Ephemerate');
        final solAfter = cards.firstWhere((c) => c.name == 'Sol Ring');
        expect(ephAfter.primaryCategory, 'Outros');
        expect(ephAfter.categories, containsAll(['Outros', 'Protection']));
        expect(ephAfter.categories, isNot(contains('Flicker')));
        expect(solAfter.primaryCategory, 'Ramp');
        expect(solAfter.categories, ['Ramp']);
      } finally {
        await store.close();
      }
    });
  });

  group('DeckCard impressão exata, idioma, acabamento e snapshots', () {
    test('DeckCard preserva defaults, copyWith, toRow e fromRow retrocompatível', () {
      final basic = DeckCard(
        id: 1,
        deckId: 2,
        scryfallId: 'ABC-123',
        name: 'Sol Ring',
        setCode: 'CMM',
        collectorNumber: '410',
      );
      expect(basic.language, 'en');
      expect(basic.finish, CardFinish.nonfoil);

      final foilPt = basic.copyWith(language: 'PT', finish: CardFinish.foil);
      expect(foilPt.language, 'pt');
      expect(foilPt.finish, CardFinish.foil);

      final row = foilPt.toRow();
      expect(row['language'], 'pt');
      expect(row['finish'], 'foil');

      final restored = DeckCard.fromRow(row);
      expect(restored.language, 'pt');
      expect(restored.finish, CardFinish.foil);

      final legacyRow = Map<String, Object?>.from(row)
        ..remove('language')
        ..remove('finish');
      final legacy = DeckCard.fromRow(legacyRow);
      expect(legacy.language, 'en');
      expect(legacy.finish, CardFinish.nonfoil);
    });

    test('migração v7 -> v8 preserva deck_cards com defaults en e nonfoil', () async {
      final folder = await Directory.systemTemp.createTemp('mtg_deck_v7_');
      final filename = '${folder.path}/collection.db';
      try {
        final oldDb = await openDatabase(
          filename,
          version: 7,
          onConfigure: (db) async => db.execute('PRAGMA foreign_keys = ON'),
          onCreate: (db, version) async {
            await db.execute(CollectionSchema.createCollections);
            await db.execute(CollectionSchema.defaultCollection);
            await db.execute(CollectionSchema.createTable);
            await db.execute(CollectionSchema.createDrafts);
            await db.execute(CollectionSchema.createCache);
            await db.execute(CollectionSchema.createDecks);
            await db.execute('''
CREATE TABLE deck_cards (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  deck_id INTEGER NOT NULL REFERENCES decks(id) ON DELETE CASCADE,
  scryfall_id TEXT NOT NULL CHECK(length(scryfall_id) > 0),
  name TEXT NOT NULL,
  set_code TEXT NOT NULL DEFAULT '',
  collector_number TEXT NOT NULL DEFAULT '',
  zone TEXT NOT NULL DEFAULT 'mainboard'
    CHECK(zone IN ('commander', 'mainboard', 'sideboard', 'maybeboard')),
  quantity INTEGER NOT NULL CHECK(quantity > 0),
  primary_category TEXT NOT NULL DEFAULT 'Outros',
  categories TEXT NOT NULL DEFAULT '[]',
  color_tag TEXT NOT NULL DEFAULT 'none',
  image_uri TEXT,
  card_json TEXT,
  note TEXT NOT NULL DEFAULT '',
  UNIQUE(deck_id, scryfall_id, zone)
)
''');
            await db.execute(CollectionSchema.createDeckRevisions);
            await db.execute(CollectionSchema.createMatches);
          },
        );
        final deckId = await oldDb.insert('decks', {
          'name': 'Legacy Deck',
          'format': 'commander',
          'description': '',
          'tags': '[]',
          'custom_categories': '[]',
          'created_at': 1000,
          'updated_at': 1000,
        });
        await oldDb.insert('deck_cards', {
          'deck_id': deckId,
          'scryfall_id': 'sol-v7',
          'name': 'Sol Ring',
          'set_code': 'cmm',
          'collector_number': '410',
          'zone': 'mainboard',
          'quantity': 1,
          'primary_category': 'Ramp',
          'categories': '["Ramp"]',
          'color_tag': 'none',
        });
        await oldDb.close();

        final store = await CollectionStore.open(databasePath: filename);
        try {
          final cards = await store.deckCards(deckId);
          expect(cards.single.language, 'en');
          expect(cards.single.finish, CardFinish.nonfoil);
        } finally {
          await store.close();
        }
      } finally {
        await folder.delete(recursive: true);
      }
    });

    test('updateDeckCardPrint atualiza impressão, idioma, acabamento e snapshot round-trip', () async {
      final store = await CollectionStore.open(
        databasePath: inMemoryDatabasePath,
      );
      final targetDir = await Directory.systemTemp.createTemp('mtg_snap_v8_');
      final targetStore = await CollectionStore.open(
        databasePath: '${targetDir.path}/target.db',
      );
      try {
        final deck = await store.createDeck(name: 'Print Sync Deck');
        final inserted = await store.addCardToDeck(
          DeckCard(
            deckId: deck.id!,
            scryfallId: 'sol-ring-cmm',
            name: 'Sol Ring',
            setCode: 'cmm',
            collectorNumber: '410',
            primaryCategory: 'Ramp',
          ),
        );
        expect(inserted.language, 'en');
        expect(inserted.finish, CardFinish.nonfoil);

        final newPrint = CardPrint({
          'id': 'sol-ring-cmr-etched',
          'name': 'Sol Ring',
          'set': 'cmr',
          'set_name': 'Commander Legends',
          'collector_number': '332',
          'lang': 'ja',
          'games': ['paper'],
          'finishes': ['nonfoil', 'foil', 'etched'],
          'image_uris': {
            'small': 'https://cards.scryfall.io/small/cmr-332.jpg',
            'normal': 'https://cards.scryfall.io/normal/cmr-332.jpg',
          },
          'prices': {'usd': '1.50', 'usd_etched': '12.00'},
        });

        final updated = await store.updateDeckCardPrint(
          inserted.id!,
          print: newPrint,
          language: 'pt',
          finish: CardFinish.etched,
        );
        expect(updated.scryfallId, 'sol-ring-cmr-etched');
        expect(updated.setCode, 'cmr');
        expect(updated.collectorNumber, '332');
        expect(updated.language, 'pt');
        expect(updated.finish, CardFinish.etched);
        expect(updated.imageUri, 'https://cards.scryfall.io/normal/cmr-332.jpg');
        expect(
          (jsonDecode(updated.cardJson!) as Map<String, dynamic>)['set'],
          'cmr',
        );
        expect(updated.unitPriceUsd, 12.00);

        final snapshot = await store.exportDecksSnapshot();
        final exportedCard =
            ((snapshot['decks'] as List).single as Map)['cards'].single as Map;
        expect(exportedCard['language'], 'pt');
        expect(exportedCard['finish'], 'etched');

        // Snapshot legado sem language/finish também restaura com defaults seguros
        snapshot['decks'] = [
          ...(snapshot['decks'] as List),
          {
            'name': 'Snapshot Legado',
            'format': 'commander',
            'description': '',
            'tags': <String>[],
            'custom_categories': <String>[],
            'created_at': 1000,
            'updated_at': 2000,
            'cards': [
              {
                'scryfall_id': 'bolt-legacy',
                'name': 'Lightning Bolt',
                'set_code': 'm11',
                'collector_number': '149',
                'zone': 'mainboard',
                'quantity': 1,
                'primary_category': 'Removal',
                'categories': ['Removal'],
                'color_tag': 'none',
              },
            ],
          },
        ];

        final importedCount = await targetStore.importDecksSnapshot(snapshot);
        expect(importedCount, 2);
        final targetDecks = await targetStore.decks();
        final syncedDeck = targetDecks.firstWhere(
          (d) => d.name == 'Print Sync Deck',
        );
        final legacyDeck = targetDecks.firstWhere(
          (d) => d.name == 'Snapshot Legado',
        );

        final syncedCard = (await targetStore.deckCards(syncedDeck.id!)).single;
        expect(syncedCard.scryfallId, 'sol-ring-cmr-etched');
        expect(syncedCard.setCode, 'cmr');
        expect(syncedCard.collectorNumber, '332');
        expect(syncedCard.language, 'pt');
        expect(syncedCard.finish, CardFinish.etched);

        final legacyCard = (await targetStore.deckCards(legacyDeck.id!)).single;
        expect(legacyCard.language, 'en');
        expect(legacyCard.finish, CardFinish.nonfoil);
      } finally {
        await targetStore.close();
        await targetDir.delete(recursive: true);
        await store.close();
      }
    });
  });

  group('DecksScreen Comandantes e Parceiros', () {
    testWidgets(
      'deckCommanders e DecksScreen identificam comandante único, parceiros e ausência de comandante',
      (tester) async {
        final store = (await tester.runAsync(
          () => CollectionStore.open(databasePath: inMemoryDatabasePath),
        ))!;
        final api = ScryfallClient(cache: store);
        addTearDown(() async {
          api.close();
          await tester.runAsync(store.close);
        });

        await tester.runAsync(() async {
          final singleCmdrDeck = await store.createDeck(
            name: 'Atraxa Superfriends',
            format: DeckFormat.commander,
          );
          await store.addCardToDeck(
            DeckCard(
              deckId: singleCmdrDeck.id!,
              scryfallId: '11111111-1111-1111-1111-111111111111',
              name: "Atraxa, Praetors' Voice",
              setCode: 'cmm',
              collectorNumber: '1',
              zone: DeckZone.commander,
              primaryCategory: 'Commander',
            ),
          );

          final partnerDeck = await store.createDeck(
            name: 'TnT Farm',
            format: DeckFormat.commander,
          );
          await store.addCardToDeck(
            DeckCard(
              deckId: partnerDeck.id!,
              scryfallId: '22222222-2222-2222-2222-222222222222',
              name: 'Tymna the Weaver',
              setCode: 'c16',
              collectorNumber: '48',
              zone: DeckZone.commander,
              primaryCategory: 'Commander',
            ),
          );
          await store.addCardToDeck(
            DeckCard(
              deckId: partnerDeck.id!,
              scryfallId: '33333333-3333-3333-3333-333333333333',
              name: 'Thrasios, Triton Hero',
              setCode: 'c16',
              collectorNumber: '46',
              zone: DeckZone.commander,
              primaryCategory: 'Commander',
            ),
          );

          await store.createDeck(
            name: 'Commander Sem Cmdr',
            format: DeckFormat.commander,
          );
          await store.createDeck(
            name: 'Modern Burn',
            format: DeckFormat.modern,
          );

          final grouped = await store.deckCommanders();
          expect(grouped[singleCmdrDeck.id!]?.map((c) => c.name), [
            "Atraxa, Praetors' Voice",
          ]);
          expect(grouped[partnerDeck.id!]?.map((c) => c.name), [
            'Tymna the Weaver',
            'Thrasios, Triton Hero',
          ]);
        });

        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: DecksScreen(store: store, api: api),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 60)),
        );
        await tester.pumpAndSettle();

        expect(find.text("Comandante: Atraxa, Praetors' Voice"), findsOneWidget);
        expect(
          find.text('Parceiros: Tymna the Weaver & Thrasios, Triton Hero'),
          findsOneWidget,
        );
        expect(find.text('Sem comandante'), findsOneWidget);
        expect(find.byIcon(Icons.shield_outlined), findsNWidgets(3));
        expect(tester.takeException(), isNull);
      },
    );
  });
}
