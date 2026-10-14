import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/data/api_cache.dart';
import 'package:mtg_vault/domain/scan_draft.dart';
import 'package:mtg_vault/domain/collection_card.dart';
import 'recognition_test.dart' show fixture;

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  test(
    'JSON antigo migra condição, unresolved persiste e bloqueia confirmação',
    () async {
      final store = await CollectionStore.open(
        databasePath: inMemoryDatabasePath,
      );
      try {
        final d = ScanDraft(
          id: 'a',
          candidates: [fixture('a', 'm11')],
          selected: fixture('a', 'm11'),
          date: DateTime.now(),
          identity: ['a'],
        );
        final row = d.toRow();
        final body = jsonDecode(row['body'] as String) as Map;
        body.remove('condition');
        row['body'] = jsonEncode(body);
        expect(ScanDraft.fromRow(row).condition, CardCondition.unspecified);
        final unresolved = ScanDraft(
          id: 'b',
          candidates: [],
          date: DateTime.now(),
          identity: [],
          photo: Uint8List.fromList([1, 2]),
        );
        await store.saveScanDrafts([d, unresolved]);
        expect((await store.loadScanDrafts()).last.unresolved, true);
        await expectLater(store.commitScanDrafts(), throwsStateError);
        expect(await store.totalQuantity(), 0);
        expect(await store.loadScanDrafts(), hasLength(2));
      } finally {
        await store.close();
      }
    },
  );
  test(
    'Cópia explícita preserva atributos e remoção desfaz somente a cópia',
    () async {
      final store = await CollectionStore.open(
        databasePath: inMemoryDatabasePath,
      );
      try {
        final d = ScanDraft(
          id: 'a',
          candidates: [fixture('a', 'm11')],
          selected: fixture('a', 'm11'),
          date: DateTime.now(),
          identity: ['a'],
          condition: CardCondition.lp,
          language: 'pt',
          foil: true,
        );
        final clone = d.duplicate('b');
        await store.saveScanDrafts([d, clone]);
        expect(clone.toCollection().condition, CardCondition.lp);
        expect(clone.language, 'pt');
        expect(clone.finish, CardFinish.foil);
        await store.removeScanDraft('b');
        expect((await store.loadScanDrafts()).single.id, 'a');
        await store.commitScanDrafts();
        expect((await store.list()).single.condition, CardCondition.lp);
      } finally {
        await store.close();
      }
    },
  );
  test(
    'Transação de edição em lote reverte todas as alterações após falha',
    () async {
      final folder = await Directory.systemTemp.createTemp('mtg_atomic_');
      final location = '${folder.path}/test.db';
      final store = await CollectionStore.open(databasePath: location);
      try {
        final d = ScanDraft(
          id: 'a',
          candidates: [fixture('a', 'm11')],
          selected: fixture('a', 'm11'),
          date: DateTime.now(),
          identity: ['a'],
        );
        await store.saveScanDraft(d);
        final db = await databaseFactory.openDatabase(location);
        await db.execute(
          "CREATE TRIGGER reject_b BEFORE INSERT ON scan_drafts WHEN NEW.id = 'b' BEGIN SELECT RAISE(ABORT, 'simulated write failure'); END;",
        );
        final bad = ScanDraft(
          id: 'b',
          candidates: [fixture('b', 'm11')],
          date: DateTime.now(),
          identity: [],
        );
        d.language = 'pt';
        await expectLater(store.saveScanDrafts([d, bad]), throwsA(anything));
        expect((await store.loadScanDrafts()).single.language, 'und');
      } finally {
        await store.close();
        await folder.delete(recursive: true);
      }
    },
  );
  test(
    'Persistent API cache has finite budget and preserves local edition data',
    () async {
      final store = await CollectionStore.open(
        databasePath: inMemoryDatabasePath,
      );
      try {
        final expiry = DateTime.now().add(const Duration(days: 7));
        await store.writeCache(
          'mtg-local:edition:m11',
          CacheEntry('local', expiry),
        );
        for (var i = 0; i < 520; i++) {
          await store.writeCache(
            'https://api.scryfall.com/test/$i',
            CacheEntry('$i', expiry),
          );
        }
        expect(
          await store.readCache('https://api.scryfall.com/test/0'),
          isNull,
        );
        expect(
          (await store.readCache('https://api.scryfall.com/test/519'))!.body,
          '519',
        );
        expect((await store.readCache('mtg-local:edition:m11'))!.body, 'local');
      } finally {
        await store.close();
      }
    },
  );
}
