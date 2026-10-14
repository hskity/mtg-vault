import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mtg_vault/data/api_cache.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'collection_store_test.dart' show entry;
import 'scryfall_client_test.dart' show card;

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  test(
    'Reopened SQLite cache and collection write bypass a held HTTP miss',
    () async {
      final folder = await Directory.systemTemp.createTemp('mtg_sqlite_cache_');
      var store = await CollectionStore.open(
        databasePath: '${folder.path}/vault.db',
      );
      final release = Completer<void>(), entered = Completer<void>();
      final client = MockClient((_) async {
        entered.complete();
        await release.future;
        return http.Response(jsonEncode(card('network', number: '999')), 200);
      });
      ScryfallClient? api;
      Future<Object?>? pending;
      try {
        await store.writeCache(
          'https://api.scryfall.com/cards/m11/149/en',
          CacheEntry(
            jsonEncode(card('cached')),
            DateTime.now().add(const Duration(days: 1)),
          ),
        );
        await store.close();
        store = await CollectionStore.open(
          databasePath: '${folder.path}/vault.db',
        );
        api = ScryfallClient(cache: store, client: client);
        pending = api.exactPrint('m11', '999', 'en');
        await entered.future;
        final results = await Future.wait([
          api.exactPrint('m11', '149', 'en'),
          store.add(entry()),
        ]).timeout(const Duration(seconds: 2));
        expect((results.first as ScryfallResult).value.id, 'cached');
        expect(await store.totalQuantity(), 1);
        expect(api.queued, 1);
      } finally {
        release.complete();
        await pending;
        api?.close();
        client.close();
        await store.close();
        await folder.delete(recursive: true);
      }
    },
  );
}
