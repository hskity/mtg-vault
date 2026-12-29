import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/data/api_cache.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/data/collection_sync_codec.dart';
import 'package:mtg_vault/domain/achievements.dart';
import 'package:mtg_vault/domain/collection_card.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<CollectionStore> _openIsolatedStore() async {
  final dir = await Directory.systemTemp.createTemp('mtg_wave3a_codec_');
  final store = await CollectionStore.open(
    databasePath: '${dir.path}/vault.db',
  );
  addTearDown(() async {
    await store.close();
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  });
  return store;
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('collection_sync_codec', () {
    test('buildCollectionCardNaturalKey normalizes trim/case and preserves accents', () {
      final key = buildCollectionCardNaturalKey(
        collectionName: '  Coleção Épica  ',
        scryfallId: '  AbC-123-XYZ  ',
        language: '  PT-BR  ',
        finish: '  FOIL  ',
        condition: '  NEAR_MINT  ',
      );
      expect(key, 'coleção épica|abc-123-xyz|pt-br|foil|near_mint');

      final defaultsKey = buildCollectionCardNaturalKey(
        collectionName: '   ',
        scryfallId: 'uuid-1',
        language: '',
        finish: ' ',
        condition: '',
      );
      expect(defaultsKey, 'minha coleção|uuid-1|en|nonfoil|unspecified');
    });

    test('nextMonotonicCardTimestamp enforces strict monotonicity over updates, tombstones, and dateAdded', () {
      // Clock behind previous tombstone -> must advance strictly past tombstone.
      expect(
        nextMonotonicCardTimestamp(
          1000,
          2500,
          500,
          nowMs: 2000,
        ),
        2501,
      );

      // Equal to currentUpdated -> must advance by +1.
      expect(
        nextMonotonicCardTimestamp(
          3000,
          1000,
          500,
          nowMs: 3000,
        ),
        3001,
      );

      // Non-strict dateAdded allows equality when no higher tombstone exists.
      expect(
        nextMonotonicCardTimestamp(
          0,
          0,
          5000,
          strictAfterDateAdded: false,
          nowMs: 4000,
        ),
        5000,
      );

      // Strict after dateAdded forces > dateAddedMs even if clock <= dateAddedMs.
      expect(
        nextMonotonicCardTimestamp(
          0,
          0,
          5000,
          strictAfterDateAdded: true,
          nowMs: 5000,
        ),
        5001,
      );
    });

    test('parseSyncTombstoneMap handles mixed types, lowercaseKeys, and invalid entries', () {
      final parsed = parseSyncTombstoneMap({
        '  Deck Alpha  ': 12345,
        'deck alpha': 23456.0,
        'Deck Beta': '34567',
        'zero': 0,
        'negative': -10,
        'bad': 'not-a-number',
        '   ': 99999,
      }, lowercaseKeys: true);

      expect(parsed, {
        'deck alpha': 23456,
        'deck beta': 34567,
      });

      final caseSensitive = parseSyncTombstoneMap({
        '1700000000001': 555,
        'Deck Alpha': 777,
      }, lowercaseKeys: false);
      expect(caseSensitive, {
        '1700000000001': 555,
        'Deck Alpha': 777,
      });
    });

    test('mergeSyncTombstoneMaps supports LWW max merge and takeMin achievements merge', () {
      final local = {'a': 100, 'b': 300, 'invalid': 0};
      final remote = {'b': 250, 'c': 400, 'a': 150};

      expect(
        mergeSyncTombstoneMaps(local, remote),
        {'a': 150, 'b': 300, 'c': 400},
      );

      expect(
        mergeSyncTombstoneMaps(local, remote, takeMin: true),
        {'a': 100, 'b': 250, 'c': 400},
      );
    });

    test('parseSyncAchievementsMap parses numeric epochs and ISO-8601 strings in UTC', () {
      final parsed = parseSyncAchievementsMap({
        'pakal': 1700000000000,
        'blitz_win': 1700000005000.0,
        'combo_architect': '2025-01-15T12:30:00Z',
        '  ': 1700000000000,
        'broken': 'not-a-date',
      });

      expect(
        parsed['pakal'],
        DateTime.fromMillisecondsSinceEpoch(1700000000000, isUtc: true),
      );
      expect(
        parsed['blitz_win'],
        DateTime.fromMillisecondsSinceEpoch(1700000005000, isUtc: true),
      );
      expect(
        parsed['combo_architect'],
        DateTime.utc(2025, 1, 15, 12, 30),
      );
      expect(parsed.containsKey('broken'), isFalse);
      expect(parsed.length, 3);
    });

    test('CollectionStore maintains natural key and monotonic tombstone parity with codec', () async {
      final store = await _openIsolatedStore();
      final folder = await store.createCollection('Pasta Águia');
      final dateAdded = DateTime.utc(2026, 5, 1, 12, 0);

      final added = await store.add(
        CollectionCard(
          collectionId: folder.id,
          scryfallId: 'Scry-ABC-01',
          name: 'Sol Ring',
          setName: 'Commander Masters',
          setCode: 'cmm',
          collectorNumber: '401',
          language: 'PT',
          finish: CardFinish.foil,
          quantity: 1,
          condition: CardCondition.nm,
          dateAdded: dateAdded,
        ),
      );

      final expectedKey = buildCollectionCardNaturalKey(
        collectionName: '  PASTA ÁGUIA ',
        scryfallId: 'scry-abc-01',
        language: 'pt',
        finish: CardFinish.foil.name,
        condition: CardCondition.nm.name,
      );
      expect(
        expectedKey,
        'pasta águia|scry-abc-01|pt|foil|nm',
      );

      final updatedEntry = await store.readCache(
        CollectionStore.cardUpdatedAtCacheKey,
      );
      final updatedAfterAdd = parseSyncTombstoneMap(
        jsonDecode(updatedEntry!.body),
        lowercaseKeys: true,
      );
      final addTs = updatedAfterAdd[expectedKey]!;
      expect(addTs, greaterThanOrEqualTo(dateAdded.millisecondsSinceEpoch));

      await store.setQuantity(added.id!, 0);
      final deletedEntry = await store.readCache(
        CollectionStore.deletedCardsCacheKey,
      );
      final deletedAfterRemove = parseSyncTombstoneMap(
        jsonDecode(deletedEntry!.body),
        lowercaseKeys: true,
      );
      final deleteTs = deletedAfterRemove[expectedKey]!;
      expect(deleteTs, greaterThan(addTs));

      // Re-adding advances updated_at strictly past the delete tombstone and clears tombstone.
      await store.add(
        CollectionCard(
          collectionId: folder.id,
          scryfallId: 'Scry-ABC-01',
          name: 'Sol Ring',
          setName: 'Commander Masters',
          setCode: 'cmm',
          collectorNumber: '401',
          language: 'PT',
          finish: CardFinish.foil,
          quantity: 2,
          condition: CardCondition.nm,
          dateAdded: dateAdded,
        ),
      );

      final updatedAfterReadd = parseSyncTombstoneMap(
        jsonDecode((await store.readCache(CollectionStore.cardUpdatedAtCacheKey))!.body),
        lowercaseKeys: true,
      );
      final deletedAfterReadd = parseSyncTombstoneMap(
        jsonDecode((await store.readCache(CollectionStore.deletedCardsCacheKey))!.body),
        lowercaseKeys: true,
      );
      expect(updatedAfterReadd[expectedKey]!, greaterThan(deleteTs));
      expect(deletedAfterReadd.containsKey(expectedKey), isFalse);

      // Achievement takeMin parity via importHistorySnapshot.
      final earlier = DateTime.utc(2025, 1, 1);
      final later = DateTime.utc(2026, 1, 1);
      await store.writeCache(
        achievementsCacheKey,
        CacheEntry(
          jsonEncode({'pakal': later.millisecondsSinceEpoch}),
          DateTime.utc(2099),
        ),
      );
      await store.importHistorySnapshot({
        'revisions': const [],
        'matches': const [],
        'deleted_matches': const {},
        'achievements': {
          'pakal': earlier.millisecondsSinceEpoch,
          'blitz_win': later.toIso8601String(),
        },
      });
      final unlocked = decodeUnlockedAchievementsEntry(
        await store.readCache(achievementsCacheKey),
      );
      expect(unlocked['pakal'], earlier);
      expect(unlocked['blitz_win'], later);
    });
  });
}
