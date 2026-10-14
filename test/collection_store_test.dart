import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/domain/collection_card.dart';
import 'package:mtg_vault/data/collection_schema.dart';

CollectionCard entry({
  String id = 'print-a',
  String lang = 'en',
  CardFinish finish = CardFinish.nonfoil,
}) => CollectionCard(
  scryfallId: id,
  name: 'Lightning Bolt',
  setName: 'Magic 2011',
  setCode: 'm11',
  collectorNumber: '149',
  language: lang,
  finish: finish,
  dateAdded: DateTime.utc(2026),
);

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  test(
    'Adições concorrentes somam sem perda e variantes permanecem separadas',
    () async {
      final store = await CollectionStore.open(
        databasePath: inMemoryDatabasePath,
      );
      try {
        await Future.wait(List.generate(20, (_) => store.add(entry())));
        await store.add(entry(id: 'print-b'));
        await store.add(entry(lang: 'pt'));
        await store.add(entry(finish: CardFinish.foil));
        final cards = await store.list();
        expect(cards.length, 4);
        expect(
          cards
              .singleWhere(
                (c) =>
                    c.scryfallId == 'print-a' &&
                    c.language == 'en' &&
                    c.finish == CardFinish.nonfoil,
              )
              .quantity,
          20,
        );
        expect(await store.totalQuantity(), 23);
      } finally {
        await store.close();
      }
    },
  );
  test('Coleção e cache persistem depois de fechar o banco', () async {
    final folder = await Directory.systemTemp.createTemp('mtg_test_');
    final filename = '${folder.path}/collection.db';
    try {
      var store = await CollectionStore.open(databasePath: filename);
      await store.add(entry());
      await store.close();
      store = await CollectionStore.open(databasePath: filename);
      final saved = (await store.list()).single;
      expect(saved.quantity, 1);
      await store.setQuantity(saved.id!, 0);
      expect(await store.list(), isEmpty);
      await expectLater(store.setQuantity(saved.id!, -1), throwsArgumentError);
      await store.close();
    } finally {
      await folder.delete(recursive: true);
    }
  });
  test('Migração v2 conserva coleção preenchida', () async {
    final folder = await Directory.systemTemp.createTemp('mtg_migrate_');
    final filename = '${folder.path}/collection.db';
    try {
      final old = await openDatabase(
        filename,
        version: 2,
        onCreate: (db, version) async {
          await db.execute(
            CollectionSchema.createTable
                .replaceAll('  card_json TEXT,\n', '')
                .replaceAll('  price_date INTEGER,\n', ''),
          );
          await db.execute(CollectionSchema.createCache);
        },
      );
      final row = entry().toRow()
        ..remove('card_json')
        ..remove('price_date');
      await old.insert('collection', row);
      await old.close();
      final store = await CollectionStore.open(databasePath: filename);
      expect((await store.list()).single.quantity, 1);
      expect((await store.list()).single.cardJson, isNull);
      await store.add(entry());
      expect((await store.list()).single.quantity, 2);
      await store.close();
    } finally {
      await folder.delete(recursive: true);
    }
  });
}
