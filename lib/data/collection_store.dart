import 'dart:collection';
import 'dart:convert';
import 'dart:async';
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';

import '../domain/collection_card.dart';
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
