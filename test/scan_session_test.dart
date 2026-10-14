import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/data/collection_schema.dart';
import 'package:mtg_vault/domain/scan_draft.dart';

import 'recognition_test.dart' show fixture;

ScanDraft draft(String id, {bool ambiguous = false}) => ScanDraft(
  id: id,
  candidates: [fixture('a', 'm11'), if (ambiguous) fixture('b', 'clb')],
  selected: ambiguous ? null : fixture('a', 'm11'),
  date: DateTime.utc(2026),
  identity: ['bolt'],
  photo: Uint8List.fromList([1, 2, 3]),
);
void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  test(
    'Reset descarta somente sessão, persiste e permite iniciar outra',
    () async {
      final folder = await Directory.systemTemp.createTemp('mtg_reset_');
      final file = '${folder.path}/test.db';
      var store = await CollectionStore.open(databasePath: file);
      try {
        await store.saveScanDraft(draft('saved'));
        await store.commitScanDrafts();
        await store.saveScanDraft(draft('pending'));
        await store.resetScanSession();
        expect(await store.loadScanDrafts(), isEmpty);
        expect(await store.totalQuantity(), 1);
        await store.close();
        store = await CollectionStore.open(databasePath: file);
        expect(await store.loadScanDrafts(), isEmpty);
        expect(await store.totalQuantity(), 1);
        await store.saveScanDraft(draft('fresh'));
        expect((await store.loadScanDrafts()).length, 1);
      } finally {
        await store.close();
        await folder.delete(recursive: true);
      }
    },
  );
  test(
    'Sessão persiste fora da coleção; lote atômico e repetição não duplica',
    () async {
      final folder = await Directory.systemTemp.createTemp('mtg_session_');
      final file = '${folder.path}/test.db';
      var store = await CollectionStore.open(databasePath: file);
      try {
        await store.saveScanDraft(draft('1'));
        await store.saveScanDraft(draft('2', ambiguous: true));
        expect(await store.totalQuantity(), 0);
        await store.close();
        store = await CollectionStore.open(databasePath: file);
        final restored = await store.loadScanDrafts();
        expect(restored.length, 2);
        expect(restored.first.photo, [1, 2, 3]);
        expect(restored.first.language, 'und');
        expect(restored.first.inferred, isFalse);
        final suggested = ScanDraft(
          id: 'suggested',
          candidates: [fixture('c', 'm11')],
          selected: fixture('c', 'm11'),
          date: DateTime.utc(2026),
          identity: ['print:c'],
          inferred: true,
        );
        await store.saveScanDraft(suggested);
        expect((await store.loadScanDrafts()).last.inferred, isTrue);
        await store.removeScanDraft(suggested.id);
        await expectLater(store.commitScanDrafts(), throwsStateError);
        expect(await store.totalQuantity(), 0);
        expect((await store.loadScanDrafts()).length, 2);
        restored.last.selected = fixture('b', 'clb');
        restored.last.foil = true;
        await store.saveScanDraft(restored.last);
        expect(await store.commitScanDrafts(), 2);
        final cards = await store.list();
        expect(cards.length, 2);
        expect(cards.singleWhere((c) => c.scryfallId == 'b').foil, isTrue);
        expect(await store.commitScanDrafts(), 0);
        expect(await store.totalQuantity(), 2);
        await store.saveScanDraft(draft('3'));
        await store.saveScanDraft(draft('4'));
        await store.commitScanDrafts();
        expect(
          (await store.list()).singleWhere((c) => c.scryfallId == 'a').quantity,
          3,
        );
      } finally {
        await store.close();
        await folder.delete(recursive: true);
      }
    },
  );
  test('Migração v3 preserva coleção e cria pendências', () async {
    final folder = await Directory.systemTemp.createTemp('mtg_v3_');
    final file = '${folder.path}/test.db';
    final old = await openDatabase(
      file,
      version: 3,
      onCreate: (db, _) async {
        await db.execute(CollectionSchema.createTable);
        await db.execute(CollectionSchema.createCache);
      },
    );
    final original = draft('original').toCollection();
    await old.insert('collection', original.toRow());
    await old.close();
    final store = await CollectionStore.open(databasePath: file);
    try {
      expect(await store.totalQuantity(), 1);
      await store.saveScanDraft(draft('1'));
      expect((await store.loadScanDrafts()).length, 1);
    } finally {
      await store.close();
      await folder.delete(recursive: true);
    }
  });
}
