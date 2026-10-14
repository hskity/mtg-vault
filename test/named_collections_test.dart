import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/data/collection_schema.dart';
import 'collection_store_test.dart' show entry;
import 'scan_session_test.dart' show draft;

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  test(
    'Same printing merges only inside chosen collection; invalid destination retains drafts',
    () async {
      final store = await CollectionStore.open(
        databasePath: inMemoryDatabasePath,
      );
      try {
        final trades = await store.createCollection('Trocas');
        expect((await store.createCollection(' trocas ')).id, trades.id);
        await store.add(entry());
        await store.saveScanDraft(draft('1'));
        await store.saveScanDraft(draft('2'));
        await expectLater(
          store.commitScanDrafts(collectionId: 999),
          throwsA(isA<DatabaseException>()),
        );
        expect((await store.loadScanDrafts()).length, 2);
        expect(await store.totalQuantity(), 1);
        expect(await store.commitScanDrafts(collectionId: trades.id), 2);
        expect((await store.list(collectionId: 1)).single.quantity, 1);
        expect((await store.list(collectionId: trades.id)).single.quantity, 2);
        expect(
          (await store.list(collectionId: trades.id)).single.collectionId,
          trades.id,
        );
        await store.saveScanDraft(draft('3'));
        await store.commitScanDrafts(collectionId: trades.id);
        expect((await store.list(collectionId: trades.id)).single.quantity, 3);
        expect(await store.commitScanDrafts(collectionId: trades.id), 0);
      } finally {
        await store.close();
      }
    },
  );
  test(
    'Real v4 migration preserves collection IDs, quantities, metadata, cache and pending session',
    () async {
      final folder = await Directory.systemTemp.createTemp('mtg_v4_');
      final path = '${folder.path}/db';
      final old = await openDatabase(
        path,
        version: 4,
        onCreate: (db, _) async {
          await db.execute(
            CollectionSchema.createTable
                .replaceAll(
                  '  collection_id INTEGER NOT NULL DEFAULT 1 REFERENCES collections(id),\n',
                  '',
                )
                .replaceAll('UNIQUE(collection_id,', 'UNIQUE('),
          );
          await db.execute(CollectionSchema.createDrafts);
          await db.execute(CollectionSchema.createCache);
          await db.execute(
            'CREATE INDEX collection_name ON collection(name COLLATE NOCASE)',
          );
        },
      );
      final row = entry().toRow()..remove('collection_id');
      row['id'] = 42;
      row['quantity'] = 7;
      row['card_json'] = '{"name":"Lightning Bolt"}';
      await old.insert('collection', row);
      await old.insert('scan_drafts', draft('pending').toRow());
      await old.insert('api_cache', {
        'key': 'x',
        'body': 'cached',
        'expires_at': DateTime.utc(2030).millisecondsSinceEpoch,
      });
      await old.close();
      final store = await CollectionStore.open(databasePath: path);
      try {
        final card = (await store.list()).single;
        expect(card.id, 42);
        expect(card.quantity, 7);
        expect(card.collectionId, 1);
        expect(card.englishName, 'Lightning Bolt');
        expect((await store.collections()).single.name, 'Minha coleção');
        expect((await store.readCache('x'))?.body, 'cached');
        expect((await store.loadScanDrafts()).single.id, 'pending');
        await store.add(entry());
        expect((await store.list()).single.quantity, 8);
        await store.close();
        final reopened = await CollectionStore.open(databasePath: path);
        expect((await reopened.list()).single.quantity, 8);
        await reopened.close();
      } finally {
        await folder.delete(recursive: true);
      }
    },
  );
}
