import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import '../domain/achievements.dart';
import '../domain/card_print.dart';
import '../domain/collection_card.dart';
import '../domain/deck.dart';
import '../domain/deck_categorizer.dart';
import '../domain/deck_history_event.dart';
import '../domain/match_record.dart';
import '../domain/named_collection.dart';
import '../domain/scan_draft.dart';
import 'api_cache.dart';
import 'collection_sync_codec.dart';

enum _WebDomain {
  meta('v2:meta'),
  collection('v2:collection'),
  decks('v2:decks'),
  matches('v2:matches'),
  drafts('v2:scan_drafts'),
  apiCache('v2:api_cache');

  const _WebDomain(this.storageKey);
  final String storageKey;
}

/// Implementação web do [CollectionStore] com persistência em IndexedDB
/// (e fallback automático para localStorage / memória).
class CollectionStore implements ApiCache {
  CollectionStore._(this._persistence);

  static const deletedDecksCacheKey = 'mtg-local:deleted_decks';
  static const deletedMatchesCacheKey = 'mtg-local:deleted_matches';
  static const deletedCardsCacheKey = 'mtg-local:deleted_cards';
  static const cardUpdatedAtCacheKey = 'mtg-local:collection_card_updated_at';
  static const _storageKey = 'mtg_vault_web_store_v1';
  static const _idbName = 'mtg_vault_web_v1';
  static const _idbStore = 'kv';
  static const _maxPersistedApiCacheEntries = 256;
  static const _maxPersistedApiCacheEntryBytes = 256 * 1024;
  static const _maxPersistedApiCacheTotalBytes = 4 * 1024 * 1024;

  final _WebPersistence _persistence;
  final _ephemeralCache = LinkedHashMap<String, CacheEntry>();
  final _ephemeralSizes = LinkedHashMap<String, int>();
  int _ephemeralBytes = 0;

  int _nextCollectionId = 2;
  int _nextCardId = 1;
  int _nextDeckId = 1;
  int _nextDeckCardId = 1;
  int _nextRevisionId = 1;
  int _nextMatchId = 1;

  final List<NamedCollection> _collections = [
    const NamedCollection(1, 'Minha coleção'),
  ];
  final List<CollectionCard> _cards = [];
  final List<Deck> _decks = [];
  final List<DeckCard> _deckCards = [];
  final List<DeckRevision> _revisions = [];
  final List<MatchRecord> _matches = [];
  final Map<String, _StoredDraft> _drafts = {};
  final Map<String, CacheEntry> _localPrefs = {};

  Future<void> _persistTail = Future.value();
  bool _closed = false;

  static Future<CollectionStore> open({String? databasePath}) async {
    final persistence = await _WebPersistence.open(
      dbName: _idbName,
      storeName: _idbStore,
      storageKey: _storageKey,
    );
    final store = CollectionStore._(persistence);
    final batch = await persistence.readBatch([
      for (final d in _WebDomain.values) d.storageKey,
    ]);
    if (batch.containsKey(_WebDomain.meta.storageKey)) {
      store._hydrateV2(batch);
    } else {
      final legacyRaw = await persistence.readLegacy();
      if (legacyRaw != null && legacyRaw.isNotEmpty) {
        if (store._hydrateLegacy(legacyRaw)) {
          await store._flush();
        }
      }
    }
    return store;
  }

  bool _hydrateLegacy(String raw) {
    try {
      final data = jsonDecode(raw);
      if (data is! Map) return false;
      final map = data.cast<String, dynamic>();
      _hydrateMetaMap(map);
      _hydrateCollectionMap(map);
      _hydrateDecksMap(map);
      _hydrateMatchesMap(map);
      _hydrateDraftsMap(map);
      return true;
    } catch (_) {
      // Preserva estado limpo caso haja JSON corrompido no navegador.
      return false;
    }
  }

  void _hydrateV2(Map<String, String> batch) {
    void hydrateKey(
      _WebDomain domain,
      void Function(Map<String, dynamic>) fn,
    ) {
      final raw = batch[domain.storageKey];
      if (raw == null || raw.isEmpty) return;
      try {
        final data = jsonDecode(raw);
        if (data is Map) {
          fn(data.cast<String, dynamic>());
        }
      } catch (_) {
        // Ignora partição corrompida isoladamente sem perder os demais domínios.
      }
    }

    hydrateKey(_WebDomain.meta, _hydrateMetaMap);
    hydrateKey(_WebDomain.collection, _hydrateCollectionMap);
    hydrateKey(_WebDomain.decks, _hydrateDecksMap);
    hydrateKey(_WebDomain.matches, _hydrateMatchesMap);
    hydrateKey(_WebDomain.drafts, _hydrateDraftsMap);
    hydrateKey(_WebDomain.apiCache, _hydrateApiCacheMap);
  }

  void _hydrateMetaMap(Map<String, dynamic> map) {
    _nextCollectionId = (map['next_collection_id'] as num?)?.toInt() ?? 2;
    _nextCardId = (map['next_card_id'] as num?)?.toInt() ?? 1;
    _nextDeckId = (map['next_deck_id'] as num?)?.toInt() ?? 1;
    _nextDeckCardId = (map['next_deck_card_id'] as num?)?.toInt() ?? 1;
    _nextRevisionId = (map['next_revision_id'] as num?)?.toInt() ?? 1;
    _nextMatchId = (map['next_match_id'] as num?)?.toInt() ?? 1;

    final rawCols = map['collections'] as List?;
    if (rawCols != null && rawCols.isNotEmpty) {
      _collections
        ..clear()
        ..addAll(
          rawCols.whereType<Map>().map(
            (r) => NamedCollection.fromRow(r.cast<String, Object?>()),
          ),
        );
    }
    if (!_collections.any((c) => c.id == 1)) {
      _collections.insert(0, const NamedCollection(1, 'Minha coleção'));
    }
    for (final c in _collections) {
      if (c.id >= _nextCollectionId) _nextCollectionId = c.id + 1;
    }

    final rawPrefs = map['local_prefs'] as Map? ?? const {};
    _localPrefs.clear();
    for (final entry in rawPrefs.entries) {
      if (entry.value is! Map) continue;
      final v = (entry.value as Map).cast<String, dynamic>();
      final body = v['body'] as String?;
      final exp = (v['expires_at'] as num?)?.toInt();
      if (body == null || exp == null) continue;
      _localPrefs[entry.key.toString()] = CacheEntry(
        body,
        DateTime.fromMillisecondsSinceEpoch(exp, isUtc: true),
      );
    }
  }

  void _hydrateCollectionMap(Map<String, dynamic> map) {
    final rawCards = map['collection'] as List? ?? const [];
    _cards
      ..clear()
      ..addAll(
        rawCards.whereType<Map>().map(
          (r) => CollectionCard.fromRow(r.cast<String, Object?>()),
        ),
      );
    for (final c in _cards) {
      if (c.id != null && c.id! >= _nextCardId) _nextCardId = c.id! + 1;
    }
  }

  void _hydrateDecksMap(Map<String, dynamic> map) {
    final rawDecks = map['decks'] as List? ?? const [];
    _decks
      ..clear()
      ..addAll(
        rawDecks.whereType<Map>().map(
          (r) => Deck.fromRow(r.cast<String, Object?>()),
        ),
      );
    for (final d in _decks) {
      if (d.id != null && d.id! >= _nextDeckId) _nextDeckId = d.id! + 1;
    }

    final rawDeckCards = map['deck_cards'] as List? ?? const [];
    _deckCards
      ..clear()
      ..addAll(
        rawDeckCards.whereType<Map>().map(
          (r) => DeckCard.fromRow(r.cast<String, Object?>()),
        ),
      );
    for (final c in _deckCards) {
      if (c.id != null && c.id! >= _nextDeckCardId) {
        _nextDeckCardId = c.id! + 1;
      }
    }

    final rawRevs = map['deck_revisions'] as List? ?? const [];
    _revisions
      ..clear()
      ..addAll(
        rawRevs.whereType<Map>().map(
          (r) => DeckRevision.fromRow(r.cast<String, Object?>()),
        ),
      );
    for (final r in _revisions) {
      if (r.id != null && r.id! >= _nextRevisionId) {
        _nextRevisionId = r.id! + 1;
      }
    }
  }

  void _hydrateMatchesMap(Map<String, dynamic> map) {
    final rawMatches = map['matches'] as List? ?? const [];
    _matches
      ..clear()
      ..addAll(
        rawMatches.whereType<Map>().map(
          (r) => MatchRecord.fromRow(r.cast<String, Object?>()),
        ),
      );
    for (final m in _matches) {
      if (m.id != null && m.id! >= _nextMatchId) _nextMatchId = m.id! + 1;
    }
  }

  void _hydrateDraftsMap(Map<String, dynamic> map) {
    final rawDrafts = map['scan_drafts'] as List? ?? const [];
    _drafts.clear();
    for (final item in rawDrafts) {
      if (item is! Map) continue;
      final m = item.cast<String, dynamic>();
      final id = m['id'] as String?;
      final body = m['body'] as String?;
      if (id == null || body == null) continue;
      final photoB64 = m['photo_b64'] as String?;
      _drafts[id] = _StoredDraft(
        id: id,
        body: body,
        photo: photoB64 == null ? null : base64Decode(photoB64),
      );
    }
  }

  void _hydrateApiCacheMap(Map<String, dynamic> map) {
    final rawEntries = map['api_cache'] as List? ?? const [];
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    _ephemeralCache.clear();
    _ephemeralSizes.clear();
    _ephemeralBytes = 0;
    for (final item in rawEntries) {
      if (item is! Map) continue;
      final m = item.cast<String, dynamic>();
      final key = m['key'] as String?;
      final body = m['body'] as String?;
      final expMs = (m['expires_at'] as num?)?.toInt();
      if (key == null || key.isEmpty || body == null || expMs == null) continue;
      if (expMs <= nowMs) continue;
      final size = utf8.encode(body).length;
      if (size > 32 * 1024 * 1024) continue;
      _ephemeralBytes -= _ephemeralSizes.remove(key) ?? 0;
      _ephemeralCache.remove(key);
      _ephemeralSizes[key] = size;
      _ephemeralCache[key] = CacheEntry(
        body,
        DateTime.fromMillisecondsSinceEpoch(expMs, isUtc: true),
      );
      _ephemeralBytes += size;
    }
    while (_ephemeralSizes.length > 512 || _ephemeralBytes > 32 * 1024 * 1024) {
      final oldest = _ephemeralSizes.keys.first;
      _ephemeralBytes -= _ephemeralSizes.remove(oldest)!;
      _ephemeralCache.remove(oldest);
    }
  }

  String _serializeDomain(_WebDomain domain) {
    switch (domain) {
      case _WebDomain.meta:
        return jsonEncode({
          'version': 2,
          'next_collection_id': _nextCollectionId,
          'next_card_id': _nextCardId,
          'next_deck_id': _nextDeckId,
          'next_deck_card_id': _nextDeckCardId,
          'next_revision_id': _nextRevisionId,
          'next_match_id': _nextMatchId,
          'collections': [
            for (final c in _collections) {'id': c.id, 'name': c.name},
          ],
          'local_prefs': {
            for (final e in _localPrefs.entries)
              e.key: {
                'body': e.value.body,
                'expires_at': e.value.expiresAt.toUtc().millisecondsSinceEpoch,
              },
          },
        });
      case _WebDomain.collection:
        return jsonEncode({
          'collection': [for (final c in _cards) c.toRow()],
        });
      case _WebDomain.decks:
        return jsonEncode({
          'decks': [for (final d in _decks) d.toRow()],
          'deck_cards': [for (final dc in _deckCards) dc.toRow()],
          'deck_revisions': [for (final r in _revisions) r.toRow()],
        });
      case _WebDomain.matches:
        return jsonEncode({
          'matches': [for (final m in _matches) m.toRow()],
        });
      case _WebDomain.drafts:
        return jsonEncode({
          'scan_drafts': [
            for (final d in _drafts.values)
              {
                'id': d.id,
                'body': d.body,
                if (d.photo != null) 'photo_b64': base64Encode(d.photo!),
              },
          ],
        });
      case _WebDomain.apiCache:
        final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
        final selected = <Map<String, Object>>[];
        var totalBytes = 0;
        for (final entry
            in _ephemeralCache.entries.toList(growable: false).reversed) {
          if (selected.length >= _maxPersistedApiCacheEntries) break;
          final expMs = entry.value.expiresAt.toUtc().millisecondsSinceEpoch;
          if (expMs <= nowMs) continue;
          final size =
              _ephemeralSizes[entry.key] ?? utf8.encode(entry.value.body).length;
          if (size > _maxPersistedApiCacheEntryBytes) continue;
          if (totalBytes + size > _maxPersistedApiCacheTotalBytes) continue;
          totalBytes += size;
          selected.add({
            'key': entry.key,
            'body': entry.value.body,
            'expires_at': expMs,
          });
        }
        return jsonEncode({
          'api_cache': selected.reversed.toList(growable: false),
        });
    }
  }

  Future<void> _flush([Set<_WebDomain>? domains]) {
    if (_closed) return Future.value();
    final targetDomains = domains ?? Set<_WebDomain>.from(_WebDomain.values);
    if (targetDomains.isEmpty) return Future.value();
    final entries = <String, String>{
      for (final domain in targetDomains)
        domain.storageKey: _serializeDomain(domain),
    };
    final prev = _persistTail;
    final done = Completer<void>();
    _persistTail = done.future;
    return prev.then((_) => _persistence.writeBatch(entries)).whenComplete(() {
      if (!done.isCompleted) done.complete();
    });
  }

  Future<CollectionCard> add(CollectionCard card) async {
    final result = _addSync(card);
    await _flush(const {_WebDomain.meta, _WebDomain.collection});
    return result;
  }

  CollectionCard _addSync(CollectionCard card, {int? collectionId}) {
    final destination = collectionId ?? card.collectionId;
    final folderName = _collections
        .firstWhere(
          (c) => c.id == destination,
          orElse: () => const NamedCollection(1, 'Minha coleção'),
        )
        .name;
    final key = _cardNaturalKey(
      collectionName: folderName,
      scryfallId: card.scryfallId,
      language: card.language,
      finish: card.finish.name,
      condition: card.condition.name,
    );
    final updatedMap = _readTombstonesSync(
      cardUpdatedAtCacheKey,
      lowercaseKeys: true,
    );
    final deletedMap = _readTombstonesSync(
      deletedCardsCacheKey,
      lowercaseKeys: true,
    );
    final nowMs = _nextCardTimestamp(
      updatedMap[key] ?? 0,
      deletedMap[key] ?? 0,
      card.dateAdded.toUtc().millisecondsSinceEpoch,
    );
    updatedMap[key] = nowMs;
    _writeLocalCacheSync(cardUpdatedAtCacheKey, jsonEncode(updatedMap));
    if (deletedMap.remove(key) != null) {
      _writeLocalCacheSync(deletedCardsCacheKey, jsonEncode(deletedMap));
    }

    final idx = _cards.indexWhere(
      (c) =>
          c.collectionId == destination &&
          c.scryfallId == card.scryfallId &&
          c.language == card.language &&
          c.finish == card.finish &&
          c.condition == card.condition,
    );
    if (idx >= 0) {
      final existing = _cards[idx];
      final updated = CollectionCard(
        id: existing.id,
        collectionId: destination,
        scryfallId: existing.scryfallId,
        name: card.name,
        setName: card.setName,
        setCode: card.setCode,
        collectorNumber: card.collectorNumber,
        language: existing.language,
        finish: existing.finish,
        quantity: existing.quantity + card.quantity,
        condition: existing.condition,
        dateAdded: existing.dateAdded,
        imageUri: card.imageUri ?? existing.imageUri,
        cardJson: card.cardJson ?? existing.cardJson,
        priceDate: card.cardJson != null ? card.priceDate : existing.priceDate,
      );
      _cards[idx] = updated;
      return updated;
    }
    final created = CollectionCard(
      id: _nextCardId++,
      collectionId: destination,
      scryfallId: card.scryfallId,
      name: card.name,
      setName: card.setName,
      setCode: card.setCode,
      collectorNumber: card.collectorNumber,
      language: card.language,
      finish: card.finish,
      quantity: card.quantity,
      condition: card.condition,
      dateAdded: card.dateAdded,
      imageUri: card.imageUri,
      cardJson: card.cardJson,
      priceDate: card.priceDate,
    );
    _cards.add(created);
    return created;
  }

  Future<List<ScanDraft>> loadScanDrafts() async => [
    for (final d in _drafts.values)
      ScanDraft.fromRow({'id': d.id, 'body': d.body, 'photo': d.photo}),
  ];

  Future<void> saveScanDraft(ScanDraft draft) async {
    final row = draft.toRow();
    _drafts[draft.id] = _StoredDraft(
      id: draft.id,
      body: row['body'] as String,
      photo: row['photo'] as Uint8List?,
    );
    await _flush(const {_WebDomain.drafts});
  }

  Future<void> saveScanDrafts(List<ScanDraft> drafts) async {
    for (final draft in drafts) {
      final row = draft.toRow();
      _drafts[draft.id] = _StoredDraft(
        id: draft.id,
        body: row['body'] as String,
        photo: row['photo'] as Uint8List?,
      );
    }
    await _flush(const {_WebDomain.drafts});
  }

  Future<void> removeScanDraft(String id) async {
    _drafts.remove(id);
    await _flush(const {_WebDomain.drafts});
  }

  Future<void> resetScanSession() async {
    _drafts.clear();
    await _flush(const {_WebDomain.drafts});
  }

  Future<int> commitScanDrafts({int collectionId = 1}) async {
    final drafts = await loadScanDrafts();
    final cards = drafts.map((d) => d.toCollection()).toList();
    for (final card in cards) {
      _addSync(card, collectionId: collectionId);
    }
    _drafts.clear();
    await _flush(const {
      _WebDomain.meta,
      _WebDomain.collection,
      _WebDomain.drafts,
    });
    return cards.length;
  }

  Future<List<CollectionCard>> list({int? collectionId}) async {
    final filtered = collectionId == null
        ? List<CollectionCard>.of(_cards)
        : _cards.where((c) => c.collectionId == collectionId).toList();
    filtered.sort((a, b) {
      final n = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      if (n != 0) return n;
      final s = a.setCode.compareTo(b.setCode);
      if (s != 0) return s;
      final cn = a.collectorNumber.compareTo(b.collectorNumber);
      if (cn != 0) return cn;
      return (a.id ?? 0).compareTo(b.id ?? 0);
    });
    return List<CollectionCard>.unmodifiable(filtered);
  }

  Future<CollectionCard?> find(int id) async {
    for (final c in _cards) {
      if (c.id == id) return c;
    }
    return null;
  }

  Future<void> setQuantity(int id, int quantity) async {
    if (id < 1 || quantity < 0) {
      throw ArgumentError(
        'ID positivo e quantidade não negativa obrigatórios.',
      );
    }
    final idx = _cards.indexWhere((c) => c.id == id);
    if (idx < 0) {
      throw StateError('Carta não encontrada na coleção.');
    }
    final old = _cards[idx];
    final folderName = _collections
        .firstWhere(
          (c) => c.id == old.collectionId,
          orElse: () => const NamedCollection(1, 'Minha coleção'),
        )
        .name;
    final key = _cardNaturalKey(
      collectionName: folderName,
      scryfallId: old.scryfallId,
      language: old.language,
      finish: old.finish.name,
      condition: old.condition.name,
    );
    final updatedMap = _readTombstonesSync(
      cardUpdatedAtCacheKey,
      lowercaseKeys: true,
    );
    final deletedMap = _readTombstonesSync(
      deletedCardsCacheKey,
      lowercaseKeys: true,
    );
    final ts = _nextCardTimestamp(
      updatedMap[key] ?? 0,
      deletedMap[key] ?? 0,
      old.dateAdded.toUtc().millisecondsSinceEpoch,
      strictAfterDateAdded: true,
    );
    if (quantity == 0) {
      _cards.removeAt(idx);
      deletedMap[key] = ts;
      updatedMap.remove(key);
    } else {
      _cards[idx] = CollectionCard(
        id: old.id,
        collectionId: old.collectionId,
        scryfallId: old.scryfallId,
        name: old.name,
        setName: old.setName,
        setCode: old.setCode,
        collectorNumber: old.collectorNumber,
        language: old.language,
        finish: old.finish,
        quantity: quantity,
        condition: old.condition,
        dateAdded: old.dateAdded,
        imageUri: old.imageUri,
        cardJson: old.cardJson,
        priceDate: old.priceDate,
      );
      updatedMap[key] = ts;
      deletedMap.remove(key);
    }
    _writeLocalCacheSync(deletedCardsCacheKey, jsonEncode(deletedMap));
    _writeLocalCacheSync(cardUpdatedAtCacheKey, jsonEncode(updatedMap));
    await _flush(const {_WebDomain.meta, _WebDomain.collection});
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
    final dt = DateTime.fromMillisecondsSinceEpoch(ts, isUtc: true);
    var updated = 0;
    for (var i = 0; i < _cards.length; i++) {
      final old = _cards[i];
      final newJson = normalized[old.scryfallId.toLowerCase()];
      if (newJson == null) continue;
      _cards[i] = CollectionCard(
        id: old.id,
        collectionId: old.collectionId,
        scryfallId: old.scryfallId,
        name: old.name,
        setName: old.setName,
        setCode: old.setCode,
        collectorNumber: old.collectorNumber,
        language: old.language,
        finish: old.finish,
        quantity: old.quantity,
        condition: old.condition,
        dateAdded: old.dateAdded,
        imageUri: old.imageUri,
        cardJson: newJson,
        priceDate: dt,
      );
      updated++;
    }
    if (updated > 0) {
      await _flush(const {_WebDomain.collection});
    }
    return updated;
  }

  Future<int> totalQuantity() async =>
      _cards.fold<int>(0, (sum, c) => sum + c.quantity);

  Future<List<NamedCollection>> collections() async {
    final sorted = List<NamedCollection>.of(_collections)
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return sorted;
  }

  Future<NamedCollection> createCollection(String name) async {
    final clean = name.trim();
    if (clean.isEmpty || clean.length > 80) {
      throw ArgumentError('Use um nome de 1 a 80 caracteres.');
    }
    final existing = _collections
        .where((c) => c.name.toLowerCase() == clean.toLowerCase())
        .firstOrNull;
    if (existing != null) return existing;
    final created = NamedCollection(_nextCollectionId++, clean);
    _collections.add(created);
    await _flush(const {_WebDomain.meta});
    return created;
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
    final idx = _collections.indexWhere((c) => c.id == id);
    if (idx < 0) {
      throw StateError('Coleção não encontrada.');
    }
    final oldName = _collections[idx].name;
    final conflict = _collections.any(
      (c) => c.id != id && c.name.toLowerCase() == clean.toLowerCase(),
    );
    if (conflict) {
      throw ArgumentError('Já existe uma pasta com o nome "$clean".');
    }
    if (oldName == clean) {
      return _collections[idx];
    }

    if (oldName.toLowerCase() != clean.toLowerCase()) {
      final cards = _cards.where((c) => c.collectionId == id).toList();
      if (cards.isNotEmpty) {
        final updatedMap = _readTombstonesSync(
          cardUpdatedAtCacheKey,
          lowercaseKeys: true,
        );
        final deletedMap = _readTombstonesSync(
          deletedCardsCacheKey,
          lowercaseKeys: true,
        );
        for (final card in cards) {
          final dateAddedMs = card.dateAdded.toUtc().millisecondsSinceEpoch;
          final oldKey = _cardNaturalKey(
            collectionName: oldName,
            scryfallId: card.scryfallId,
            language: card.language,
            finish: card.finish.name,
            condition: card.condition.name,
          );
          final newKey = _cardNaturalKey(
            collectionName: clean,
            scryfallId: card.scryfallId,
            language: card.language,
            finish: card.finish.name,
            condition: card.condition.name,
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
        _writeLocalCacheSync(deletedCardsCacheKey, jsonEncode(deletedMap));
        _writeLocalCacheSync(cardUpdatedAtCacheKey, jsonEncode(updatedMap));
      }
    }

    final renamed = NamedCollection(id, clean);
    _collections[idx] = renamed;
    await _flush(const {_WebDomain.meta});
    return renamed;
  }

  Future<int> deleteCollection(int id) async {
    if (id <= 1) {
      throw ArgumentError(
        'A pasta padrão "Minha coleção" não pode ser excluída.',
      );
    }
    final folderIdx = _collections.indexWhere((c) => c.id == id);
    if (folderIdx < 0) {
      throw StateError('Coleção não encontrada.');
    }
    final sourceFolderName = _collections[folderIdx].name;
    final targetFolderName = _collections
        .firstWhere(
          (c) => c.id == 1,
          orElse: () => const NamedCollection(1, 'Minha coleção'),
        )
        .name;
    final cardsToMove = _cards
        .where((c) => c.collectionId == id)
        .toList(growable: false);
    var movedCopies = 0;
    if (cardsToMove.isNotEmpty) {
      final updatedMap = _readTombstonesSync(
        cardUpdatedAtCacheKey,
        lowercaseKeys: true,
      );
      final deletedMap = _readTombstonesSync(
        deletedCardsCacheKey,
        lowercaseKeys: true,
      );
      for (final card in cardsToMove) {
        movedCopies += card.quantity;
        _moveCardSync(
          source: card,
          sourceFolderName: sourceFolderName,
          targetCollectionId: 1,
          targetFolderName: targetFolderName,
          updatedMap: updatedMap,
          deletedMap: deletedMap,
        );
      }
      _writeLocalCacheSync(deletedCardsCacheKey, jsonEncode(deletedMap));
      _writeLocalCacheSync(cardUpdatedAtCacheKey, jsonEncode(updatedMap));
    }
    _collections.removeWhere((c) => c.id == id);
    await _flush({
      _WebDomain.meta,
      if (cardsToMove.isNotEmpty) _WebDomain.collection,
    });
    return movedCopies;
  }

  Future<CollectionCard> moveCardToCollection(
    int cardId,
    int targetCollectionId,
  ) async {
    final sourceIdx = _cards.indexWhere((c) => c.id == cardId);
    if (sourceIdx < 0) {
      throw StateError('Carta não encontrada na coleção.');
    }
    final targetFolder = _collections
        .where((c) => c.id == targetCollectionId)
        .firstOrNull;
    if (targetFolder == null) {
      throw StateError('Coleção de destino não encontrada.');
    }
    final source = _cards[sourceIdx];
    if (source.collectionId == targetCollectionId) {
      return source;
    }
    final sourceFolderName = _collections
        .firstWhere(
          (c) => c.id == source.collectionId,
          orElse: () => const NamedCollection(1, 'Minha coleção'),
        )
        .name;
    final updatedMap = _readTombstonesSync(
      cardUpdatedAtCacheKey,
      lowercaseKeys: true,
    );
    final deletedMap = _readTombstonesSync(
      deletedCardsCacheKey,
      lowercaseKeys: true,
    );
    final moved = _moveCardSync(
      source: source,
      sourceFolderName: sourceFolderName,
      targetCollectionId: targetCollectionId,
      targetFolderName: targetFolder.name,
      updatedMap: updatedMap,
      deletedMap: deletedMap,
    );
    _writeLocalCacheSync(deletedCardsCacheKey, jsonEncode(deletedMap));
    _writeLocalCacheSync(cardUpdatedAtCacheKey, jsonEncode(updatedMap));
    await _flush(const {_WebDomain.meta, _WebDomain.collection});
    return moved;
  }

  CollectionCard _moveCardSync({
    required CollectionCard source,
    required String sourceFolderName,
    required int targetCollectionId,
    required String targetFolderName,
    required Map<String, int> updatedMap,
    required Map<String, int> deletedMap,
  }) {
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

    final destIdx = _cards.indexWhere(
      (c) =>
          c.collectionId == targetCollectionId &&
          c.scryfallId == source.scryfallId &&
          c.language == source.language &&
          c.finish == source.finish &&
          c.condition == source.condition,
    );
    final sourceIdx = _cards.indexWhere((c) => c.id == source.id);
    if (destIdx >= 0) {
      final dest = _cards[destIdx];
      final sourcePriceMs = source.priceDate?.toUtc().millisecondsSinceEpoch;
      final destPriceMs = dest.priceDate?.toUtc().millisecondsSinceEpoch;
      final useSourceMeta = dest.cardJson == null
          ? source.cardJson != null
          : (source.cardJson != null &&
              sourcePriceMs != null &&
              (destPriceMs == null || sourcePriceMs > destPriceMs));
      final merged = CollectionCard(
        id: dest.id,
        collectionId: dest.collectionId,
        scryfallId: dest.scryfallId,
        name: dest.name,
        setName: dest.setName,
        setCode: dest.setCode,
        collectorNumber: dest.collectorNumber,
        language: dest.language,
        finish: dest.finish,
        quantity: dest.quantity + source.quantity,
        condition: dest.condition,
        dateAdded: dest.dateAdded,
        imageUri: dest.imageUri ?? source.imageUri,
        cardJson: useSourceMeta ? source.cardJson : dest.cardJson,
        priceDate: useSourceMeta ? source.priceDate : dest.priceDate,
      );
      _cards[destIdx] = merged;
      if (sourceIdx >= 0) {
        _cards.removeAt(sourceIdx);
      }
      return merged;
    }

    final moved = CollectionCard(
      id: source.id,
      collectionId: targetCollectionId,
      scryfallId: source.scryfallId,
      name: source.name,
      setName: source.setName,
      setCode: source.setCode,
      collectorNumber: source.collectorNumber,
      language: source.language,
      finish: source.finish,
      quantity: source.quantity,
      condition: source.condition,
      dateAdded: source.dateAdded,
      imageUri: source.imageUri,
      cardJson: source.cardJson,
      priceDate: source.priceDate,
    );
    if (sourceIdx >= 0) {
      _cards[sourceIdx] = moved;
    }
    return moved;
  }

  Future<void> close() async {
    await _persistTail;
    _closed = true;
    await _persistence.close();
  }

  // --- Decks ---

  Future<List<Deck>> decks() async {
    final sorted = List<Deck>.of(_decks)
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return List<Deck>.unmodifiable(sorted);
  }

  Future<Deck?> findDeck(int id) async {
    for (final d in _decks) {
      if (d.id == id) return d;
    }
    return null;
  }

  Future<Deck> createDeck({
    required String name,
    DeckFormat format = DeckFormat.commander,
    String description = '',
    List<String> tags = const [],
    List<String> customCategories = const [],
  }) async {
    var nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    final nameKey = name.trim().toLowerCase();
    if (nameKey.isNotEmpty) {
      final tombstones = _readTombstonesSync(
        deletedDecksCacheKey,
        lowercaseKeys: true,
      );
      final prevDeleted = tombstones.remove(nameKey);
      if (prevDeleted != null) {
        if (nowMs <= prevDeleted) {
          nowMs = prevDeleted + 1;
        }
        _writeLocalCacheSync(deletedDecksCacheKey, jsonEncode(tombstones));
      }
    }
    final now = DateTime.fromMillisecondsSinceEpoch(nowMs, isUtc: true);
    final created = Deck(
      id: _nextDeckId++,
      name: name,
      format: format,
      description: description,
      tags: tags,
      customCategories: customCategories,
      createdAt: now,
      updatedAt: now,
    );
    _decks.add(created);
    await _flush(const {_WebDomain.meta, _WebDomain.decks});
    return created;
  }

  Future<void> updateDeck(Deck deck) async {
    if (deck.id == null) {
      throw ArgumentError('Deck sem ID para atualização.');
    }
    final idx = _decks.indexWhere((d) => d.id == deck.id);
    if (idx < 0) return;
    _decks[idx] = deck.copyWith(updatedAt: DateTime.now().toUtc());
    await _flush(const {_WebDomain.decks});
  }

  void _removeDeckByIdSync(int deckId) {
    _decks.removeWhere((d) => d.id == deckId);
    _deckCards.removeWhere((c) => c.deckId == deckId);
    for (var i = 0; i < _revisions.length; i++) {
      final r = _revisions[i];
      if (r.deckId == deckId) {
        _revisions[i] = DeckRevision(
          id: r.id,
          deckId: null,
          deckName: r.deckName,
          format: r.format,
          deckHash: r.deckHash,
          cardsText: r.cardsText,
          createdAt: r.createdAt,
        );
      }
    }
    for (var i = 0; i < _matches.length; i++) {
      final m = _matches[i];
      if (m.deckId == deckId) {
        _matches[i] = MatchRecord(
          id: m.id,
          deckId: null,
          revisionId: m.revisionId,
          playedAt: m.playedAt,
          durationSeconds: m.durationSeconds,
          winnerName: m.winnerName,
          winType: m.winType,
          playerCount: m.playerCount,
          participants: m.participants,
          notes: m.notes,
          updatedAt: m.updatedAt,
        );
      }
    }
  }

  Future<void> deleteDeck(int deckId) async {
    final target = _decks.where((d) => d.id == deckId).firstOrNull;
    if (target == null) return;
    final nameKey = target.name.trim().toLowerCase();
    final updatedAtMs = target.updatedAt.toUtc().millisecondsSinceEpoch;
    _removeDeckByIdSync(deckId);
    if (nameKey.isNotEmpty) {
      final tombstones = _readTombstonesSync(
        deletedDecksCacheKey,
        lowercaseKeys: true,
      );
      final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
      final deletedAt = nowMs > updatedAtMs ? nowMs : updatedAtMs + 1;
      if (deletedAt > (tombstones[nameKey] ?? 0)) {
        tombstones[nameKey] = deletedAt;
        _writeLocalCacheSync(deletedDecksCacheKey, jsonEncode(tombstones));
      }
    }
    await _flush(const {
      _WebDomain.meta,
      _WebDomain.decks,
      _WebDomain.matches,
    });
  }

  int _findDeckIndexOrThrow(int deckId) {
    final idx = _decks.indexWhere((d) => d.id == deckId);
    if (idx < 0) throw StateError('Deck não encontrado.');
    return idx;
  }

  Future<Deck> createDeckCategory(int deckId, String name) async {
    final clean = name.trim();
    if (clean.isEmpty) {
      throw ArgumentError('O nome da categoria não pode ser vazio.');
    }
    final idx = _findDeckIndexOrThrow(deckId);
    final deck = _decks[idx];
    final duplicate = deck.customCategories.any(
      (c) => c.toLowerCase() == clean.toLowerCase(),
    );
    if (duplicate) return deck;
    final updated = deck.copyWith(
      customCategories: [...deck.customCategories, clean],
      updatedAt: DateTime.now().toUtc(),
    );
    _decks[idx] = updated;
    await _flush(const {_WebDomain.decks});
    return updated;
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
    final idx = _findDeckIndexOrThrow(deckId);
    if (oldClean == newClean) return _decks[idx];

    final deck = _decks[idx];
    final nextCustom = <String>[];
    var replacedInCustom = false;
    for (final cat in deck.customCategories) {
      if (cat == oldClean) {
        if (!nextCustom.contains(newClean)) nextCustom.add(newClean);
        replacedInCustom = true;
      } else if (!nextCustom.contains(cat)) {
        nextCustom.add(cat);
      }
    }
    if (!replacedInCustom && !nextCustom.contains(newClean)) {
      nextCustom.add(newClean);
    }

    for (var i = 0; i < _deckCards.length; i++) {
      final card = _deckCards[i];
      if (card.deckId != deckId) continue;
      final hasOldPrimary = card.primaryCategory == oldClean;
      final hasOldSecondary = card.categories.contains(oldClean);
      if (!hasOldPrimary && !hasOldSecondary) continue;
      final nextPrimary = hasOldPrimary ? newClean : card.primaryCategory;
      final nextCategories = <String>{
        nextPrimary,
        for (final cat in card.categories)
          if (cat == oldClean) newClean else cat,
      }.toList(growable: false);
      _deckCards[i] = card.copyWith(
        primaryCategory: nextPrimary,
        categories: nextCategories,
      );
    }

    final updated = deck.copyWith(
      customCategories: nextCustom,
      updatedAt: DateTime.now().toUtc(),
    );
    _decks[idx] = updated;
    await _flush(const {_WebDomain.decks});
    return updated;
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

    final idx = _findDeckIndexOrThrow(deckId);
    final deck = _decks[idx];
    final nextCustom = deck.customCategories
        .where((c) => c != target)
        .toList(growable: false);

    for (var i = 0; i < _deckCards.length; i++) {
      final card = _deckCards[i];
      if (card.deckId != deckId) continue;
      final hasTargetPrimary = card.primaryCategory == target;
      final hasTargetSecondary = card.categories.contains(target);
      if (!hasTargetPrimary && !hasTargetSecondary) continue;
      final nextPrimary = hasTargetPrimary ? fallback : card.primaryCategory;
      final nextCategories = <String>{
        nextPrimary,
        for (final cat in card.categories)
          if (cat != target) cat,
      }.toList(growable: false);
      _deckCards[i] = card.copyWith(
        primaryCategory: nextPrimary,
        categories: nextCategories,
      );
    }

    final updated = deck.copyWith(
      customCategories: nextCustom,
      updatedAt: DateTime.now().toUtc(),
    );
    _decks[idx] = updated;
    await _flush(const {_WebDomain.decks});
    return updated;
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
    final idx = _findDeckIndexOrThrow(deckId);
    final updated = _decks[idx].copyWith(
      customCategories: cleanOrder,
      updatedAt: DateTime.now().toUtc(),
    );
    _decks[idx] = updated;
    await _flush(const {_WebDomain.decks});
    return updated;
  }

  Future<List<DeckCard>> deckCards(int deckId) async {
    final filtered = _deckCards.where((c) => c.deckId == deckId).toList()
      ..sort((a, b) {
        final n = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        return n != 0 ? n : (a.id ?? 0).compareTo(b.id ?? 0);
      });
    return List<DeckCard>.unmodifiable(filtered);
  }

  Future<Map<int, int>> deckCardCounts() async {
    final counts = <int, int>{};
    for (final c in _deckCards) {
      if (c.zone == DeckZone.commander || c.zone == DeckZone.mainboard) {
        counts[c.deckId] = (counts[c.deckId] ?? 0) + c.quantity;
      }
    }
    return counts;
  }

  /// Returns all commander-zone cards grouped by `deck_id`.
  Future<Map<int, List<DeckCard>>> deckCommanders() async {
    final commanders =
        _deckCards.where((c) => c.zone == DeckZone.commander).toList()
          ..sort((a, b) => (a.id ?? 0).compareTo(b.id ?? 0));
    final grouped = <int, List<DeckCard>>{};
    for (final card in commanders) {
      grouped.putIfAbsent(card.deckId, () => <DeckCard>[]).add(card);
    }
    return {
      for (final entry in grouped.entries)
        entry.key: List<DeckCard>.unmodifiable(entry.value),
    };
  }

  DeckCard _addCardToDeckSync(DeckCard card) {
    final idx = _deckCards.indexWhere(
      (c) =>
          c.deckId == card.deckId &&
          c.scryfallId == card.scryfallId &&
          c.zone == card.zone,
    );
    final now = DateTime.now().toUtc();
    final deckIdx = _decks.indexWhere((d) => d.id == card.deckId);
    if (deckIdx >= 0) {
      _decks[deckIdx] = _decks[deckIdx].copyWith(updatedAt: now);
    }
    if (idx >= 0) {
      final current = _deckCards[idx];
      final nextQty = current.quantity + card.quantity;
      final updated = current.copyWith(
        quantity: nextQty,
        cardJson: card.cardJson ?? current.cardJson,
        imageUri: card.imageUri ?? current.imageUri,
      );
      _deckCards[idx] = updated;
      return updated;
    }
    final created = card.copyWith(id: _nextDeckCardId++);
    _deckCards.add(created);
    return created;
  }

  Future<DeckCard> addCardToDeck(DeckCard card) async {
    final added = _addCardToDeckSync(card);
    await _flush(const {_WebDomain.meta, _WebDomain.decks});
    return added;
  }

  Future<void> updateDeckCard(DeckCard card) async {
    if (card.id == null) {
      throw ArgumentError('DeckCard sem ID para atualização.');
    }
    final idx = _deckCards.indexWhere((c) => c.id == card.id);
    final dupIdx = _deckCards.indexWhere(
      (c) =>
          c.id != card.id &&
          c.deckId == card.deckId &&
          c.scryfallId == card.scryfallId &&
          c.zone == card.zone,
    );
    if (dupIdx >= 0) {
      final duplicate = _deckCards[dupIdx];
      _deckCards[dupIdx] = card.copyWith(
        id: duplicate.id,
        quantity: duplicate.quantity + card.quantity,
      );
      if (idx >= 0) _deckCards.removeAt(idx);
    } else if (idx >= 0) {
      _deckCards[idx] = card;
    }
    final deckIdx = _decks.indexWhere((d) => d.id == card.deckId);
    if (deckIdx >= 0) {
      _decks[deckIdx] = _decks[deckIdx].copyWith(
        updatedAt: DateTime.now().toUtc(),
      );
    }
    await _flush(const {_WebDomain.decks});
  }

  Future<DeckCard> updateDeckCardPrint(
    int cardId, {
    required CardPrint print,
    required String language,
    required CardFinish finish,
  }) async {
    if (cardId < 1) {
      throw ArgumentError.value(cardId, 'cardId', 'ID positivo obrigatório.');
    }
    final idx = _deckCards.indexWhere((c) => c.id == cardId);
    if (idx < 0) {
      throw StateError('Carta não encontrada no deck.');
    }
    final current = _deckCards[idx];
    final nextScryfallId = print.id.trim().toLowerCase();
    final nextSetCode = print.setCode.trim().toLowerCase();
    final nextCollectorNumber = print.collectorNumber.trim();
    final nextLanguage = language.trim().isEmpty
        ? 'en'
        : language.trim().toLowerCase();
    final nextImageUri = print.imageUri;
    final nextCardJson = jsonEncode(print.raw);

    final dupIdx = _deckCards.indexWhere(
      (c) =>
          c.id != cardId &&
          c.deckId == current.deckId &&
          c.scryfallId == nextScryfallId &&
          c.zone == current.zone,
    );

    final DeckCard result;
    if (dupIdx >= 0) {
      final duplicate = _deckCards[dupIdx];
      result = DeckCard(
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
      _deckCards[dupIdx] = result;
      _deckCards.removeAt(idx);
    } else {
      result = DeckCard(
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
      _deckCards[idx] = result;
    }

    final deckIdx = _decks.indexWhere((d) => d.id == current.deckId);
    if (deckIdx >= 0) {
      _decks[deckIdx] = _decks[deckIdx].copyWith(
        updatedAt: DateTime.now().toUtc(),
      );
    }
    await _flush(const {_WebDomain.decks});
    return result;
  }

  Future<void> setDeckCardQuantity(int deckCardId, int quantity) async {
    if (deckCardId < 1 || quantity < 0) {
      throw ArgumentError('ID positivo e quantidade não negativa obrigatórios.');
    }
    final idx = _deckCards.indexWhere((c) => c.id == deckCardId);
    if (idx < 0) return;
    final deckId = _deckCards[idx].deckId;
    if (quantity == 0) {
      _deckCards.removeAt(idx);
    } else {
      _deckCards[idx] = _deckCards[idx].copyWith(quantity: quantity);
    }
    final deckIdx = _decks.indexWhere((d) => d.id == deckId);
    if (deckIdx >= 0) {
      _decks[deckIdx] = _decks[deckIdx].copyWith(
        updatedAt: DateTime.now().toUtc(),
      );
    }
    await _flush(const {_WebDomain.decks});
  }

  Future<void> removeDeckCard(int deckCardId) =>
      setDeckCardQuantity(deckCardId, 0);

  Future<Map<String, int>> collectionQuantitiesByName() async {
    final map = <String, int>{};
    for (final c in _cards) {
      final key = c.name.toLowerCase();
      map[key] = (map[key] ?? 0) + c.quantity;
    }
    return map;
  }

  Future<int> commitScanDraftsToDeck({
    required int deckId,
    DeckZone zone = DeckZone.mainboard,
  }) async {
    final drafts = await loadScanDrafts();
    var count = 0;
    for (final draft in drafts) {
      final selected = draft.selected;
      if (selected == null) continue;
      final cats = DeckCategorizer.categorize(
        typeLine: selected.typeLine,
        oracleText: selected.oracleText,
        zone: zone,
      );
      _addCardToDeckSync(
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
    _drafts.clear();
    await _flush(const {
      _WebDomain.meta,
      _WebDomain.decks,
      _WebDomain.drafts,
    });
    return count;
  }

  Future<int> addCollectionCardsToDeck({
    required int deckId,
    required List<CollectionCard> cards,
    DeckZone zone = DeckZone.mainboard,
  }) async {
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
      _addCardToDeckSync(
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
    await _flush(const {_WebDomain.meta, _WebDomain.decks});
    return added;
  }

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
    final deletedDecks = _readTombstonesSync(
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

  Future<int> importDecksSnapshot(Map<String, dynamic> snapshot) async {
    final rawDecks = snapshot['decks'] as List? ?? const [];
    final remoteTombstones = _parseTombstoneMap(
      snapshot['deleted_decks'],
      lowercaseKeys: true,
    );
    final localTombstones = _readTombstonesSync(
      deletedDecksCacheKey,
      lowercaseKeys: true,
    );
    var tombstonesChanged = false;
    var deletedLocal = false;

    for (final entry in remoteTombstones.entries) {
      final nameLower = entry.key;
      final remoteDeletedAt = entry.value;
      final matchingIds = [
        for (final d in _decks)
          if (d.name.toLowerCase() == nameLower &&
              remoteDeletedAt > d.updatedAt.toUtc().millisecondsSinceEpoch &&
              d.id != null)
            d.id!,
      ];
      final hasAnyMatchingDeck = _decks.any(
        (d) => d.name.toLowerCase() == nameLower,
      );
      if (matchingIds.isNotEmpty) {
        for (final id in matchingIds) {
          _removeDeckByIdSync(id);
          deletedLocal = true;
        }
        if (remoteDeletedAt > (localTombstones[nameLower] ?? 0)) {
          localTombstones[nameLower] = remoteDeletedAt;
          tombstonesChanged = true;
        }
      } else if (!hasAnyMatchingDeck &&
          remoteDeletedAt > (localTombstones[nameLower] ?? 0)) {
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
      final existingIdx = _decks.indexWhere(
        (d) => d.name.toLowerCase() == nameLower,
      );
      int deckId;
      if (existingIdx >= 0) {
        final local = _decks[existingIdx];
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
        _decks[existingIdx] = Deck(
          id: deckId,
          name: local.name,
          format: DeckFormat.values.firstWhere(
            (f) => f.name == (map['format'] as String? ?? local.format.name),
            orElse: () => local.format,
          ),
          description: map['description'] as String? ?? '',
          tags: (map['tags'] as List? ?? const []).whereType<String>().toList(),
          customCategories: (map['custom_categories'] as List? ?? const [])
              .whereType<String>()
              .toList(),
          createdAt: local.createdAt,
          updatedAt: DateTime.fromMillisecondsSinceEpoch(
            remoteUpdated,
            isUtc: true,
          ),
        );
        _deckCards.removeWhere((c) => c.deckId == deckId);
      } else {
        if (tombstoneMs != null && tombstoneMs > remoteUpdated) {
          continue;
        }
        if (tombstoneMs != null && remoteUpdated > tombstoneMs) {
          localTombstones.remove(nameLower);
          tombstonesChanged = true;
        }
        deckId = _nextDeckId++;
        final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
        _decks.add(
          Deck(
            id: deckId,
            name: name,
            format: DeckFormat.values.firstWhere(
              (f) =>
                  f.name ==
                  (map['format'] as String? ?? DeckFormat.commander.name),
              orElse: () => DeckFormat.commander,
            ),
            description: map['description'] as String? ?? '',
            tags: (map['tags'] as List? ?? const [])
                .whereType<String>()
                .toList(),
            customCategories: (map['custom_categories'] as List? ?? const [])
                .whereType<String>()
                .toList(),
            createdAt: DateTime.fromMillisecondsSinceEpoch(
              (map['created_at'] as num?)?.toInt() ?? nowMs,
              isUtc: true,
            ),
            updatedAt: DateTime.fromMillisecondsSinceEpoch(
              remoteUpdated > 0 ? remoteUpdated : nowMs,
              isUtc: true,
            ),
          ),
        );
      }
      final cards = map['cards'] as List? ?? const [];
      for (final rawCard in cards) {
        if (rawCard is! Map) continue;
        final c = rawCard.cast<String, dynamic>();
        final scryfallId = (c['scryfall_id'] as String? ?? '').trim();
        final cardName = (c['name'] as String? ?? '').trim();
        if (scryfallId.isEmpty || cardName.isEmpty) continue;
        final rawLanguage = (c['language'] as String? ?? 'en')
            .trim()
            .toLowerCase();
        final language = rawLanguage.isEmpty ? 'en' : rawLanguage;
        final finish = CardFinish.values.firstWhere(
          (f) => f.name == (c['finish'] as String? ?? 'nonfoil').trim(),
          orElse: () => CardFinish.nonfoil,
        );
        _deckCards.add(
          DeckCard(
            id: _nextDeckCardId++,
            deckId: deckId,
            scryfallId: scryfallId,
            name: cardName,
            setCode: c['set_code'] as String? ?? '',
            collectorNumber: c['collector_number'] as String? ?? '',
            language: language,
            finish: finish,
            zone: DeckZone.values.firstWhere(
              (z) => z.name == (c['zone'] as String? ?? 'mainboard'),
              orElse: () => DeckZone.mainboard,
            ),
            quantity: ((c['quantity'] as num?)?.toInt() ?? 1).clamp(1, 9999),
            primaryCategory: c['primary_category'] as String? ?? 'Outros',
            categories: (c['categories'] as List? ?? const [])
                .whereType<String>()
                .toList(),
            colorTag: DeckCardTag.values.firstWhere(
              (t) => t.name == (c['color_tag'] as String? ?? 'none'),
              orElse: () => DeckCardTag.none,
            ),
            imageUri: c['image_uri'] as String?,
            cardJson: c['card_json'] as String?,
            note: c['note'] as String? ?? '',
          ),
        );
      }
      imported += 1;
    }
    if (tombstonesChanged) {
      _writeLocalCacheSync(deletedDecksCacheKey, jsonEncode(localTombstones));
    }
    if (imported > 0 || tombstonesChanged || deletedLocal) {
      await _flush({
        _WebDomain.meta,
        _WebDomain.decks,
        if (deletedLocal) _WebDomain.matches,
      });
    }
    return imported;
  }

  // --- Revisões de Deck & Histórico de Partidas ---

  Future<DeckRevision> ensureDeckRevision(int deckId) async {
    final deck = await findDeck(deckId);
    if (deck == null) throw StateError('Deck não encontrado.');
    final cards = await deckCards(deckId);
    final compact = DeckRevision.compactCardsText(cards);
    final hash = DeckRevision.computeHash(compact);

    final existing = _revisions
        .where((r) => r.deckId == deckId && r.deckHash == hash)
        .firstOrNull;
    if (existing != null) return existing;

    final created = DeckRevision(
      id: _nextRevisionId++,
      deckId: deckId,
      deckName: deck.name,
      format: deck.format,
      deckHash: hash,
      cardsText: compact,
      createdAt: DateTime.now().toUtc(),
    );
    _revisions.add(created);
    await _flush(const {_WebDomain.meta, _WebDomain.decks});
    return created;
  }

  Future<DeckRevision?> findRevision(int id) async {
    for (final r in _revisions) {
      if (r.id == id) return r;
    }
    return null;
  }

  Future<List<DeckRevision>> deckRevisions({int? deckId}) async {
    final filtered = deckId == null
        ? List<DeckRevision>.of(_revisions)
        : _revisions.where((r) => r.deckId == deckId).toList();
    filtered.sort((a, b) {
      final c = b.createdAt.compareTo(a.createdAt);
      return c != 0 ? c : (b.id ?? 0).compareTo(a.id ?? 0);
    });
    return List<DeckRevision>.unmodifiable(filtered);
  }

  Future<MatchRecord> saveMatch(MatchRecord match) async {
    var nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    final playedKey = match.playedAt.toUtc().millisecondsSinceEpoch.toString();
    final tombstones = _readTombstonesSync(deletedMatchesCacheKey);
    final prevDeleted = tombstones.remove(playedKey);
    if (prevDeleted != null) {
      if (nowMs <= prevDeleted) {
        nowMs = prevDeleted + 1;
      }
      _writeLocalCacheSync(deletedMatchesCacheKey, jsonEncode(tombstones));
    }
    if (match.id != null) {
      final existing = _matches.where((m) => m.id == match.id).firstOrNull;
      if (existing != null) {
        final prevUpdated = existing.updatedAt.toUtc().millisecondsSinceEpoch;
        if (nowMs <= prevUpdated) {
          nowMs = prevUpdated + 1;
        }
      }
    }
    final clean = match.copyWith(
      updatedAt: DateTime.fromMillisecondsSinceEpoch(nowMs, isUtc: true),
    );
    if (clean.id == null) {
      final created = clean.copyWith(id: _nextMatchId++);
      _matches.add(created);
      await _flush(const {_WebDomain.meta, _WebDomain.matches});
      return created;
    }
    final idx = _matches.indexWhere((m) => m.id == clean.id);
    if (idx >= 0) {
      _matches[idx] = clean;
    } else {
      _matches.add(clean);
    }
    await _flush(const {_WebDomain.meta, _WebDomain.matches});
    return clean;
  }

  Future<List<MatchRecord>> matches() async {
    final sorted = List<MatchRecord>.of(_matches)
      ..sort((a, b) {
        final p = b.playedAt.compareTo(a.playedAt);
        return p != 0 ? p : (b.id ?? 0).compareTo(a.id ?? 0);
      });
    return List<MatchRecord>.unmodifiable(sorted);
  }

  Future<void> deleteMatch(int id) async {
    final target = _matches.where((m) => m.id == id).firstOrNull;
    if (target == null) return;
    final playedAtMs = target.playedAt.toUtc().millisecondsSinceEpoch;
    final updatedAtMs = target.updatedAt.toUtc().millisecondsSinceEpoch;
    _matches.removeWhere((m) => m.id == id);
    if (playedAtMs >= 0) {
      final tombstones = _readTombstonesSync(deletedMatchesCacheKey);
      final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
      final deletedAt = nowMs > updatedAtMs ? nowMs : updatedAtMs + 1;
      final key = playedAtMs.toString();
      if (deletedAt > (tombstones[key] ?? 0)) {
        tombstones[key] = deletedAt;
        _writeLocalCacheSync(deletedMatchesCacheKey, jsonEncode(tombstones));
      }
    }
    await _flush(const {_WebDomain.meta, _WebDomain.matches});
  }

  Future<void> updateMatchNotes(int matchId, String notes) async {
    final idx = _matches.indexWhere((m) => m.id == matchId);
    if (idx < 0) return;
    final prevUpdatedAt = _matches[idx].updatedAt.toUtc().millisecondsSinceEpoch;
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    final nextUpdatedAt = nowMs > prevUpdatedAt ? nowMs : prevUpdatedAt + 1;
    _matches[idx] = _matches[idx].copyWith(
      notes: notes,
      updatedAt: DateTime.fromMillisecondsSinceEpoch(nextUpdatedAt, isUtc: true),
    );
    await _flush(const {_WebDomain.matches});
  }

  Future<Map<String, dynamic>> exportHistorySnapshot() async {
    final revs = await deckRevisions();
    final allMatches = await matches();
    final deletedMatches = _readTombstonesSync(deletedMatchesCacheKey);
    final unlocked = decodeUnlockedAchievementsEntry(
      _localPrefs[achievementsCacheKey],
    );
    final deckEvents = DeckHistoryStore.decodeList(
      _localPrefs[DeckHistoryStore.cacheKey]?.body,
    );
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

  Future<int> importHistorySnapshot(Map<String, dynamic> snapshot) async {
    final rawRevs = snapshot['revisions'] as List? ?? const [];
    final rawMatches = snapshot['matches'] as List? ?? const [];
    final incomingDeckEvents = DeckHistoryStore.parseSnapshotEvents(
      snapshot['deck_events'],
    );
    final remoteTombstones = _parseTombstoneMap(snapshot['deleted_matches']);
    final remoteAchievements = _parseAchievementsMap(snapshot['achievements']);
    final localTombstones = _readTombstonesSync(deletedMatchesCacheKey);
    var tombstonesChanged = false;
    var deletedLocal = false;

    for (final entry in remoteTombstones.entries) {
      final playedAtStr = entry.key;
      final playedAtInt = int.tryParse(playedAtStr);
      if (playedAtInt == null) continue;
      final remoteDeletedAt = entry.value;
      final hasAnyMatch = _matches.any(
        (m) => m.playedAt.toUtc().millisecondsSinceEpoch == playedAtInt,
      );
      final toDelete = _matches
          .where(
            (m) =>
                m.playedAt.toUtc().millisecondsSinceEpoch == playedAtInt &&
                remoteDeletedAt > m.updatedAt.toUtc().millisecondsSinceEpoch,
          )
          .length;
      if (toDelete > 0) {
        _matches.removeWhere(
          (m) =>
              m.playedAt.toUtc().millisecondsSinceEpoch == playedAtInt &&
              remoteDeletedAt > m.updatedAt.toUtc().millisecondsSinceEpoch,
        );
        deletedLocal = true;
        if (remoteDeletedAt > (localTombstones[playedAtStr] ?? 0)) {
          localTombstones[playedAtStr] = remoteDeletedAt;
          tombstonesChanged = true;
        }
      } else if (!hasAnyMatch &&
          remoteDeletedAt > (localTombstones[playedAtStr] ?? 0)) {
        localTombstones[playedAtStr] = remoteDeletedAt;
        tombstonesChanged = true;
      }
    }

    final hashToRevId = <String, int>{};
    var revisionsAdded = false;

    for (final item in rawRevs) {
      if (item is! Map) continue;
      final map = item.cast<String, dynamic>();
      final hash = map['deck_hash'] as String? ?? '';
      final deckName = map['deck_name'] as String? ?? '';
      if (hash.isEmpty || deckName.isEmpty) continue;
      final existing = _revisions.where((r) => r.deckHash == hash).firstOrNull;
      if (existing != null) {
        hashToRevId[hash] = existing.id!;
      } else {
        final matchedDeck = _decks
            .where((d) => d.name.toLowerCase() == deckName.toLowerCase())
            .firstOrNull;
        final id = _nextRevisionId++;
        _revisions.add(
          DeckRevision(
            id: id,
            deckId: matchedDeck?.id,
            deckName: deckName,
            format: DeckFormat.values.firstWhere(
              (f) => f.name == (map['format'] as String? ?? 'commander'),
              orElse: () => DeckFormat.commander,
            ),
            deckHash: hash,
            cardsText: map['cards_text'] as String? ?? '',
            createdAt: DateTime.fromMillisecondsSinceEpoch(
              (map['created_at'] as num?)?.toInt() ??
                  DateTime.now().toUtc().millisecondsSinceEpoch,
              isUtc: true,
            ),
          ),
        );
        hashToRevId[hash] = id;
        revisionsAdded = true;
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
      final existingIdx = _matches.indexWhere(
        (existing) => existing.playedAt.toUtc().millisecondsSinceEpoch == playedAt,
      );
      if (existingIdx >= 0) {
        if (tombstoneMs != null && tombstoneMs > remoteUpdated) {
          continue;
        }
        final local = _matches[existingIdx];
        final localUpdated = local.updatedAt.toUtc().millisecondsSinceEpoch;
        if (remoteUpdated > localUpdated) {
          final nextNotes = m.containsKey('notes')
              ? (m['notes'] as String? ?? '')
              : local.notes;
          _matches[existingIdx] = local.copyWith(
            notes: nextNotes,
            updatedAt: DateTime.fromMillisecondsSinceEpoch(
              remoteUpdated,
              isUtc: true,
            ),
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
      final rawParticipants = m['participants'] as List? ?? const [];
      _matches.add(
        MatchRecord(
          id: _nextMatchId++,
          revisionId: revHash == null ? null : hashToRevId[revHash],
          playedAt: DateTime.fromMillisecondsSinceEpoch(playedAt, isUtc: true),
          durationSeconds: (m['duration_seconds'] as num?)?.toInt() ?? 0,
          winnerName: m['winner_name'] as String? ?? '',
          winType: WinType.values.firstWhere(
            (w) => w.name == (m['win_type'] as String? ?? 'combat'),
            orElse: () => WinType.combat,
          ),
          playerCount: (m['player_count'] as num?)?.toInt() ?? 4,
          participants: [
            for (final p in rawParticipants.whereType<Map>())
              MatchParticipant.fromJson(p.cast<String, dynamic>()),
          ],
          notes: m['notes'] as String? ?? '',
          updatedAt: DateTime.fromMillisecondsSinceEpoch(
            remoteUpdated > 0
                ? remoteUpdated
                : DateTime.now().toUtc().millisecondsSinceEpoch,
            isUtc: true,
          ),
        ),
      );
      imported += 1;
    }

    if (tombstonesChanged) {
      _writeLocalCacheSync(deletedMatchesCacheKey, jsonEncode(localTombstones));
    }

    var achievementsChanged = false;
    if (remoteAchievements.isNotEmpty) {
      final mergedAchievements = decodeUnlockedAchievementsEntry(
        _localPrefs[achievementsCacheKey],
      );
      for (final entry in remoteAchievements.entries) {
        final existing = mergedAchievements[entry.key];
        if (existing == null || entry.value.isBefore(existing)) {
          mergedAchievements[entry.key] = entry.value;
          achievementsChanged = true;
        }
      }
      if (achievementsChanged) {
        _writeLocalCacheSync(
          achievementsCacheKey,
          jsonEncode({
            for (final e in mergedAchievements.entries)
              e.key: e.value.toUtc().millisecondsSinceEpoch,
          }),
        );
      }
    }

    var deckEventsChanged = false;
    if (incomingDeckEvents.isNotEmpty) {
      final localEvents = DeckHistoryStore.decodeList(
        _localPrefs[DeckHistoryStore.cacheKey]?.body,
      );
      final mergedEvents = DeckHistoryStore.mergeLists(
        localEvents,
        incomingDeckEvents,
      );
      if (mergedEvents.length != localEvents.length) {
        _writeLocalCacheSync(
          DeckHistoryStore.cacheKey,
          DeckHistoryStore.encodeList(mergedEvents),
        );
        deckEventsChanged = true;
      }
    }

    if (imported > 0 ||
        revisionsAdded ||
        tombstonesChanged ||
        deletedLocal ||
        achievementsChanged ||
        deckEventsChanged) {
      await _flush({
        _WebDomain.meta,
        _WebDomain.matches,
        if (revisionsAdded) _WebDomain.decks,
      });
    }
    return imported;
  }

  Future<Map<String, dynamic>> exportCollectionSnapshot() async {
    final sortedFolders = List<NamedCollection>.of(_collections)
      ..sort((a, b) => a.id.compareTo(b.id));
    final idToName = {for (final f in sortedFolders) f.id: f.name};
    final sortedCards = List<CollectionCard>.of(_cards)
      ..sort((a, b) => (a.id ?? 0).compareTo(b.id ?? 0));
    final updatedMap = _readTombstonesSync(
      cardUpdatedAtCacheKey,
      lowercaseKeys: true,
    );
    final deletedCards = _readTombstonesSync(
      deletedCardsCacheKey,
      lowercaseKeys: true,
    );

    return {
      'version': 1,
      'exported_at': DateTime.now().toUtc().millisecondsSinceEpoch,
      'collections': [
        for (final f in sortedFolders) {'name': f.name},
      ],
      'cards': [
        for (final c in sortedCards)
          () {
            final collectionName = idToName[c.collectionId] ?? 'Minha coleção';
            final dateAddedMs = c.dateAdded.toUtc().millisecondsSinceEpoch;
            final key = _cardNaturalKey(
              collectionName: collectionName,
              scryfallId: c.scryfallId,
              language: c.language,
              finish: c.finish.name,
              condition: c.condition.name,
            );
            return {
              'collection_name': collectionName,
              'scryfall_id': c.scryfallId,
              'name': c.name,
              'set_name': c.setName,
              'set_code': c.setCode,
              'collector_number': c.collectorNumber,
              'language': c.language,
              'finish': c.finish.name,
              'quantity': c.quantity,
              'condition': c.condition.name,
              'image_uri': c.imageUri,
              'date_added': dateAddedMs,
              'updated_at': updatedMap[key] ?? dateAddedMs,
              'card_json': c.cardJson,
              'price_date': c.priceDate?.toUtc().millisecondsSinceEpoch,
            };
          }(),
      ],
      'deleted_cards': deletedCards,
    };
  }

  Future<int> importCollectionSnapshot(Map<String, dynamic> snapshot) async {
    final rawFolders = snapshot['collections'] as List? ?? const [];
    final rawCards = snapshot['cards'] as List? ?? const [];
    final remoteTombstones = _parseTombstoneMap(
      snapshot['deleted_cards'],
      lowercaseKeys: true,
    );
    final localTombstones = _readTombstonesSync(
      deletedCardsCacheKey,
      lowercaseKeys: true,
    );
    final localUpdated = _readTombstonesSync(
      cardUpdatedAtCacheKey,
      lowercaseKeys: true,
    );

    final idToName = <int, String>{
      for (final f in _collections)
        f.id: f.name.trim().isEmpty ? 'Minha coleção' : f.name.trim(),
    };
    final nameToId = <String, int>{
      for (final f in _collections) f.name.trim().toLowerCase(): f.id,
    };

    final survivingLocalKeys = <String>{};
    final keptCards = <CollectionCard>[];
    for (final c in _cards) {
      final key = _cardNaturalKey(
        collectionName: idToName[c.collectionId] ?? 'Minha coleção',
        scryfallId: c.scryfallId,
        language: c.language,
        finish: c.finish.name,
        condition: c.condition.name,
      );
      final localTs =
          localUpdated[key] ?? c.dateAdded.toUtc().millisecondsSinceEpoch;
      final remoteDeletedAt = remoteTombstones[key];
      if (remoteDeletedAt != null && remoteDeletedAt > localTs) {
        localUpdated.remove(key);
        if (remoteDeletedAt > (localTombstones[key] ?? 0)) {
          localTombstones[key] = remoteDeletedAt;
        }
      } else {
        keptCards.add(c);
        survivingLocalKeys.add(key);
      }
    }
    _cards
      ..clear()
      ..addAll(keptCards);
    for (final entry in remoteTombstones.entries) {
      if (survivingLocalKeys.contains(entry.key)) continue;
      if (entry.value > (localTombstones[entry.key] ?? 0)) {
        localTombstones[entry.key] = entry.value;
      }
    }

    int ensureFolder(String rawName) {
      final clean = rawName.trim().isEmpty ? 'Minha coleção' : rawName.trim();
      final key = clean.toLowerCase();
      final existingId = nameToId[key];
      if (existingId != null) return existingId;
      final id = _nextCollectionId++;
      _collections.add(NamedCollection(id, clean));
      nameToId[key] = id;
      idToName[id] = clean;
      return id;
    }

    for (final item in rawFolders) {
      if (item is! Map) continue;
      final name = (item['name'] as String? ?? '').trim();
      if (name.isNotEmpty) ensureFolder(name);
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
      final folderId = ensureFolder(folderName);
      final rawLanguage =
          (map['language'] as String? ?? 'en').trim().toLowerCase();
      final language = rawLanguage.isEmpty ? 'en' : rawLanguage;
      final rawFinish =
          (map['finish'] as String? ?? 'nonfoil').trim().toLowerCase();
      final finish = switch (rawFinish) {
        'foil' => CardFinish.foil,
        'etched' => CardFinish.etched,
        _ => CardFinish.nonfoil,
      };
      final rawCondition =
          (map['condition'] as String? ?? 'unspecified').trim().toLowerCase();
      final condition = CardCondition.values.firstWhere(
        (c) => c.name == rawCondition,
        orElse: () => CardCondition.unspecified,
      );
      final quantity = ((map['quantity'] as num?)?.toInt() ?? 1).clamp(1, 9999);
      final dateAddedMs =
          (map['date_added'] as num?)?.toInt() ??
          DateTime.now().toUtc().millisecondsSinceEpoch;
      final remoteUpdated =
          (map['updated_at'] as num?)?.toInt() ?? dateAddedMs;
      final key = _cardNaturalKey(
        collectionName: folderName,
        scryfallId: scryfallId,
        language: language,
        finish: finish.name,
        condition: condition.name,
      );
      final tombstoneMs = localTombstones[key] ?? 0;
      if (tombstoneMs >= remoteUpdated) continue;
      if (tombstoneMs > 0 && remoteUpdated > tombstoneMs) {
        localTombstones.remove(key);
      }

      final imageUri = map['image_uri'] as String?;
      final cardJson = map['card_json'] as String?;
      final priceDateMs = (map['price_date'] as num?)?.toInt();

      final existingIdx = _cards.indexWhere(
        (c) =>
            c.collectionId == folderId &&
            c.scryfallId.trim().toLowerCase() == scryfallId.toLowerCase() &&
            c.language.trim().toLowerCase() == language &&
            c.finish == finish &&
            c.condition == condition,
      );
      if (existingIdx < 0) {
        _cards.add(
          CollectionCard(
            id: _nextCardId++,
            collectionId: folderId,
            scryfallId: scryfallId,
            name: (map['name'] as String? ?? 'Carta').trim(),
            setName: (map['set_name'] as String? ?? '').trim(),
            setCode: (map['set_code'] as String? ?? '').trim(),
            collectorNumber: (map['collector_number'] as String? ?? '').trim(),
            language: language,
            finish: finish,
            quantity: quantity,
            condition: condition,
            imageUri: imageUri,
            dateAdded: DateTime.fromMillisecondsSinceEpoch(
              dateAddedMs,
              isUtc: true,
            ),
            cardJson: cardJson,
            priceDate: priceDateMs == null
                ? null
                : DateTime.fromMillisecondsSinceEpoch(priceDateMs, isUtc: true),
          ),
        );
        localUpdated[key] = remoteUpdated;
        synced += 1;
      } else {
        final current = _cards[existingIdx];
        final currentDateMs = current.dateAdded.toUtc().millisecondsSinceEpoch;
        final localTs = localUpdated[key] ?? currentDateMs;
        final int nextQty;
        if (remoteUpdated > localTs) {
          nextQty = quantity;
          localUpdated[key] = remoteUpdated;
        } else if (localTs > remoteUpdated) {
          nextQty = current.quantity;
        } else {
          nextQty = quantity > current.quantity ? quantity : current.quantity;
        }
        final nextDateMs =
            dateAddedMs > currentDateMs ? dateAddedMs : currentDateMs;
        _cards[existingIdx] = CollectionCard(
          id: current.id,
          collectionId: current.collectionId,
          scryfallId: current.scryfallId,
          name: current.name,
          setName: current.setName,
          setCode: current.setCode,
          collectorNumber: current.collectorNumber,
          language: current.language,
          finish: current.finish,
          quantity: nextQty,
          condition: current.condition,
          imageUri: current.imageUri ?? imageUri,
          dateAdded: DateTime.fromMillisecondsSinceEpoch(nextDateMs, isUtc: true),
          cardJson: current.cardJson ?? cardJson,
          priceDate:
              current.priceDate ??
              (priceDateMs == null
                  ? null
                  : DateTime.fromMillisecondsSinceEpoch(
                      priceDateMs,
                      isUtc: true,
                    )),
        );
        synced += 1;
      }
    }
    _writeLocalCacheSync(deletedCardsCacheKey, jsonEncode(localTombstones));
    _writeLocalCacheSync(cardUpdatedAtCacheKey, jsonEncode(localUpdated));
    await _flush(const {_WebDomain.meta, _WebDomain.collection});
    return synced;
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

  void _writeLocalCacheSync(String key, String body) {
    _localPrefs[key] = CacheEntry(body, DateTime.utc(2099));
  }

  Map<String, int> _readTombstonesSync(
    String key, {
    bool lowercaseKeys = false,
  }) {
    final entry = _localPrefs[key];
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
  Future<CacheEntry?> readCache(String key) async {
    if (key.startsWith('mtg-local:')) {
      return _localPrefs[key];
    }
    return _ephemeralCache[key];
  }

  /// Reads multiple cache entries in a single pass.
  static Future<Map<String, CacheEntry>> readCacheBatch(
    CollectionStore store,
    List<String> keys,
  ) async {
    final out = <String, CacheEntry>{};
    for (final key in keys) {
      final entry = await store.readCache(key);
      if (entry != null) out[key] = entry;
    }
    return out;
  }

  @override
  Future<void> writeCache(String key, CacheEntry entry) async {
    if (key.startsWith('mtg-local:')) {
      _localPrefs[key] = entry;
      await _flush(const {_WebDomain.meta});
      return;
    }
    final size = utf8.encode(entry.body).length;
    if (size > 32 * 1024 * 1024) {
      throw StateError('Resposta excede orçamento de cache.');
    }
    _ephemeralBytes -= _ephemeralSizes.remove(key) ?? 0;
    _ephemeralCache.remove(key);
    _ephemeralSizes[key] = size;
    _ephemeralCache[key] = entry;
    _ephemeralBytes += size;
    while (_ephemeralSizes.length > 512 || _ephemeralBytes > 32 * 1024 * 1024) {
      final oldest = _ephemeralSizes.keys.first;
      _ephemeralBytes -= _ephemeralSizes.remove(oldest)!;
      _ephemeralCache.remove(oldest);
    }
    await _flush(const {_WebDomain.apiCache});
  }
}

class _StoredDraft {
  const _StoredDraft({required this.id, required this.body, this.photo});
  final String id;
  final String body;
  final Uint8List? photo;
}

class _WebPersistence {
  _WebPersistence._(this._db, this._storeName, this._storageKey);

  final JSObject? _db;
  final String _storeName;
  final String _storageKey;

  static Future<_WebPersistence> open({
    required String dbName,
    required String storeName,
    required String storageKey,
  }) async {
    final db = await _openIndexedDb(dbName, storeName);
    return _WebPersistence._(db, storeName, storageKey);
  }

  static Future<JSObject?> _openIndexedDb(String dbName, String storeName) async {
    try {
      final idb = globalContext['indexedDB'];
      if (idb == null || idb.isUndefinedOrNull) return null;
      final req = (idb as JSObject).callMethod(
        'open'.toJS,
        dbName.toJS,
        1.toJS,
      );
      if (req == null || req.isUndefinedOrNull) return null;
      final openReq = req as JSObject;
      final completer = Completer<JSObject?>();

      openReq.setProperty(
        'onupgradeneeded'.toJS,
        ((JSAny? _) {
          try {
            final db = openReq['result'];
            if (db != null && !db.isUndefinedOrNull) {
              final dbObj = db as JSObject;
              final names = dbObj['objectStoreNames'] as JSObject?;
              final exists =
                  (names?.callMethod('contains'.toJS, storeName.toJS)
                          as JSBoolean?)
                      ?.toDart ??
                  false;
              if (!exists) {
                dbObj.callMethod('createObjectStore'.toJS, storeName.toJS);
              }
            }
          } catch (_) {}
        }).toJS,
      );
      openReq.setProperty(
        'onsuccess'.toJS,
        ((JSAny? _) {
          if (!completer.isCompleted) {
            final res = openReq['result'];
            completer.complete(
              res == null || res.isUndefinedOrNull ? null : res as JSObject,
            );
          }
        }).toJS,
      );
      openReq.setProperty(
        'onerror'.toJS,
        ((JSAny? _) {
          if (!completer.isCompleted) completer.complete(null);
        }).toJS,
      );
      openReq.setProperty(
        'onblocked'.toJS,
        ((JSAny? _) {
          if (!completer.isCompleted) completer.complete(null);
        }).toJS,
      );

      return await completer.future.timeout(
        const Duration(seconds: 3),
        onTimeout: () => null,
      );
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, String>> readBatch(List<String> keys) async {
    if (keys.isEmpty) return const {};
    final db = _db;
    if (db != null) {
      try {
        final tx = db.callMethod(
          'transaction'.toJS,
          _storeName.toJS,
          'readonly'.toJS,
        ) as JSObject;
        final store =
            tx.callMethod('objectStore'.toJS, _storeName.toJS) as JSObject;
        final out = <String, String>{};
        final completer = Completer<Map<String, String>>();
        tx.setProperty(
          'oncomplete'.toJS,
          ((JSAny? _) {
            if (!completer.isCompleted) completer.complete(out);
          }).toJS,
        );
        tx.setProperty(
          'onerror'.toJS,
          ((JSAny? _) {
            if (!completer.isCompleted) completer.complete(const {});
          }).toJS,
        );
        tx.setProperty(
          'onabort'.toJS,
          ((JSAny? _) {
            if (!completer.isCompleted) completer.complete(const {});
          }).toJS,
        );
        for (final key in keys) {
          final req = store.callMethod('get'.toJS, key.toJS) as JSObject;
          req.setProperty(
            'onsuccess'.toJS,
            ((JSAny? _) {
              final val = req['result'];
              if (val != null && val.isA<JSString>()) {
                out[key] = (val as JSString).toDart;
              }
            }).toJS,
          );
        }
        final idbResult = await completer.future.timeout(
          const Duration(seconds: 3),
          onTimeout: () => const {},
        );
        if (idbResult.isNotEmpty) return idbResult;
      } catch (_) {}
    }
    return _readLocalStorageBatch(keys);
  }

  Future<String?> readLegacy() async {
    final batch = await readBatch([_storageKey]);
    return batch[_storageKey];
  }

  Future<void> writeBatch(Map<String, String> entries) async {
    if (entries.isEmpty) return;
    final db = _db;
    if (db != null) {
      final tx = db.callMethod(
        'transaction'.toJS,
        _storeName.toJS,
        'readwrite'.toJS,
      ) as JSObject;
      final store =
          tx.callMethod('objectStore'.toJS, _storeName.toJS) as JSObject;
      final completer = Completer<void>();
      tx.setProperty(
        'oncomplete'.toJS,
        ((JSAny? _) {
          if (!completer.isCompleted) completer.complete();
        }).toJS,
      );
      tx.setProperty(
        'onerror'.toJS,
        ((JSAny? _) {
          if (!completer.isCompleted) {
            completer.completeError(
              StateError(
                'Falha ao gravar no armazenamento do navegador (quota ou transação abortada).',
              ),
            );
          }
        }).toJS,
      );
      tx.setProperty(
        'onabort'.toJS,
        ((JSAny? _) {
          if (!completer.isCompleted) {
            completer.completeError(
              StateError(
                'Falha ao gravar no armazenamento do navegador (quota ou transação abortada).',
              ),
            );
          }
        }).toJS,
      );
      for (final entry in entries.entries) {
        store.callMethod('put'.toJS, entry.value.toJS, entry.key.toJS);
      }
      await completer.future.timeout(
        const Duration(seconds: 5),
        onTimeout: () {
          throw StateError(
            'Tempo esgotado ao gravar no armazenamento do navegador.',
          );
        },
      );
      return;
    }
    _writeLocalStorageBatch(entries);
  }

  Map<String, String> _readLocalStorageBatch(List<String> keys) {
    final out = <String, String>{};
    try {
      final ls = globalContext['localStorage'];
      if (ls == null || ls.isUndefinedOrNull) return out;
      final lsObj = ls as JSObject;
      for (final key in keys) {
        final val = lsObj.callMethod('getItem'.toJS, key.toJS);
        if (val != null && val.isA<JSString>()) {
          out[key] = (val as JSString).toDart;
        }
      }
    } catch (_) {}
    return out;
  }

  void _writeLocalStorageBatch(Map<String, String> entries) {
    final ls = globalContext['localStorage'];
    if (ls == null || ls.isUndefinedOrNull) return;
    final lsObj = ls as JSObject;
    try {
      for (final entry in entries.entries) {
        lsObj.callMethod('setItem'.toJS, entry.key.toJS, entry.value.toJS);
      }
    } catch (_) {
      throw StateError(
        'Limite de armazenamento local do navegador atingido (localStorage).',
      );
    }
  }

  Future<void> close() async {
    try {
      _db?.callMethod('close'.toJS);
    } catch (_) {}
  }
}
