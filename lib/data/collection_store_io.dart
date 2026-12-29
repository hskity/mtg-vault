import 'dart:collection';
import 'dart:convert';
import 'dart:async';
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';

import '../domain/achievements.dart';
import '../domain/card_print.dart';
import '../domain/collection_card.dart';
import '../domain/deck.dart';
import '../domain/deck_categorizer.dart';
import '../domain/deck_history_event.dart';
import '../domain/match_record.dart';
import '../domain/scan_draft.dart';
import '../domain/named_collection.dart';
import 'collection_schema.dart';
import 'collection_sync_codec.dart';
import 'api_cache.dart';

/// Abrir uma única instância por aplicação e fechar ao encerrar seu uso.
class CollectionStore implements ApiCache {
  CollectionStore._(this._database);

  static const deletedDecksCacheKey = 'mtg-local:deleted_decks';
  static const deletedMatchesCacheKey = 'mtg-local:deleted_matches';
  static const deletedCardsCacheKey = 'mtg-local:deleted_cards';
  static const cardUpdatedAtCacheKey = 'mtg-local:collection_card_updated_at';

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
        if (oldVersion < 8) {
          final cols = (await db.rawQuery('PRAGMA table_info(deck_cards)'))
              .map((r) => r['name'] as String)
              .toSet();
          if (!cols.contains('language')) {
            await db.execute(CollectionSchema.addDeckCardLanguage);
          }
          if (!cols.contains('finish')) {
            await db.execute(CollectionSchema.addDeckCardFinish);
          }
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
    final folderRows = await txn.query(
      'collections',
      columns: ['name'],
      where: 'id = ?',
      whereArgs: [destination],
      limit: 1,
    );
    final folderName = folderRows.isEmpty
        ? 'Minha coleção'
        : (folderRows.single['name'] as String? ?? 'Minha coleção');
    final key = _cardNaturalKey(
      collectionName: folderName,
      scryfallId: card.scryfallId,
      language: card.language,
      finish: card.finish.name,
      condition: card.condition.name,
    );
    final updatedMap = await _readTombstonesFrom(
      txn,
      cardUpdatedAtCacheKey,
      lowercaseKeys: true,
    );
    final deletedMap = await _readTombstonesFrom(
      txn,
      deletedCardsCacheKey,
      lowercaseKeys: true,
    );
    final nowMs = _nextCardTimestamp(
      updatedMap[key] ?? 0,
      deletedMap[key] ?? 0,
      card.dateAdded.toUtc().millisecondsSinceEpoch,
    );
    updatedMap[key] = nowMs;
    await _writeLocalCacheTo(
      txn,
      cardUpdatedAtCacheKey,
      jsonEncode(updatedMap),
    );
    if (deletedMap.remove(key) != null) {
      await _writeLocalCacheTo(
        txn,
        deletedCardsCacheKey,
        jsonEncode(deletedMap),
      );
    }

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
    await _database.transaction((txn) async {
      final rows = await txn.query(
        'collection',
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StateError('Carta não encontrada na coleção.');
      }
      final row = rows.single;
      final collectionId = row['collection_id'] as int? ?? 1;
      final folderRows = await txn.query(
        'collections',
        columns: ['name'],
        where: 'id = ?',
        whereArgs: [collectionId],
        limit: 1,
      );
      final folderName = folderRows.isEmpty
          ? 'Minha coleção'
          : (folderRows.single['name'] as String? ?? 'Minha coleção');
      final key = _cardNaturalKey(
        collectionName: folderName,
        scryfallId: row['scryfall_id'] as String? ?? '',
        language: row['language'] as String? ?? 'en',
        finish: row['finish'] as String? ?? 'nonfoil',
        condition: row['condition'] as String? ?? 'unspecified',
      );
      final dateAddedMs = (row['date_added'] as num?)?.toInt() ?? 0;
      final updatedMap = await _readTombstonesFrom(
        txn,
        cardUpdatedAtCacheKey,
        lowercaseKeys: true,
      );
      final deletedMap = await _readTombstonesFrom(
        txn,
        deletedCardsCacheKey,
        lowercaseKeys: true,
      );
      final ts = _nextCardTimestamp(
        updatedMap[key] ?? 0,
        deletedMap[key] ?? 0,
        dateAddedMs,
        strictAfterDateAdded: true,
      );
      if (quantity == 0) {
        await txn.delete('collection', where: 'id = ?', whereArgs: [id]);
        deletedMap[key] = ts;
        updatedMap.remove(key);
      } else {
        await txn.update(
          'collection',
          {'quantity': quantity},
          where: 'id = ?',
          whereArgs: [id],
        );
        updatedMap[key] = ts;
        deletedMap.remove(key);
      }
      await _writeLocalCacheTo(
        txn,
        deletedCardsCacheKey,
        jsonEncode(deletedMap),
      );
      await _writeLocalCacheTo(
        txn,
        cardUpdatedAtCacheKey,
        jsonEncode(updatedMap),
      );
    });
  }

  /// Atualiza em lote `card_json` e `price_date` das cartas da coleção por Scryfall ID.
  Future<int> updateCollectionCardPrices(
    Map<String, String> cardJsonByScryfallId, {
    DateTime? priceDate,
  }) async {
    final normalized = <String, String>{};
    for (final entry in cardJsonByScryfallId.entries) {
      final key = entry.key.trim().toLowerCase();
      if (key.isNotEmpty) {
        normalized[key] = entry.value;
      }
    }
    if (normalized.isEmpty) return 0;
    final ts = (priceDate ?? DateTime.now()).toUtc().millisecondsSinceEpoch;
    return _database.transaction((txn) async {
      final rows = await txn.query(
        'collection',
        columns: ['id', 'scryfall_id'],
      );
      var updated = 0;
      for (final row in rows) {
        final scryfallId = (row['scryfall_id'] as String? ?? '').toLowerCase();
        final newJson = normalized[scryfallId];
        if (newJson == null) continue;
        await txn.update(
          'collection',
          {'card_json': newJson, 'price_date': ts},
          where: 'id = ?',
          whereArgs: [row['id']],
        );
        updated++;
      }
      return updated;
    });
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

  Future<NamedCollection> renameCollection(int id, String name) async {
    final clean = name.trim();
    if (clean.isEmpty || clean.length > 80) {
      throw ArgumentError('Informe um nome válido para a coleção.');
    }
    if (id == 1) {
      throw ArgumentError(
        'A pasta padrão "Minha coleção" não pode ser renomeada.',
      );
    }
    return _database.transaction((txn) async {
      final targetRows = await txn.query(
        'collections',
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (targetRows.isEmpty) {
        throw StateError('Coleção não encontrada.');
      }
      final oldName = targetRows.single['name'] as String;
      final conflicts = await txn.query(
        'collections',
        where: 'name = ? COLLATE NOCASE AND id != ?',
        whereArgs: [clean, id],
        limit: 1,
      );
      if (conflicts.isNotEmpty) {
        throw ArgumentError('Já existe uma pasta com o nome "$clean".');
      }
      if (oldName == clean) {
        return NamedCollection(id, clean);
      }

      if (oldName.toLowerCase() != clean.toLowerCase()) {
        final cards = await txn.query(
          'collection',
          where: 'collection_id = ?',
          whereArgs: [id],
        );
        if (cards.isNotEmpty) {
          final updatedMap = await _readTombstonesFrom(
            txn,
            cardUpdatedAtCacheKey,
            lowercaseKeys: true,
          );
          final deletedMap = await _readTombstonesFrom(
            txn,
            deletedCardsCacheKey,
            lowercaseKeys: true,
          );
          for (final row in cards) {
            final scryfallId = row['scryfall_id'] as String? ?? '';
            final language = row['language'] as String? ?? 'en';
            final finish = row['finish'] as String? ?? 'nonfoil';
            final condition = row['condition'] as String? ?? 'unspecified';
            final dateAddedMs = (row['date_added'] as num?)?.toInt() ?? 0;
            final oldKey = _cardNaturalKey(
              collectionName: oldName,
              scryfallId: scryfallId,
              language: language,
              finish: finish,
              condition: condition,
            );
            final newKey = _cardNaturalKey(
              collectionName: clean,
              scryfallId: scryfallId,
              language: language,
              finish: finish,
              condition: condition,
            );
            final tsDelete = _nextCardTimestamp(
              updatedMap[oldKey] ?? 0,
              deletedMap[oldKey] ?? 0,
              dateAddedMs,
              strictAfterDateAdded: true,
            );
            deletedMap[oldKey] = tsDelete;
            updatedMap.remove(oldKey);
            final tsUpdate = _nextCardTimestamp(
              updatedMap[newKey] ?? 0,
              deletedMap[newKey] ?? 0,
              tsDelete,
              strictAfterDateAdded: true,
            );
            updatedMap[newKey] = tsUpdate;
            deletedMap.remove(newKey);
          }
          await _writeLocalCacheTo(
            txn,
            deletedCardsCacheKey,
            jsonEncode(deletedMap),
          );
          await _writeLocalCacheTo(
            txn,
            cardUpdatedAtCacheKey,
            jsonEncode(updatedMap),
          );
        }
      }

      await txn.update(
        'collections',
        {'name': clean},
        where: 'id = ?',
        whereArgs: [id],
      );
      return NamedCollection(id, clean);
    });
  }

  Future<int> deleteCollection(int id) async {
    if (id <= 1) {
      throw ArgumentError(
        'A pasta padrão "Minha coleção" não pode ser excluída.',
      );
    }
    return _database.transaction((txn) async {
      final folderRows = await txn.query(
        'collections',
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (folderRows.isEmpty) {
        throw StateError('Coleção não encontrada.');
      }
      final sourceFolderName = folderRows.single['name'] as String;
      final defaultRows = await txn.query(
        'collections',
        columns: ['name'],
        where: 'id = ?',
        whereArgs: [1],
        limit: 1,
      );
      final targetFolderName = defaultRows.isEmpty
          ? 'Minha coleção'
          : (defaultRows.single['name'] as String? ?? 'Minha coleção');
      final cards = await txn.query(
        'collection',
        where: 'collection_id = ?',
        whereArgs: [id],
      );
      var movedCopies = 0;
      if (cards.isNotEmpty) {
        final updatedMap = await _readTombstonesFrom(
          txn,
          cardUpdatedAtCacheKey,
          lowercaseKeys: true,
        );
        final deletedMap = await _readTombstonesFrom(
          txn,
          deletedCardsCacheKey,
          lowercaseKeys: true,
        );
        for (final row in cards) {
          movedCopies += (row['quantity'] as num?)?.toInt() ?? 1;
          await _moveCardRowTxn(
            txn,
            sourceRow: row,
            sourceFolderName: sourceFolderName,
            targetCollectionId: 1,
            targetFolderName: targetFolderName,
            updatedMap: updatedMap,
            deletedMap: deletedMap,
          );
        }
        await _writeLocalCacheTo(
          txn,
          deletedCardsCacheKey,
          jsonEncode(deletedMap),
        );
        await _writeLocalCacheTo(
          txn,
          cardUpdatedAtCacheKey,
          jsonEncode(updatedMap),
        );
      }
      await txn.delete('collections', where: 'id = ?', whereArgs: [id]);
      return movedCopies;
    });
  }

  Future<CollectionCard> moveCardToCollection(
    int cardId,
    int targetCollectionId,
  ) async {
    return _database.transaction((txn) async {
      final cardRows = await txn.query(
        'collection',
        where: 'id = ?',
        whereArgs: [cardId],
        limit: 1,
      );
      if (cardRows.isEmpty) {
        throw StateError('Carta não encontrada na coleção.');
      }
      final targetRows = await txn.query(
        'collections',
        where: 'id = ?',
        whereArgs: [targetCollectionId],
        limit: 1,
      );
      if (targetRows.isEmpty) {
        throw StateError('Coleção de destino não encontrada.');
      }
      final sourceRow = cardRows.single;
      final sourceCollectionId = sourceRow['collection_id'] as int? ?? 1;
      if (sourceCollectionId == targetCollectionId) {
        return CollectionCard.fromRow(sourceRow);
      }
      final sourceFolderRows = await txn.query(
        'collections',
        columns: ['name'],
        where: 'id = ?',
        whereArgs: [sourceCollectionId],
        limit: 1,
      );
      final sourceFolderName = sourceFolderRows.isEmpty
          ? 'Minha coleção'
          : (sourceFolderRows.single['name'] as String? ?? 'Minha coleção');
      final targetFolderName = targetRows.single['name'] as String;
      final updatedMap = await _readTombstonesFrom(
        txn,
        cardUpdatedAtCacheKey,
        lowercaseKeys: true,
      );
      final deletedMap = await _readTombstonesFrom(
        txn,
        deletedCardsCacheKey,
        lowercaseKeys: true,
      );
      final moved = await _moveCardRowTxn(
        txn,
        sourceRow: sourceRow,
        sourceFolderName: sourceFolderName,
        targetCollectionId: targetCollectionId,
        targetFolderName: targetFolderName,
        updatedMap: updatedMap,
        deletedMap: deletedMap,
      );
      await _writeLocalCacheTo(
        txn,
        deletedCardsCacheKey,
        jsonEncode(deletedMap),
      );
      await _writeLocalCacheTo(
        txn,
        cardUpdatedAtCacheKey,
        jsonEncode(updatedMap),
      );
      return moved;
    });
  }

  Future<CollectionCard> _moveCardRowTxn(
    Transaction txn, {
    required Map<String, Object?> sourceRow,
    required String sourceFolderName,
    required int targetCollectionId,
    required String targetFolderName,
    required Map<String, int> updatedMap,
    required Map<String, int> deletedMap,
  }) async {
    final source = CollectionCard.fromRow(sourceRow);
    if (source.collectionId == targetCollectionId) {
      return source;
    }
    final oldKey = _cardNaturalKey(
      collectionName: sourceFolderName,
      scryfallId: source.scryfallId,
      language: source.language,
      finish: source.finish.name,
      condition: source.condition.name,
    );
    final newKey = _cardNaturalKey(
      collectionName: targetFolderName,
      scryfallId: source.scryfallId,
      language: source.language,
      finish: source.finish.name,
      condition: source.condition.name,
    );
    final dateAddedMs = source.dateAdded.toUtc().millisecondsSinceEpoch;
    final tsDelete = _nextCardTimestamp(
      updatedMap[oldKey] ?? 0,
      deletedMap[oldKey] ?? 0,
      dateAddedMs,
      strictAfterDateAdded: true,
    );
    if (oldKey != newKey) {
      deletedMap[oldKey] = tsDelete;
      updatedMap.remove(oldKey);
    }
    final tsUpdate = _nextCardTimestamp(
      updatedMap[newKey] ?? 0,
      deletedMap[newKey] ?? 0,
      tsDelete,
      strictAfterDateAdded: true,
    );
    updatedMap[newKey] = tsUpdate;
    deletedMap.remove(newKey);

    final destRows = await txn.query(
      'collection',
      where:
          'collection_id = ? AND scryfall_id = ? AND language = ? AND finish = ? AND condition = ?',
      whereArgs: [
        targetCollectionId,
        source.scryfallId,
        source.language,
        source.finish.name,
        source.condition.name,
      ],
      limit: 1,
    );
    if (destRows.isNotEmpty) {
      final dest = CollectionCard.fromRow(destRows.single);
      final sourcePriceMs = source.priceDate?.toUtc().millisecondsSinceEpoch;
      final destPriceMs = dest.priceDate?.toUtc().millisecondsSinceEpoch;
      final useSourceMeta = dest.cardJson == null
          ? source.cardJson != null
          : (source.cardJson != null &&
              sourcePriceMs != null &&
              (destPriceMs == null || sourcePriceMs > destPriceMs));
      final nextCardJson = useSourceMeta ? source.cardJson : dest.cardJson;
      final nextPriceDate = useSourceMeta ? source.priceDate : dest.priceDate;
      final nextImageUri = dest.imageUri ?? source.imageUri;
      final nextQty = dest.quantity + source.quantity;
      await txn.update(
        'collection',
        {
          'quantity': nextQty,
          'image_uri': nextImageUri,
          'card_json': nextCardJson,
          'price_date': nextPriceDate?.toUtc().millisecondsSinceEpoch,
        },
        where: 'id = ?',
        whereArgs: [dest.id],
      );
      await txn.delete('collection', where: 'id = ?', whereArgs: [source.id]);
      final refreshed = await txn.query(
        'collection',
        where: 'id = ?',
        whereArgs: [dest.id],
        limit: 1,
      );
      return CollectionCard.fromRow(refreshed.single);
    }

    await txn.update(
      'collection',
      {'collection_id': targetCollectionId},
      where: 'id = ?',
      whereArgs: [source.id],
    );
    final refreshed = await txn.query(
      'collection',
      where: 'id = ?',
      whereArgs: [source.id],
      limit: 1,
    );
    return CollectionCard.fromRow(refreshed.single);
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
  }) {
    final nameKey = name.trim().toLowerCase();
    return _database.transaction((txn) async {
      var nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
      if (nameKey.isNotEmpty) {
        final tombstones = await _readTombstonesFrom(
          txn,
          deletedDecksCacheKey,
          lowercaseKeys: true,
        );
        final prevDeleted = tombstones.remove(nameKey);
        if (prevDeleted != null) {
          if (nowMs <= prevDeleted) {
            nowMs = prevDeleted + 1;
          }
          await _writeLocalCacheTo(
            txn,
            deletedDecksCacheKey,
            jsonEncode(tombstones),
          );
        }
      }
      final now = DateTime.fromMillisecondsSinceEpoch(nowMs, isUtc: true);
      final draft = Deck(
        name: name,
        format: format,
        description: description,
        tags: tags,
        customCategories: customCategories,
        createdAt: now,
        updatedAt: now,
      );
      final id = await txn.insert('decks', draft.toRow());
      return draft.copyWith(id: id);
    });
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
    await _database.transaction((txn) async {
      final rows = await txn.query(
        'decks',
        columns: ['name', 'updated_at'],
        where: 'id = ?',
        whereArgs: [deckId],
        limit: 1,
      );
      if (rows.isEmpty) return;
      final nameKey = (rows.single['name'] as String).trim().toLowerCase();
      final updatedAtMs = (rows.single['updated_at'] as num?)?.toInt() ?? 0;
      await txn.delete('decks', where: 'id = ?', whereArgs: [deckId]);
      if (nameKey.isEmpty) return;
      final tombstones = await _readTombstonesFrom(
        txn,
        deletedDecksCacheKey,
        lowercaseKeys: true,
      );
      final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
      final deletedAt = nowMs > updatedAtMs ? nowMs : updatedAtMs + 1;
      if (deletedAt > (tombstones[nameKey] ?? 0)) {
        tombstones[nameKey] = deletedAt;
        await _writeLocalCacheTo(
          txn,
          deletedDecksCacheKey,
          jsonEncode(tombstones),
        );
      }
    });
  }

  Future<Deck> _findDeckTxn(Transaction txn, int deckId) async {
    final rows = await txn.query(
      'decks',
      where: 'id = ?',
      whereArgs: [deckId],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw StateError('Deck não encontrado.');
    }
    return Deck.fromRow(rows.single);
  }

  Future<Deck> createDeckCategory(int deckId, String name) async {
    final clean = name.trim();
    if (clean.isEmpty) {
      throw ArgumentError('O nome da categoria não pode ser vazio.');
    }
    return _database.transaction((txn) async {
      final deck = await _findDeckTxn(txn, deckId);
      final duplicate = deck.customCategories.any(
        (c) => c.toLowerCase() == clean.toLowerCase(),
      );
      if (duplicate) {
        return deck;
      }
      final updated = deck.copyWith(
        customCategories: [...deck.customCategories, clean],
        updatedAt: DateTime.now().toUtc(),
      );
      await txn.update(
        'decks',
        {
          'custom_categories': jsonEncode(updated.customCategories),
          'updated_at': updated.updatedAt.toUtc().millisecondsSinceEpoch,
        },
        where: 'id = ?',
        whereArgs: [deckId],
      );
      return updated;
    });
  }

  Future<Deck> renameDeckCategory({
    required int deckId,
    required String oldName,
    required String newName,
  }) async {
    final oldClean = oldName.trim();
    final newClean = newName.trim();
    if (oldClean.isEmpty || newClean.isEmpty) {
      throw ArgumentError('Os nomes das categorias não podem ser vazios.');
    }
    if (oldClean == 'Outros') {
      throw ArgumentError('A categoria padrão "Outros" não pode ser renomeada.');
    }
    if (oldClean == newClean) {
      final current = await findDeck(deckId);
      if (current == null) throw StateError('Deck não encontrado.');
      return current;
    }
    return _database.transaction((txn) async {
      final deck = await _findDeckTxn(txn, deckId);
      final nextCustom = <String>[];
      var replacedInCustom = false;
      for (final cat in deck.customCategories) {
        if (cat == oldClean) {
          if (!nextCustom.contains(newClean)) {
            nextCustom.add(newClean);
          }
          replacedInCustom = true;
        } else if (!nextCustom.contains(cat)) {
          nextCustom.add(cat);
        }
      }
      if (!replacedInCustom && !nextCustom.contains(newClean)) {
        nextCustom.add(newClean);
      }

      final cardRows = await txn.query(
        'deck_cards',
        where: 'deck_id = ?',
        whereArgs: [deckId],
      );
      for (final row in cardRows) {
        final card = DeckCard.fromRow(row);
        final hasOldPrimary = card.primaryCategory == oldClean;
        final hasOldSecondary = card.categories.contains(oldClean);
        if (!hasOldPrimary && !hasOldSecondary) continue;
        final nextPrimary = hasOldPrimary ? newClean : card.primaryCategory;
        final nextCategories = <String>{
          nextPrimary,
          for (final cat in card.categories)
            if (cat == oldClean) newClean else cat,
        }.toList(growable: false);
        await txn.update(
          'deck_cards',
          {
            'primary_category': nextPrimary,
            'categories': jsonEncode(nextCategories),
          },
          where: 'id = ?',
          whereArgs: [card.id],
        );
      }

      final now = DateTime.now().toUtc();
      final updated = deck.copyWith(
        customCategories: nextCustom,
        updatedAt: now,
      );
      await txn.update(
        'decks',
        {
          'custom_categories': jsonEncode(updated.customCategories),
          'updated_at': now.millisecondsSinceEpoch,
        },
        where: 'id = ?',
        whereArgs: [deckId],
      );
      return updated;
    });
  }

  Future<Deck> deleteDeckCategory({
    required int deckId,
    required String categoryName,
    String fallbackCategory = 'Outros',
  }) async {
    final target = categoryName.trim();
    final fallback = fallbackCategory.trim().isEmpty
        ? 'Outros'
        : fallbackCategory.trim();
    if (target.isEmpty) {
      throw ArgumentError('Nome da categoria inválido.');
    }
    if (target == 'Outros') {
      throw ArgumentError('A categoria padrão "Outros" não pode ser excluída.');
    }
    if (fallback == target) {
      throw ArgumentError(
        'A categoria de destino não pode ser a própria categoria excluída.',
      );
    }
    return _database.transaction((txn) async {
      final deck = await _findDeckTxn(txn, deckId);
      final nextCustom = deck.customCategories
          .where((c) => c != target)
          .toList(growable: false);

      final cardRows = await txn.query(
        'deck_cards',
        where: 'deck_id = ?',
        whereArgs: [deckId],
      );
      for (final row in cardRows) {
        final card = DeckCard.fromRow(row);
        final hasTargetPrimary = card.primaryCategory == target;
        final hasTargetSecondary = card.categories.contains(target);
        if (!hasTargetPrimary && !hasTargetSecondary) continue;
        final nextPrimary = hasTargetPrimary ? fallback : card.primaryCategory;
        final nextCategories = <String>{
          nextPrimary,
          for (final cat in card.categories)
            if (cat != target) cat,
        }.toList(growable: false);
        await txn.update(
          'deck_cards',
          {
            'primary_category': nextPrimary,
            'categories': jsonEncode(nextCategories),
          },
          where: 'id = ?',
          whereArgs: [card.id],
        );
      }

      final now = DateTime.now().toUtc();
      final updated = deck.copyWith(
        customCategories: nextCustom,
        updatedAt: now,
      );
      await txn.update(
        'decks',
        {
          'custom_categories': jsonEncode(updated.customCategories),
          'updated_at': now.millisecondsSinceEpoch,
        },
        where: 'id = ?',
        whereArgs: [deckId],
      );
      return updated;
    });
  }

  Future<Deck> reorderDeckCategories({
    required int deckId,
    required List<String> orderedCategories,
  }) async {
    final cleanOrder = orderedCategories
        .map((c) => c.trim())
        .where((c) => c.isNotEmpty)
        .toSet()
        .toList(growable: false);
    return _database.transaction((txn) async {
      final deck = await _findDeckTxn(txn, deckId);
      final now = DateTime.now().toUtc();
      final updated = deck.copyWith(
        customCategories: cleanOrder,
        updatedAt: now,
      );
      await txn.update(
        'decks',
        {
          'custom_categories': jsonEncode(updated.customCategories),
          'updated_at': now.millisecondsSinceEpoch,
        },
        where: 'id = ?',
        whereArgs: [deckId],
      );
      return updated;
    });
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

  /// Returns all commander-zone cards grouped by `deck_id`.
  Future<Map<int, List<DeckCard>>> deckCommanders() async {
    final rows = await _database.query(
      'deck_cards',
      where: 'zone = ?',
      whereArgs: [DeckZone.commander.name],
      orderBy: 'id, name COLLATE NOCASE',
    );
    final grouped = <int, List<DeckCard>>{};
    for (final row in rows) {
      final card = DeckCard.fromRow(row);
      grouped.putIfAbsent(card.deckId, () => <DeckCard>[]).add(card);
    }
    return {
      for (final entry in grouped.entries)
        entry.key: List<DeckCard>.unmodifiable(entry.value),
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
      final duplicateRows = await txn.query(
        'deck_cards',
        where: 'deck_id = ? AND scryfall_id = ? AND zone = ? AND id != ?',
        whereArgs: [card.deckId, card.scryfallId, card.zone.name, card.id],
        limit: 1,
      );
      if (duplicateRows.isNotEmpty) {
        final duplicate = DeckCard.fromRow(duplicateRows.single);
        final merged = card.copyWith(
          id: duplicate.id,
          quantity: duplicate.quantity + card.quantity,
        );
        await txn.update(
          'deck_cards',
          merged.toRow()..remove('id'),
          where: 'id = ?',
          whereArgs: [duplicate.id],
        );
        await txn.delete('deck_cards', where: 'id = ?', whereArgs: [card.id]);
      } else {
        await txn.update(
          'deck_cards',
          card.toRow()..remove('id'),
          where: 'id = ?',
          whereArgs: [card.id],
        );
      }
      await txn.update(
        'decks',
        {'updated_at': DateTime.now().toUtc().millisecondsSinceEpoch},
        where: 'id = ?',
        whereArgs: [card.deckId],
      );
    });
  }

  Future<DeckCard> updateDeckCardPrint(
    int cardId, {
    required CardPrint print,
    required String language,
    required CardFinish finish,
  }) {
    if (cardId < 1) {
      throw ArgumentError.value(cardId, 'cardId', 'ID positivo obrigatório.');
    }
    final nextScryfallId = print.id.trim().toLowerCase();
    final nextSetCode = print.setCode.trim().toLowerCase();
    final nextCollectorNumber = print.collectorNumber.trim();
    final nextLanguage = language.trim().isEmpty
        ? 'en'
        : language.trim().toLowerCase();
    final nextImageUri = print.imageUri;
    final nextCardJson = jsonEncode(print.raw);

    return _database.transaction((txn) async {
      final rows = await txn.query(
        'deck_cards',
        where: 'id = ?',
        whereArgs: [cardId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StateError('Carta não encontrada no deck.');
      }
      final current = DeckCard.fromRow(rows.single);
      final duplicateRows = await txn.query(
        'deck_cards',
        where: 'deck_id = ? AND scryfall_id = ? AND zone = ? AND id != ?',
        whereArgs: [
          current.deckId,
          nextScryfallId,
          current.zone.name,
          cardId,
        ],
        limit: 1,
      );
      final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
      if (duplicateRows.isNotEmpty) {
        final duplicate = DeckCard.fromRow(duplicateRows.single);
        final merged = DeckCard(
          id: duplicate.id,
          deckId: duplicate.deckId,
          scryfallId: nextScryfallId,
          name: duplicate.name,
          setCode: nextSetCode,
          collectorNumber: nextCollectorNumber,
          language: nextLanguage,
          finish: finish,
          zone: duplicate.zone,
          quantity: duplicate.quantity + current.quantity,
          primaryCategory: duplicate.primaryCategory,
          categories: duplicate.categories,
          colorTag: duplicate.colorTag,
          imageUri: nextImageUri,
          cardJson: nextCardJson,
          note: duplicate.note,
        );
        await txn.update(
          'deck_cards',
          merged.toRow()..remove('id'),
          where: 'id = ?',
          whereArgs: [duplicate.id],
        );
        await txn.delete('deck_cards', where: 'id = ?', whereArgs: [cardId]);
        await txn.update(
          'decks',
          {'updated_at': nowMs},
          where: 'id = ?',
          whereArgs: [current.deckId],
        );
        return merged;
      }

      final updated = DeckCard(
        id: current.id,
        deckId: current.deckId,
        scryfallId: nextScryfallId,
        name: current.name,
        setCode: nextSetCode,
        collectorNumber: nextCollectorNumber,
        language: nextLanguage,
        finish: finish,
        zone: current.zone,
        quantity: current.quantity,
        primaryCategory: current.primaryCategory,
        categories: current.categories,
        colorTag: current.colorTag,
        imageUri: nextImageUri,
        cardJson: nextCardJson,
        note: current.note,
      );
      await txn.update(
        'deck_cards',
        {
          'scryfall_id': updated.scryfallId,
          'set_code': updated.setCode,
          'collector_number': updated.collectorNumber,
          'language': updated.language,
          'finish': updated.finish.name,
          'image_uri': updated.imageUri,
          'card_json': updated.cardJson,
        },
        where: 'id = ?',
        whereArgs: [cardId],
      );
      await txn.update(
        'decks',
        {'updated_at': nowMs},
        where: 'id = ?',
        whereArgs: [current.deckId],
      );
      return updated;
    });
  }

  Future<void> setDeckCardQuantity(int deckCardId, int quantity) async {
    if (deckCardId < 1 || quantity < 0) {
      throw ArgumentError('ID positivo e quantidade não negativa obrigatórios.');
    }
    await _database.transaction((txn) async {
      final rows = await txn.query(
        'deck_cards',
        columns: ['deck_id'],
        where: 'id = ?',
        whereArgs: [deckCardId],
        limit: 1,
      );
      if (rows.isEmpty) return;
      final deckId = rows.first['deck_id'] as int;
      if (quantity == 0) {
        await txn.delete(
          'deck_cards',
          where: 'id = ?',
          whereArgs: [deckCardId],
        );
      } else {
        await txn.update(
          'deck_cards',
          {'quantity': quantity},
          where: 'id = ?',
          whereArgs: [deckCardId],
        );
      }
      await txn.update(
        'decks',
        {'updated_at': DateTime.now().toUtc().millisecondsSinceEpoch},
        where: 'id = ?',
        whereArgs: [deckId],
      );
    });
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
          language: draft.language == 'und' || draft.language.trim().isEmpty
              ? (selected.language.isNotEmpty ? selected.language : 'en')
              : draft.language,
          finish: draft.finish,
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
          language: card.language,
          finish: card.finish,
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
              'language': card.language,
              'finish': card.finish.name,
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
    final deletedDecks = await _readTombstonesFrom(
      _database,
      deletedDecksCacheKey,
      lowercaseKeys: true,
    );
    return {
      'version': 1,
      'exported_at': DateTime.now().toUtc().millisecondsSinceEpoch,
      'decks': exported,
      'deleted_decks': deletedDecks,
    };
  }

  /// Importa/mescla snapshot de decks da nuvem preservando a versão mais recente por nome.
  Future<int> importDecksSnapshot(Map<String, dynamic> snapshot) {
    final rawDecks = snapshot['decks'] as List? ?? const [];
    final remoteTombstones = _parseTombstoneMap(
      snapshot['deleted_decks'],
      lowercaseKeys: true,
    );
    return _database.transaction((txn) async {
      final localTombstones = await _readTombstonesFrom(
        txn,
        deletedDecksCacheKey,
        lowercaseKeys: true,
      );
      var tombstonesChanged = false;

      for (final entry in remoteTombstones.entries) {
        final nameLower = entry.key;
        final remoteDeletedAt = entry.value;
        final matchingRows = await txn.query(
          'decks',
          where: 'name = ? COLLATE NOCASE',
          whereArgs: [nameLower],
        );
        if (matchingRows.isNotEmpty) {
          var deletedAny = false;
          for (final row in matchingRows) {
            final local = Deck.fromRow(row);
            final localUpdated = local.updatedAt.toUtc().millisecondsSinceEpoch;
            if (remoteDeletedAt > localUpdated) {
              await txn.delete('decks', where: 'id = ?', whereArgs: [local.id]);
              deletedAny = true;
            }
          }
          if (deletedAny && remoteDeletedAt > (localTombstones[nameLower] ?? 0)) {
            localTombstones[nameLower] = remoteDeletedAt;
            tombstonesChanged = true;
          }
        } else if (remoteDeletedAt > (localTombstones[nameLower] ?? 0)) {
          localTombstones[nameLower] = remoteDeletedAt;
          tombstonesChanged = true;
        }
      }

      var imported = 0;
      for (final item in rawDecks) {
        if (item is! Map) continue;
        final map = item.cast<String, dynamic>();
        final name = (map['name'] as String? ?? '').trim();
        if (name.isEmpty) continue;
        final nameLower = name.toLowerCase();
        final remoteUpdated = (map['updated_at'] as num?)?.toInt() ?? 0;
        final tombstoneMs = localTombstones[nameLower];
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
          if (tombstoneMs != null && tombstoneMs > remoteUpdated) {
            continue;
          }
          if (remoteUpdated <= local.updatedAt.toUtc().millisecondsSinceEpoch) {
            continue;
          }
          if (tombstoneMs != null && remoteUpdated > tombstoneMs) {
            localTombstones.remove(nameLower);
            tombstonesChanged = true;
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
          if (tombstoneMs != null && tombstoneMs > remoteUpdated) {
            continue;
          }
          if (tombstoneMs != null && remoteUpdated > tombstoneMs) {
            localTombstones.remove(nameLower);
            tombstonesChanged = true;
          }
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
            'updated_at': remoteUpdated > 0
                ? remoteUpdated
                : DateTime.now().toUtc().millisecondsSinceEpoch,
          });
        }
        final cards = map['cards'] as List? ?? const [];
        for (final rawCard in cards) {
          if (rawCard is! Map) continue;
          final c = rawCard.cast<String, dynamic>();
          final rawLanguage = (c['language'] as String? ?? 'en')
              .trim()
              .toLowerCase();
          final language = rawLanguage.isEmpty ? 'en' : rawLanguage;
          final finish = CardFinish.values.firstWhere(
            (f) => f.name == (c['finish'] as String? ?? 'nonfoil').trim(),
            orElse: () => CardFinish.nonfoil,
          ).name;
          await txn.insert('deck_cards', {
            'deck_id': deckId,
            'scryfall_id': c['scryfall_id'] as String,
            'name': c['name'] as String,
            'set_code': c['set_code'] as String? ?? '',
            'collector_number': c['collector_number'] as String? ?? '',
            'language': language,
            'finish': finish,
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
      if (tombstonesChanged) {
        await _writeLocalCacheTo(
          txn,
          deletedDecksCacheKey,
          jsonEncode(localTombstones),
        );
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

  Future<MatchRecord> saveMatch(MatchRecord match) {
    return _database.transaction((txn) async {
      var nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
      final playedKey = match.playedAt.toUtc().millisecondsSinceEpoch.toString();
      final tombstones = await _readTombstonesFrom(txn, deletedMatchesCacheKey);
      final prevDeleted = tombstones.remove(playedKey);
      if (prevDeleted != null) {
        if (nowMs <= prevDeleted) {
          nowMs = prevDeleted + 1;
        }
        await _writeLocalCacheTo(
          txn,
          deletedMatchesCacheKey,
          jsonEncode(tombstones),
        );
      }
      if (match.id != null) {
        final rows = await txn.query(
          'matches',
          columns: ['updated_at'],
          where: 'id = ?',
          whereArgs: [match.id],
          limit: 1,
        );
        if (rows.isNotEmpty) {
          final prevUpdated = (rows.single['updated_at'] as num?)?.toInt() ?? 0;
          if (nowMs <= prevUpdated) {
            nowMs = prevUpdated + 1;
          }
        }
      }
      final clean = match.copyWith(
        updatedAt: DateTime.fromMillisecondsSinceEpoch(nowMs, isUtc: true),
      );
      if (clean.id == null) {
        final id = await txn.insert('matches', clean.toRow());
        return clean.copyWith(id: id);
      }
      await txn.update(
        'matches',
        clean.toRow()..remove('id'),
        where: 'id = ?',
        whereArgs: [clean.id],
      );
      return clean;
    });
  }

  Future<List<MatchRecord>> matches() async {
    final rows = await _database.query(
      'matches',
      orderBy: 'played_at DESC, id DESC',
    );
    return rows.map(MatchRecord.fromRow).toList(growable: false);
  }

  Future<void> deleteMatch(int id) async {
    await _database.transaction((txn) async {
      final rows = await txn.query(
        'matches',
        columns: ['played_at', 'updated_at'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (rows.isEmpty) return;
      final playedAtMs = (rows.single['played_at'] as num?)?.toInt();
      final updatedAtMs = (rows.single['updated_at'] as num?)?.toInt() ?? 0;
      await txn.delete('matches', where: 'id = ?', whereArgs: [id]);
      if (playedAtMs == null || playedAtMs < 0) return;
      final tombstones = await _readTombstonesFrom(txn, deletedMatchesCacheKey);
      final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
      final deletedAt = nowMs > updatedAtMs ? nowMs : updatedAtMs + 1;
      final key = playedAtMs.toString();
      if (deletedAt > (tombstones[key] ?? 0)) {
        tombstones[key] = deletedAt;
        await _writeLocalCacheTo(
          txn,
          deletedMatchesCacheKey,
          jsonEncode(tombstones),
        );
      }
    });
  }

  Future<void> updateMatchNotes(int matchId, String notes) async {
    await _database.transaction((txn) async {
      final rows = await txn.query(
        'matches',
        columns: ['updated_at'],
        where: 'id = ?',
        whereArgs: [matchId],
        limit: 1,
      );
      if (rows.isEmpty) return;
      final prevUpdatedAt = (rows.single['updated_at'] as num?)?.toInt() ?? 0;
      final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
      final nextUpdatedAt = nowMs > prevUpdatedAt ? nowMs : prevUpdatedAt + 1;
      await txn.update(
        'matches',
        {'notes': notes, 'updated_at': nextUpdatedAt},
        where: 'id = ?',
        whereArgs: [matchId],
      );
    });
  }

  Future<Map<String, dynamic>> exportHistorySnapshot() async {
    final revs = await deckRevisions();
    final allMatches = await matches();
    final deletedMatches = await _readTombstonesFrom(
      _database,
      deletedMatchesCacheKey,
    );
    final achievementsEntry = await readCache(achievementsCacheKey);
    final unlocked = decodeUnlockedAchievementsEntry(achievementsEntry);
    final deckEventsEntry = await readCache(DeckHistoryStore.cacheKey);
    final deckEvents = DeckHistoryStore.decodeList(deckEventsEntry?.body);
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
      'deck_events': [for (final e in deckEvents) e.toJson()],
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
      'deleted_matches': deletedMatches,
      'achievements': {
        for (final entry in unlocked.entries)
          entry.key: entry.value.toUtc().millisecondsSinceEpoch,
      },
    };
  }

  Future<int> importHistorySnapshot(Map<String, dynamic> snapshot) {
    final rawRevs = snapshot['revisions'] as List? ?? const [];
    final rawMatches = snapshot['matches'] as List? ?? const [];
    final incomingDeckEvents = DeckHistoryStore.parseSnapshotEvents(
      snapshot['deck_events'],
    );
    final remoteTombstones = _parseTombstoneMap(snapshot['deleted_matches']);
    final remoteAchievements = _parseAchievementsMap(snapshot['achievements']);
    return _database.transaction((txn) async {
      final localTombstones = await _readTombstonesFrom(
        txn,
        deletedMatchesCacheKey,
      );
      var tombstonesChanged = false;

      for (final entry in remoteTombstones.entries) {
        final playedAtStr = entry.key;
        final playedAtInt = int.tryParse(playedAtStr);
        if (playedAtInt == null) continue;
        final remoteDeletedAt = entry.value;
        final existingRows = await txn.query(
          'matches',
          columns: ['id', 'updated_at'],
          where: 'played_at = ?',
          whereArgs: [playedAtInt],
        );
        if (existingRows.isNotEmpty) {
          var deletedAny = false;
          for (final row in existingRows) {
            final localUpdated = (row['updated_at'] as num?)?.toInt() ?? 0;
            if (remoteDeletedAt > localUpdated) {
              await txn.delete(
                'matches',
                where: 'id = ?',
                whereArgs: [row['id']],
              );
              deletedAny = true;
            }
          }
          if (deletedAny &&
              remoteDeletedAt > (localTombstones[playedAtStr] ?? 0)) {
            localTombstones[playedAtStr] = remoteDeletedAt;
            tombstonesChanged = true;
          }
        } else if (remoteDeletedAt > (localTombstones[playedAtStr] ?? 0)) {
          localTombstones[playedAtStr] = remoteDeletedAt;
          tombstonesChanged = true;
        }
      }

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
        final playedAtStr = playedAt.toString();
        final remoteUpdated = (m['updated_at'] as num?)?.toInt() ?? 0;
        final tombstoneMs = localTombstones[playedAtStr];
        final existing = await txn.query(
          'matches',
          columns: ['id', 'notes', 'updated_at'],
          where: 'played_at = ?',
          whereArgs: [playedAt],
          limit: 1,
        );
        if (existing.isNotEmpty) {
          if (tombstoneMs != null && tombstoneMs > remoteUpdated) {
            continue;
          }
          final localUpdated =
              (existing.single['updated_at'] as num?)?.toInt() ?? 0;
          if (remoteUpdated > localUpdated) {
            final nextNotes = m.containsKey('notes')
                ? (m['notes'] as String? ?? '')
                : (existing.single['notes'] as String? ?? '');
            await txn.update(
              'matches',
              {'notes': nextNotes, 'updated_at': remoteUpdated},
              where: 'id = ?',
              whereArgs: [existing.single['id']],
            );
            imported += 1;
          }
          continue;
        }
        if (tombstoneMs != null && tombstoneMs > remoteUpdated) {
          continue;
        }
        if (tombstoneMs != null && remoteUpdated > tombstoneMs) {
          localTombstones.remove(playedAtStr);
          tombstonesChanged = true;
        }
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
          'updated_at': remoteUpdated > 0
              ? remoteUpdated
              : DateTime.now().toUtc().millisecondsSinceEpoch,
        });
        imported += 1;
      }

      if (tombstonesChanged) {
        await _writeLocalCacheTo(
          txn,
          deletedMatchesCacheKey,
          jsonEncode(localTombstones),
        );
      }

      if (remoteAchievements.isNotEmpty) {
        final localAchievementsEntry = await _readCacheFrom(
          txn,
          achievementsCacheKey,
        );
        final mergedAchievements = decodeUnlockedAchievementsEntry(
          localAchievementsEntry,
        );
        var achievementsChanged = false;
        for (final entry in remoteAchievements.entries) {
          final existing = mergedAchievements[entry.key];
          if (existing == null || entry.value.isBefore(existing)) {
            mergedAchievements[entry.key] = entry.value;
            achievementsChanged = true;
          }
        }
        if (achievementsChanged) {
          await _writeLocalCacheTo(
            txn,
            achievementsCacheKey,
            jsonEncode({
              for (final e in mergedAchievements.entries)
                e.key: e.value.toUtc().millisecondsSinceEpoch,
            }),
          );
        }
      }

      if (incomingDeckEvents.isNotEmpty) {
        final localEventsEntry = await _readCacheFrom(
          txn,
          DeckHistoryStore.cacheKey,
        );
        final localEvents = DeckHistoryStore.decodeList(localEventsEntry?.body);
        final mergedEvents = DeckHistoryStore.mergeLists(
          localEvents,
          incomingDeckEvents,
        );
        if (mergedEvents.length != localEvents.length) {
          await _writeLocalCacheTo(
            txn,
            DeckHistoryStore.cacheKey,
            DeckHistoryStore.encodeList(mergedEvents),
          );
        }
      }

      return imported;
    });
  }

  /// Exporta todas as pastas (collections) e cartas da coleção para sincronização.
  Future<Map<String, dynamic>> exportCollectionSnapshot() async {
    final folderRows = await _database.query('collections', orderBy: 'id ASC');
    final idToName = <int, String>{};
    final exportedFolders = <Map<String, dynamic>>[];
    for (final row in folderRows) {
      final id = row['id'] as int;
      final name = row['name'] as String;
      idToName[id] = name;
      exportedFolders.add({'name': name});
    }
    final updatedMap = await _readTombstonesFrom(
      _database,
      cardUpdatedAtCacheKey,
      lowercaseKeys: true,
    );
    final deletedCards = await _readTombstonesFrom(
      _database,
      deletedCardsCacheKey,
      lowercaseKeys: true,
    );
    final cardRows = await _database.query('collection', orderBy: 'id ASC');
    final exportedCards = <Map<String, dynamic>>[];
    for (final row in cardRows) {
      final collectionId = row['collection_id'] as int? ?? 1;
      final collectionName = idToName[collectionId] ?? 'Minha coleção';
      final scryfallId = row['scryfall_id'] as String;
      final language = row['language'] as String;
      final finish = row['finish'] as String;
      final condition = row['condition'] as String? ?? 'unspecified';
      final dateAdded = row['date_added'] as int;
      final key = _cardNaturalKey(
        collectionName: collectionName,
        scryfallId: scryfallId,
        language: language,
        finish: finish,
        condition: condition,
      );
      exportedCards.add({
        'collection_name': collectionName,
        'scryfall_id': scryfallId,
        'name': row['name'] as String,
        'set_name': row['set_name'] as String,
        'set_code': row['set_code'] as String,
        'collector_number': row['collector_number'] as String,
        'language': language,
        'finish': finish,
        'quantity': row['quantity'] as int,
        'condition': condition,
        'image_uri': row['image_uri'] as String?,
        'date_added': dateAdded,
        'updated_at': updatedMap[key] ?? dateAdded,
        'card_json': row['card_json'] as String?,
        'price_date': row['price_date'] as int?,
      });
    }
    return {
      'version': 1,
      'exported_at': DateTime.now().toUtc().millisecondsSinceEpoch,
      'collections': exportedFolders,
      'cards': exportedCards,
      'deleted_cards': deletedCards,
    };
  }

  /// Importa/mescla pastas e cartas da coleção da nuvem sem duplicar entradas.
  Future<int> importCollectionSnapshot(Map<String, dynamic> snapshot) {
    final rawFolders = snapshot['collections'] as List? ?? const [];
    final rawCards = snapshot['cards'] as List? ?? const [];
    final remoteTombstones = _parseTombstoneMap(
      snapshot['deleted_cards'],
      lowercaseKeys: true,
    );
    return _database.transaction((txn) async {
      final localTombstones = await _readTombstonesFrom(
        txn,
        deletedCardsCacheKey,
        lowercaseKeys: true,
      );
      final localUpdated = await _readTombstonesFrom(
        txn,
        cardUpdatedAtCacheKey,
        lowercaseKeys: true,
      );
      final idToName = <int, String>{};
      final nameToId = <String, int>{};
      final existingFolders = await txn.query('collections');
      for (final row in existingFolders) {
        final id = row['id'] as int;
        final name = (row['name'] as String).trim();
        idToName[id] = name.isEmpty ? 'Minha coleção' : name;
        nameToId[name.toLowerCase()] = id;
      }

      final survivingLocalKeys = <String>{};
      final existingCollectionRows = await txn.query('collection');
      for (final row in existingCollectionRows) {
        final colId = row['collection_id'] as int? ?? 1;
        final key = _cardNaturalKey(
          collectionName: idToName[colId] ?? 'Minha coleção',
          scryfallId: row['scryfall_id'] as String? ?? '',
          language: row['language'] as String? ?? 'en',
          finish: row['finish'] as String? ?? 'nonfoil',
          condition: row['condition'] as String? ?? 'unspecified',
        );
        final localTs =
            localUpdated[key] ?? ((row['date_added'] as num?)?.toInt() ?? 0);
        final remoteDeletedAt = remoteTombstones[key];
        if (remoteDeletedAt != null && remoteDeletedAt > localTs) {
          await txn.delete(
            'collection',
            where: 'id = ?',
            whereArgs: [row['id']],
          );
          localUpdated.remove(key);
          if (remoteDeletedAt > (localTombstones[key] ?? 0)) {
            localTombstones[key] = remoteDeletedAt;
          }
        } else {
          survivingLocalKeys.add(key);
        }
      }
      for (final entry in remoteTombstones.entries) {
        if (survivingLocalKeys.contains(entry.key)) continue;
        if (entry.value > (localTombstones[entry.key] ?? 0)) {
          localTombstones[entry.key] = entry.value;
        }
      }

      Future<int> ensureFolder(String rawName) async {
        final clean = rawName.trim().isEmpty ? 'Minha coleção' : rawName.trim();
        final key = clean.toLowerCase();
        final existingId = nameToId[key];
        if (existingId != null) return existingId;
        final id = await txn.insert('collections', {'name': clean});
        nameToId[key] = id;
        idToName[id] = clean;
        return id;
      }

      for (final item in rawFolders) {
        if (item is! Map) continue;
        final name = (item['name'] as String? ?? '').trim();
        if (name.isNotEmpty) {
          await ensureFolder(name);
        }
      }

      var synced = 0;
      for (final item in rawCards) {
        if (item is! Map) continue;
        final map = item.cast<String, dynamic>();
        final scryfallId = (map['scryfall_id'] as String? ?? '').trim();
        if (scryfallId.isEmpty) continue;
        final rawFolderName = (map['collection_name'] as String? ?? '').trim();
        final folderName =
            rawFolderName.isEmpty ? 'Minha coleção' : rawFolderName;
        final folderId = await ensureFolder(folderName);
        final rawLanguage = (map['language'] as String? ?? 'en').trim();
        final language = rawLanguage.isEmpty ? 'en' : rawLanguage;
        final rawFinish =
            (map['finish'] as String? ?? 'nonfoil').trim().toLowerCase();
        final finish = switch (rawFinish) {
          'foil' || 'etched' => rawFinish,
          _ => 'nonfoil',
        };
        final foil = finish == 'nonfoil' ? 0 : 1;
        final rawCondition =
            (map['condition'] as String? ?? 'unspecified').trim().toLowerCase();
        final condition = switch (rawCondition) {
          'nm' || 'lp' || 'mp' || 'hp' || 'dmg' => rawCondition,
          _ => 'unspecified',
        };
        final quantity = ((map['quantity'] as num?)?.toInt() ?? 1).clamp(
          1,
          9999,
        );
        final dateAdded =
            (map['date_added'] as num?)?.toInt() ??
            DateTime.now().toUtc().millisecondsSinceEpoch;
        final remoteUpdated =
            (map['updated_at'] as num?)?.toInt() ?? dateAdded;
        final key = _cardNaturalKey(
          collectionName: folderName,
          scryfallId: scryfallId,
          language: language,
          finish: finish,
          condition: condition,
        );
        final tombstoneMs = localTombstones[key] ?? 0;
        if (tombstoneMs >= remoteUpdated) continue;
        if (tombstoneMs > 0 && remoteUpdated > tombstoneMs) {
          localTombstones.remove(key);
        }

        final imageUri = map['image_uri'] as String?;
        final cardJson = map['card_json'] as String?;
        final priceDate = (map['price_date'] as num?)?.toInt();

        final existing = await txn.query(
          'collection',
          where:
              'collection_id = ? AND scryfall_id = ? AND language = ? AND finish = ? AND condition = ?',
          whereArgs: [folderId, scryfallId, language, finish, condition],
          limit: 1,
        );
        if (existing.isEmpty) {
          await txn.insert('collection', {
            'collection_id': folderId,
            'scryfall_id': scryfallId,
            'name': (map['name'] as String? ?? 'Carta').trim(),
            'set_name': (map['set_name'] as String? ?? '').trim(),
            'set_code': (map['set_code'] as String? ?? '').trim(),
            'collector_number': (map['collector_number'] as String? ?? '')
                .trim(),
            'language': language,
            'foil': foil,
            'finish': finish,
            'quantity': quantity,
            'condition': condition,
            'image_uri': imageUri,
            'date_added': dateAdded,
            'card_json': cardJson,
            'price_date': priceDate,
          });
          localUpdated[key] = remoteUpdated;
          synced += 1;
        } else {
          final row = existing.single;
          final localQty = row['quantity'] as int? ?? 1;
          final localDate = row['date_added'] as int? ?? 0;
          final localTs = localUpdated[key] ?? localDate;
          final int nextQty;
          if (remoteUpdated > localTs) {
            nextQty = quantity;
            localUpdated[key] = remoteUpdated;
          } else if (localTs > remoteUpdated) {
            nextQty = localQty;
          } else {
            nextQty = quantity > localQty ? quantity : localQty;
          }
          final nextDate = dateAdded > localDate ? dateAdded : localDate;
          await txn.update(
            'collection',
            {
              'quantity': nextQty,
              'date_added': nextDate,
              'image_uri': row['image_uri'] ?? imageUri,
              'card_json': row['card_json'] ?? cardJson,
              'price_date': row['price_date'] ?? priceDate,
            },
            where: 'id = ?',
            whereArgs: [row['id']],
          );
          synced += 1;
        }
      }
      await _writeLocalCacheTo(
        txn,
        deletedCardsCacheKey,
        jsonEncode(localTombstones),
      );
      await _writeLocalCacheTo(
        txn,
        cardUpdatedAtCacheKey,
        jsonEncode(localUpdated),
      );
      return synced;
    });
  }

  String _cardNaturalKey({
    required String collectionName,
    required String scryfallId,
    required String language,
    required String finish,
    required String condition,
  }) => buildCollectionCardNaturalKey(
    collectionName: collectionName,
    scryfallId: scryfallId,
    language: language,
    finish: finish,
    condition: condition,
  );

  int _nextCardTimestamp(
    int currentUpdated,
    int currentDeleted,
    int dateAddedMs, {
    bool strictAfterDateAdded = false,
  }) => nextMonotonicCardTimestamp(
    currentUpdated,
    currentDeleted,
    dateAddedMs,
    strictAfterDateAdded: strictAfterDateAdded,
  );

  Future<CacheEntry?> _readCacheFrom(DatabaseExecutor db, String key) async {
    final rows = await db.query(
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

  Future<void> _writeLocalCacheTo(
    DatabaseExecutor db,
    String key,
    String body,
  ) async {
    await db.insert(
      'api_cache',
      {
        'key': key,
        'body': body,
        'expires_at': DateTime.utc(2099).millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<Map<String, int>> _readTombstonesFrom(
    DatabaseExecutor db,
    String key, {
    bool lowercaseKeys = false,
  }) async {
    final entry = await _readCacheFrom(db, key);
    if (entry == null || entry.body.trim().isEmpty) return <String, int>{};
    try {
      return _parseTombstoneMap(
        jsonDecode(entry.body),
        lowercaseKeys: lowercaseKeys,
      );
    } catch (_) {
      return <String, int>{};
    }
  }

  Map<String, int> _parseTombstoneMap(
    Object? raw, {
    bool lowercaseKeys = false,
  }) => parseSyncTombstoneMap(raw, lowercaseKeys: lowercaseKeys);

  Map<String, DateTime> _parseAchievementsMap(Object? raw) =>
      parseSyncAchievementsMap(raw);

  @override
  Future<CacheEntry?> readCache(String key) => _readCacheFrom(_database, key);

  /// Reads multiple cache entries in one SQLite query to avoid sequential FFI round-trips.
  static Future<Map<String, CacheEntry>> readCacheBatch(
    CollectionStore store,
    List<String> keys,
  ) async {
    if (keys.isEmpty) return const {};
    final placeholders = List.filled(keys.length, '?').join(',');
    final rows = await store._database.query(
      'api_cache',
      where: 'key IN ($placeholders)',
      whereArgs: keys,
    );
    return {
      for (final row in rows)
        row['key'] as String: CacheEntry(
          row['body'] as String,
          DateTime.fromMillisecondsSinceEpoch(
            row['expires_at'] as int,
            isUtc: true,
          ),
        ),
    };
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
