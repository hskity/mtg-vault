import 'dart:collection';
import 'dart:convert';
import 'dart:async';
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';

import '../domain/collection_card.dart';
import '../domain/deck.dart';
import '../domain/deck_categorizer.dart';
import '../domain/match_record.dart';
import '../domain/scan_draft.dart';
import '../domain/named_collection.dart';
import 'collection_schema.dart';
import 'api_cache.dart';

/// Abrir uma única instância por aplicação e fechar ao encerrar seu uso.
class CollectionStore implements ApiCache {
  CollectionStore._(this._database);

  final Database _database;
  final _apiSizes = LinkedHashMap<String, int>();
  int _apiBytes = 0;
  bool _apiIndexed = false;
  Future<void> _cacheTail = Future.value();

  static Future<CollectionStore> open({String? databasePath}) async {
    final location =
        databasePath ?? path.join(await getDatabasesPath(), 'mtg_vault.db');
    final database = await openDatabase(
      location,
      version: CollectionSchema.version,
      onConfigure: (db) async => db.execute('PRAGMA foreign_keys = ON'),
      onCreate: (db, version) async {
        await db.execute(CollectionSchema.createCollections);
        await db.execute(CollectionSchema.defaultCollection);
        await db.execute(CollectionSchema.createTable);
        await db.execute(CollectionSchema.createDrafts);
        await db.execute(CollectionSchema.createCache);
        await db.execute(
          'CREATE INDEX collection_name ON collection(name COLLATE NOCASE)',
        );
        await db.execute(CollectionSchema.createDecks);
        await db.execute(CollectionSchema.createDeckCards);
        await db.execute(
          'CREATE INDEX deck_cards_deck ON deck_cards(deck_id, zone)',
        );
        await db.execute(CollectionSchema.createDeckRevisions);
        await db.execute(CollectionSchema.createMatches);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 4) await db.execute(CollectionSchema.createDrafts);
        if (oldVersion < 2) {
          await db.execute(CollectionSchema.createCache);
        }
        if (oldVersion < 3) {
          await db.execute(CollectionSchema.addMetadata);
          await db.execute(CollectionSchema.addPriceDate);
        }
        if (oldVersion < 5) {
          await db.execute(CollectionSchema.createCollections);
          await db.execute(CollectionSchema.defaultCollection);
          await db.execute('ALTER TABLE collection RENAME TO collection_old');
          await db.execute(CollectionSchema.createTable);
          const columns =
              'id, scryfall_id, name, set_name, set_code, collector_number, language, foil, finish, quantity, condition, image_uri, date_added, card_json, price_date';
          await db.execute(
            'INSERT INTO collection ($columns) SELECT $columns FROM collection_old',
          );
          await db.execute('DROP TABLE collection_old');
          await db.execute(
            'CREATE INDEX collection_name ON collection(name COLLATE NOCASE)',
          );
        }
        if (oldVersion < 6) {
          await db.execute(CollectionSchema.createDecks);
          await db.execute(CollectionSchema.createDeckCards);
          await db.execute(
            'CREATE INDEX deck_cards_deck ON deck_cards(deck_id, zone)',
          );
        }
        if (oldVersion < 7) {
          await db.execute(CollectionSchema.createDeckRevisions);
          await db.execute(CollectionSchema.createMatches);
        }
      },
    );
    return CollectionStore._(database);
  }

  /// Mescla por impressão, idioma, acabamento e condição de forma atômica.
  /// A data original de inclusão é preservada ao aumentar a quantidade.
  Future<CollectionCard> add(CollectionCard card) {
    return _database.transaction((txn) => _add(txn, card));
  }

  Future<CollectionCard> _add(
    Transaction txn,
    CollectionCard card, {
    int? collectionId,
  }) async {
    final destination = collectionId ?? card.collectionId;
    final changed = await txn.rawUpdate(CollectionSchema.increment, [
      card.quantity,
      card.name,
      card.setName,
      card.setCode,
      card.collectorNumber,
      card.imageUri,
      destination,
      card.scryfallId,
      card.language,
      card.finish.name,
      card.condition.name,
    ]);
    if (changed == 0) {
      await txn.rawInsert(CollectionSchema.insert, [
        destination,
        card.scryfallId,
        card.name,
        card.setName,
        card.setCode,
        card.collectorNumber,
        card.language,
        card.foil ? 1 : 0,
        card.finish.name,
        card.quantity,
        card.condition.name,
        card.imageUri,
        card.dateAdded.toUtc().millisecondsSinceEpoch,
      ]);
    }
    if (card.cardJson != null) {
      await txn.update(
        'collection',
        {
          'card_json': card.cardJson,
          'price_date': card.priceDate?.toUtc().millisecondsSinceEpoch,
        },
        where:
            'collection_id = ? AND scryfall_id = ? AND language = ? AND finish = ? AND condition = ?',
        whereArgs: [
          destination,
          card.scryfallId,
          card.language,
          card.finish.name,
          card.condition.name,
        ],
      );
    }
    final rows = await txn.query(
      'collection',
      where:
          'collection_id = ? AND scryfall_id = ? AND language = ? AND finish = ? AND condition = ?',
      whereArgs: [
        destination,
        card.scryfallId,
        card.language,
        card.finish.name,
        card.condition.name,
      ],
      limit: 1,
    );
    return CollectionCard.fromRow(rows.single);
  }

  Future<List<ScanDraft>> loadScanDrafts() async => (await _database.query(
    'scan_drafts',
    orderBy: 'id',
  )).map(ScanDraft.fromRow).toList();
  Future<void> saveScanDraft(ScanDraft draft) async {
    await _database.insert(
      'scan_drafts',
      draft.toRow(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// All-or-nothing batch editing. Existing rows are unchanged on any failure.
  Future<void> saveScanDrafts(List<ScanDraft> drafts) =>
      _database.transaction((txn) async {
        final batch = txn.batch();
        for (final draft in drafts) {
          batch.insert(
            'scan_drafts',
            draft.toRow(),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        await batch.commit(noResult: true);
      });

  Future<void> removeScanDraft(String id) async {
    await _database.delete('scan_drafts', where: 'id = ?', whereArgs: [id]);
  }

  /// Apaga somente as leituras pendentes, preservando todas as coleções.
  Future<void> resetScanSession() async {
    await _database.delete('scan_drafts');
  }

  /// Confirmação atômica: repetir a operação não adiciona o lote duas vezes.
  Future<int> commitScanDrafts({int collectionId = 1}) =>
      _database.transaction((txn) async {
        final drafts = (await txn.query(
          'scan_drafts',
          orderBy: 'id',
        )).map(ScanDraft.fromRow).toList();
        final cards = drafts.map((d) => d.toCollection()).toList();
        for (final card in cards) {
          await _add(txn, card, collectionId: collectionId);
        }
        await txn.delete('scan_drafts');
        return cards.length;
      });

  Future<List<CollectionCard>> list({int? collectionId}) async {
    final rows = await _database.query(
      'collection',
      where: collectionId == null ? null : 'collection_id = ?',
      whereArgs: collectionId == null ? null : [collectionId],
      orderBy: 'name COLLATE NOCASE, set_code, collector_number, id',
    );
    return rows.map(CollectionCard.fromRow).toList(growable: false);
  }

  Future<CollectionCard?> find(int id) async {
    final rows = await _database.query(
      'collection',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : CollectionCard.fromRow(rows.single);
  }

  /// Zero remove o registro; valores negativos são rejeitados.
  Future<void> setQuantity(int id, int quantity) async {
    if (id < 1 || quantity < 0) {
      throw ArgumentError(
        'ID positivo e quantidade não negativa obrigatórios.',
      );
    }
    final changed = quantity == 0
        ? await _database.delete('collection', where: 'id = ?', whereArgs: [id])
        : await _database.update(
            'collection',
            {'quantity': quantity},
            where: 'id = ?',
            whereArgs: [id],
          );
    if (changed == 0) {
      throw StateError('Carta não encontrada na coleção.');
    }
  }

  Future<int> totalQuantity() async {
    final rows = await _database.rawQuery(
      'SELECT COALESCE(SUM(quantity), 0) AS total FROM collection',
    );
    return rows.single['total'] as int;
  }

  Future<List<NamedCollection>> collections() async => (await _database.query(
    'collections',
    orderBy: 'name COLLATE NOCASE',
  )).map(NamedCollection.fromRow).toList();

  Future<NamedCollection> createCollection(String name) async {
    final clean = name.trim();
    if (clean.isEmpty || clean.length > 80)
      throw ArgumentError('Use um nome de 1 a 80 caracteres.');
    return _database.transaction((txn) async {
      await txn.insert('collections', {
        'name': clean,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
      final rows = await txn.query(
        'collections',
        where: 'name = ? COLLATE NOCASE',
        whereArgs: [clean],
      );
      return NamedCollection.fromRow(rows.single);
    });
  }

  Future<void> close() => _database.close();

  // --- Decks ---

  Future<List<Deck>> decks() async {
    final rows = await _database.query('decks', orderBy: 'updated_at DESC');
    return rows.map(Deck.fromRow).toList(growable: false);
  }

  Future<Deck?> findDeck(int id) async {
    final rows = await _database.query(
      'decks',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : Deck.fromRow(rows.single);
  }

  Future<Deck> createDeck({
    required String name,
    DeckFormat format = DeckFormat.commander,
    String description = '',
    List<String> tags = const [],
    List<String> customCategories = const [],
  }) async {
    final now = DateTime.now().toUtc();
    final draft = Deck(
      name: name,
      format: format,
      description: description,
      tags: tags,
      customCategories: customCategories,
      createdAt: now,
      updatedAt: now,
    );
    final id = await _database.insert('decks', draft.toRow());
    return draft.copyWith(id: id);
  }

  Future<void> updateDeck(Deck deck) async {
    if (deck.id == null) {
      throw ArgumentError('Deck sem ID para atualização.');
    }
    final updated = deck.copyWith(updatedAt: DateTime.now().toUtc());
    await _database.update(
      'decks',
      updated.toRow()..remove('id'),
      where: 'id = ?',
      whereArgs: [deck.id],
    );
  }

  Future<void> deleteDeck(int deckId) async {
    await _database.delete('decks', where: 'id = ?', whereArgs: [deckId]);
  }

  Future<List<DeckCard>> deckCards(int deckId) async {
    final rows = await _database.query(
      'deck_cards',
      where: 'deck_id = ?',
      whereArgs: [deckId],
      orderBy: 'name COLLATE NOCASE, id',
    );
    return rows.map(DeckCard.fromRow).toList(growable: false);
  }

  Future<Map<int, int>> deckCardCounts() async {
    final rows = await _database.rawQuery(
      "SELECT deck_id, COALESCE(SUM(quantity), 0) AS total FROM deck_cards WHERE zone IN ('commander', 'mainboard') GROUP BY deck_id",
    );
    return {
      for (final row in rows) row['deck_id'] as int: row['total'] as int,
    };
  }

  Future<DeckCard> addCardToDeck(DeckCard card) {
    return _database.transaction((txn) async {
      final existing = await txn.query(
        'deck_cards',
        where: 'deck_id = ? AND scryfall_id = ? AND zone = ?',
        whereArgs: [card.deckId, card.scryfallId, card.zone.name],
        limit: 1,
      );
      if (existing.isNotEmpty) {
        final current = DeckCard.fromRow(existing.single);
        final nextQty = current.quantity + card.quantity;
        await txn.update(
          'deck_cards',
          {
            'quantity': nextQty,
            if (card.cardJson != null) 'card_json': card.cardJson,
            if (card.imageUri != null) 'image_uri': card.imageUri,
          },
          where: 'id = ?',
          whereArgs: [current.id],
        );
        await txn.update(
          'decks',
          {'updated_at': DateTime.now().toUtc().millisecondsSinceEpoch},
          where: 'id = ?',
          whereArgs: [card.deckId],
        );
        return current.copyWith(quantity: nextQty);
      }
      final id = await txn.insert('deck_cards', card.toRow()..remove('id'));
      await txn.update(
        'decks',
        {'updated_at': DateTime.now().toUtc().millisecondsSinceEpoch},
        where: 'id = ?',
        whereArgs: [card.deckId],
      );
      return card.copyWith(id: id);
    });
  }

  Future<void> updateDeckCard(DeckCard card) async {
    if (card.id == null) {
      throw ArgumentError('DeckCard sem ID para atualização.');
    }
    await _database.transaction((txn) async {
      await txn.update(
        'deck_cards',
        card.toRow()..remove('id'),
        where: 'id = ?',
        whereArgs: [card.id],
      );
      await txn.update(
        'decks',
        {'updated_at': DateTime.now().toUtc().millisecondsSinceEpoch},
        where: 'id = ?',
        whereArgs: [card.deckId],
      );
    });
  }

  Future<void> setDeckCardQuantity(int deckCardId, int quantity) async {
    if (deckCardId < 1 || quantity < 0) {
      throw ArgumentError('ID positivo e quantidade não negativa obrigatórios.');
    }
    if (quantity == 0) {
      await _database.delete(
        'deck_cards',
        where: 'id = ?',
        whereArgs: [deckCardId],
      );
    } else {
      await _database.update(
        'deck_cards',
        {'quantity': quantity},
        where: 'id = ?',
        whereArgs: [deckCardId],
      );
    }
  }

  Future<void> removeDeckCard(int deckCardId) =>
      setDeckCardQuantity(deckCardId, 0);

  Future<Map<String, int>> collectionQuantitiesByName() async {
    final rows = await _database.rawQuery(
      'SELECT LOWER(name) AS key, COALESCE(SUM(quantity), 0) AS total FROM collection GROUP BY LOWER(name)',
    );
    return {
      for (final row in rows) row['key'] as String: row['total'] as int,
    };
  }

  /// Confirma leituras pendentes do scanner diretamente em um deck, auto-categorizando.
  Future<int> commitScanDraftsToDeck({
    required int deckId,
    DeckZone zone = DeckZone.mainboard,
  }) => _database.transaction((txn) async {
    final drafts = (await txn.query(
      'scan_drafts',
      orderBy: 'id',
    )).map(ScanDraft.fromRow).toList();
    var count = 0;
    for (final draft in drafts) {
      final selected = draft.selected;
      if (selected == null) continue;
      final cats = DeckCategorizer.categorize(
        typeLine: selected.typeLine,
        oracleText: selected.oracleText,
        zone: zone,
      );
      await _addCardToDeckTxn(
        txn,
        DeckCard(
          deckId: deckId,
          scryfallId: selected.id,
          name: selected.displayName,
          setCode: selected.setCode,
          collectorNumber: selected.collectorNumber,
          zone: zone,
          primaryCategory: cats.first,
          categories: cats,
          imageUri: selected.imageUri,
          cardJson: jsonEncode(selected.raw),
        ),
      );
      count += 1;
    }
    await txn.delete('scan_drafts');
    return count;
  });

  Future<int> addCollectionCardsToDeck({
    required int deckId,
    required List<CollectionCard> cards,
    DeckZone zone = DeckZone.mainboard,
  }) => _database.transaction((txn) async {
    var added = 0;
    for (final card in cards) {
      final oracleText =
          card.metadata['oracle_text'] as String? ??
          (card.metadata['card_faces'] as List? ?? [])
              .map((f) => f['oracle_text'] as String? ?? '')
              .join('\n');
      final cats = DeckCategorizer.categorize(
        typeLine: card.typeLine,
        oracleText: oracleText,
        zone: zone,
      );
      await _addCardToDeckTxn(
        txn,
        DeckCard(
          deckId: deckId,
          scryfallId: card.scryfallId,
          name: card.name,
          setCode: card.setCode,
          collectorNumber: card.collectorNumber,
          zone: zone,
          quantity: card.quantity,
          primaryCategory: cats.first,
          categories: cats,
          imageUri: card.imageUri,
          cardJson: card.cardJson,
        ),
      );
      added += card.quantity;
    }
    return added;
  });

  Future<Deck> createDeckFromCollection({
    required String name,
    DeckFormat format = DeckFormat.commander,
    required List<CollectionCard> cards,
  }) async {
    final deck = await createDeck(name: name, format: format);
    if (cards.isNotEmpty) {
      await addCollectionCardsToDeck(deckId: deck.id!, cards: cards);
    }
    return deck;
  }

  Future<DeckCard> _addCardToDeckTxn(Transaction txn, DeckCard card) async {
    final existing = await txn.query(
      'deck_cards',
      where: 'deck_id = ? AND scryfall_id = ? AND zone = ?',
      whereArgs: [card.deckId, card.scryfallId, card.zone.name],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      final current = DeckCard.fromRow(existing.single);
      final nextQty = current.quantity + card.quantity;
      await txn.update(
        'deck_cards',
        {
          'quantity': nextQty,
          if (card.cardJson != null) 'card_json': card.cardJson,
          if (card.imageUri != null) 'image_uri': card.imageUri,
        },
        where: 'id = ?',
        whereArgs: [current.id],
      );
      await txn.update(
        'decks',
        {'updated_at': DateTime.now().toUtc().millisecondsSinceEpoch},
        where: 'id = ?',
        whereArgs: [card.deckId],
      );
      return current.copyWith(quantity: nextQty);
    }
    final id = await txn.insert('deck_cards', card.toRow()..remove('id'));
    await txn.update(
      'decks',
      {'updated_at': DateTime.now().toUtc().millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [card.deckId],
    );
    return card.copyWith(id: id);
  }

  /// Exporta todos os decks e suas cartas para sincronização em nuvem.
  Future<Map<String, dynamic>> exportDecksSnapshot() async {
    final allDecks = await decks();
    final exported = <Map<String, dynamic>>[];
    for (final deck in allDecks) {
      final cards = await deckCards(deck.id!);
      exported.add({
        'name': deck.name,
        'format': deck.format.name,
        'description': deck.description,
        'tags': deck.tags,
        'custom_categories': deck.customCategories,
        'created_at': deck.createdAt.toUtc().millisecondsSinceEpoch,
        'updated_at': deck.updatedAt.toUtc().millisecondsSinceEpoch,
        'cards': [
          for (final card in cards)
            {
              'scryfall_id': card.scryfallId,
              'name': card.name,
              'set_code': card.setCode,
              'collector_number': card.collectorNumber,
              'zone': card.zone.name,
              'quantity': card.quantity,
              'primary_category': card.primaryCategory,
              'categories': card.categories,
              'color_tag': card.colorTag.name,
              'image_uri': card.imageUri,
              'card_json': card.cardJson,
              'note': card.note,
            },
        ],
      });
    }
    return {
      'version': 1,
      'exported_at': DateTime.now().toUtc().millisecondsSinceEpoch,
      'decks': exported,
    };
  }

  /// Importa/mescla snapshot de decks da nuvem preservando a versão mais recente por nome.
  Future<int> importDecksSnapshot(Map<String, dynamic> snapshot) {
    final rawDecks = snapshot['decks'] as List? ?? const [];
    return _database.transaction((txn) async {
      var imported = 0;
      for (final item in rawDecks) {
        if (item is! Map) continue;
        final map = item.cast<String, dynamic>();
        final name = (map['name'] as String? ?? '').trim();
        if (name.isEmpty) continue;
        final remoteUpdated = (map['updated_at'] as num?)?.toInt() ?? 0;
        final existing = await txn.query(
          'decks',
          where: 'name = ? COLLATE NOCASE',
          whereArgs: [name],
          limit: 1,
        );
        int deckId;
        if (existing.isNotEmpty) {
          final local = Deck.fromRow(existing.single);
          deckId = local.id!;
          if (remoteUpdated <= local.updatedAt.toUtc().millisecondsSinceEpoch) {
            continue;
          }
          await txn.update(
            'decks',
            {
              'format': map['format'] as String? ?? local.format.name,
              'description': map['description'] as String? ?? '',
              'tags': jsonEncode(map['tags'] ?? const []),
              'custom_categories': jsonEncode(
                map['custom_categories'] ?? const [],
              ),
              'updated_at': remoteUpdated,
            },
            where: 'id = ?',
            whereArgs: [deckId],
          );
          await txn.delete(
            'deck_cards',
            where: 'deck_id = ?',
            whereArgs: [deckId],
          );
        } else {
          deckId = await txn.insert('decks', {
            'name': name,
            'format': map['format'] as String? ?? DeckFormat.commander.name,
            'description': map['description'] as String? ?? '',
            'tags': jsonEncode(map['tags'] ?? const []),
            'custom_categories': jsonEncode(
              map['custom_categories'] ?? const [],
            ),
            'created_at':
                (map['created_at'] as num?)?.toInt() ??
                DateTime.now().toUtc().millisecondsSinceEpoch,
            'updated_at':
                remoteUpdated > 0
                    ? remoteUpdated
                    : DateTime.now().toUtc().millisecondsSinceEpoch,
          });
        }
        final cards = map['cards'] as List? ?? const [];
        for (final rawCard in cards) {
          if (rawCard is! Map) continue;
          final c = rawCard.cast<String, dynamic>();
          await txn.insert('deck_cards', {
            'deck_id': deckId,
            'scryfall_id': c['scryfall_id'] as String,
            'name': c['name'] as String,
            'set_code': c['set_code'] as String? ?? '',
            'collector_number': c['collector_number'] as String? ?? '',
            'zone': c['zone'] as String? ?? 'mainboard',
            'quantity': (c['quantity'] as num?)?.toInt() ?? 1,
            'primary_category': c['primary_category'] as String? ?? 'Outros',
            'categories': jsonEncode(c['categories'] ?? const []),
            'color_tag': c['color_tag'] as String? ?? 'none',
            'image_uri': c['image_uri'] as String?,
            'card_json': c['card_json'] as String?,
            'note': c['note'] as String? ?? '',
          });
        }
        imported += 1;
      }
      return imported;
    });
  }

  // --- Revisões de Deck & Histórico de Partidas ---

  /// Obtém ou cria a edição deduplicada (por deck_hash) do deck atual.
  Future<DeckRevision> ensureDeckRevision(int deckId) async {
    final deck = await findDeck(deckId);
    if (deck == null) {
      throw StateError('Deck não encontrado.');
    }
    final cards = await deckCards(deckId);
    final compact = DeckRevision.compactCardsText(cards);
    final hash = DeckRevision.computeHash(compact);

    final existing = await _database.query(
      'deck_revisions',
      where: 'deck_id = ? AND deck_hash = ?',
      whereArgs: [deckId, hash],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      return DeckRevision.fromRow(existing.single);
    }

    final now = DateTime.now().toUtc();
    final draft = DeckRevision(
      deckId: deckId,
      deckName: deck.name,
      format: deck.format,
      deckHash: hash,
      cardsText: compact,
      createdAt: now,
    );
    final id = await _database.insert('deck_revisions', draft.toRow());
    return DeckRevision(
      id: id,
      deckId: draft.deckId,
      deckName: draft.deckName,
      format: draft.format,
      deckHash: draft.deckHash,
      cardsText: draft.cardsText,
      createdAt: draft.createdAt,
    );
  }

  Future<DeckRevision?> findRevision(int id) async {
    final rows = await _database.query(
      'deck_revisions',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : DeckRevision.fromRow(rows.single);
  }

  Future<List<DeckRevision>> deckRevisions({int? deckId}) async {
    final rows = await _database.query(
      'deck_revisions',
      where: deckId == null ? null : 'deck_id = ?',
      whereArgs: deckId == null ? null : [deckId],
      orderBy: 'created_at DESC, id DESC',
    );
    return rows.map(DeckRevision.fromRow).toList(growable: false);
  }

  Future<MatchRecord> saveMatch(MatchRecord match) async {
    final now = DateTime.now().toUtc();
    final clean = match.copyWith(updatedAt: now);
    if (clean.id == null) {
      final id = await _database.insert('matches', clean.toRow());
      return clean.copyWith(id: id);
    }
    await _database.update(
      'matches',
      clean.toRow()..remove('id'),
      where: 'id = ?',
      whereArgs: [clean.id],
    );
    return clean;
  }

  Future<List<MatchRecord>> matches() async {
    final rows = await _database.query(
      'matches',
      orderBy: 'played_at DESC, id DESC',
    );
    return rows.map(MatchRecord.fromRow).toList(growable: false);
  }

  Future<void> deleteMatch(int id) async {
    await _database.delete('matches', where: 'id = ?', whereArgs: [id]);
  }

  Future<Map<String, dynamic>> exportHistorySnapshot() async {
    final revs = await deckRevisions();
    final allMatches = await matches();
    return {
      'version': 1,
      'exported_at': DateTime.now().toUtc().millisecondsSinceEpoch,
      'revisions': [
        for (final r in revs)
          {
            'deck_name': r.deckName,
            'format': r.format.name,
            'deck_hash': r.deckHash,
            'cards_text': r.cardsText,
            'created_at': r.createdAt.toUtc().millisecondsSinceEpoch,
          },
      ],
      'matches': [
        for (final m in allMatches)
          {
            'played_at': m.playedAt.toUtc().millisecondsSinceEpoch,
            'duration_seconds': m.durationSeconds,
            'winner_name': m.winnerName,
            'win_type': m.winType.name,
            'player_count': m.playerCount,
            'participants': [for (final p in m.participants) p.toJson()],
            'notes': m.notes,
            'updated_at': m.updatedAt.toUtc().millisecondsSinceEpoch,
            'revision_hash': m.revisionId == null
                ? null
                : revs
                      .where((r) => r.id == m.revisionId)
                      .map((r) => r.deckHash)
                      .firstOrNull,
          },
      ],
    };
  }

  Future<int> importHistorySnapshot(Map<String, dynamic> snapshot) {
    final rawRevs = snapshot['revisions'] as List? ?? const [];
    final rawMatches = snapshot['matches'] as List? ?? const [];
    return _database.transaction((txn) async {
      final hashToRevId = <String, int>{};
      for (final item in rawRevs) {
        if (item is! Map) continue;
        final map = item.cast<String, dynamic>();
        final hash = map['deck_hash'] as String? ?? '';
        final deckName = map['deck_name'] as String? ?? '';
        if (hash.isEmpty || deckName.isEmpty) continue;
        final existing = await txn.query(
          'deck_revisions',
          where: 'deck_hash = ?',
          whereArgs: [hash],
          limit: 1,
        );
        if (existing.isNotEmpty) {
          hashToRevId[hash] = existing.first['id'] as int;
        } else {
          final deckRows = await txn.query(
            'decks',
            where: 'name = ? COLLATE NOCASE',
            whereArgs: [deckName],
            limit: 1,
          );
          final id = await txn.insert('deck_revisions', {
            'deck_id': deckRows.isEmpty ? null : deckRows.first['id'] as int,
            'deck_name': deckName,
            'format': map['format'] as String? ?? 'commander',
            'deck_hash': hash,
            'cards_text': map['cards_text'] as String? ?? '',
            'created_at':
                (map['created_at'] as num?)?.toInt() ??
                DateTime.now().toUtc().millisecondsSinceEpoch,
          });
          hashToRevId[hash] = id;
        }
      }

      var imported = 0;
      for (final item in rawMatches) {
        if (item is! Map) continue;
        final m = item.cast<String, dynamic>();
        final playedAt = (m['played_at'] as num?)?.toInt();
        if (playedAt == null) continue;
        final existing = await txn.query(
          'matches',
          where: 'played_at = ?',
          whereArgs: [playedAt],
          limit: 1,
        );
        if (existing.isNotEmpty) continue;
        final revHash = m['revision_hash'] as String?;
        await txn.insert('matches', {
          'revision_id': revHash == null ? null : hashToRevId[revHash],
          'played_at': playedAt,
          'duration_seconds': (m['duration_seconds'] as num?)?.toInt() ?? 0,
          'winner_name': m['winner_name'] as String? ?? '',
          'win_type': m['win_type'] as String? ?? 'combat',
          'player_count': (m['player_count'] as num?)?.toInt() ?? 4,
          'participants': jsonEncode(m['participants'] ?? const []),
          'notes': m['notes'] as String? ?? '',
          'updated_at':
              (m['updated_at'] as num?)?.toInt() ??
              DateTime.now().toUtc().millisecondsSinceEpoch,
        });
        imported += 1;
      }
      return imported;
    });
  }

  @override
  Future<CacheEntry?> readCache(String key) async {
    final rows = await _database.query(
      'api_cache',
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return CacheEntry(
      rows.single['body'] as String,
      DateTime.fromMillisecondsSinceEpoch(
        rows.single['expires_at'] as int,
        isUtc: true,
      ),
    );
  }

  @override
  Future<void> writeCache(String key, CacheEntry entry) async {
    final row = {
      'key': key,
      'body': entry.body,
      'expires_at': entry.expiresAt.toUtc().millisecondsSinceEpoch,
    };
    if (key.startsWith('mtg-local:')) {
      // Edition/visual/preferences keys have their own explicit budgets and must not be evicted as API responses.
      await _database.insert(
        'api_cache',
        row,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      return;
    }
    final previous = _cacheTail, done = Completer<void>();
    _cacheTail = done.future;
    await previous;
    try {
      final size = utf8.encode(entry.body).length;
      if (size > 32 * 1024 * 1024)
        throw StateError('Resposta excede orçamento de cache.');
      if (!_apiIndexed) {
        _apiSizes.clear();
        _apiBytes = 0;
        final stored = await _database.rawQuery(
          "SELECT key, length(CAST(body AS BLOB)) AS bytes FROM api_cache WHERE key NOT LIKE 'mtg-local:%' ORDER BY rowid",
        );
        for (final row in stored) {
          _apiSizes[row['key'] as String] = row['bytes'] as int;
          _apiBytes += row['bytes'] as int;
        }
        _apiIndexed = true;
      }
      _apiBytes -= _apiSizes.remove(key) ?? 0;
      _apiSizes[key] = size;
      _apiBytes += size;
      await _database.transaction((txn) async {
        await txn.insert(
          'api_cache',
          row,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        while (_apiSizes.length > 512 || _apiBytes > 32 * 1024 * 1024) {
          final oldest = _apiSizes.keys.first;
          await txn.delete('api_cache', where: 'key = ?', whereArgs: [oldest]);
          _apiBytes -= _apiSizes.remove(oldest)!;
        }
      });
    } catch (_) {
      _apiIndexed = false;
      rethrow;
    } finally {
      done.complete();
    }
  }
}
