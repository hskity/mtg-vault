import 'dart:io';
import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mtg_vault/data/official_images.dart';

class AbortClient extends http.BaseClient {
  int aborted = 0;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    await (request as http.AbortableRequest).abortTrigger;
    aborted++;
    throw http.RequestAbortedException(request.url);
  }
}

void main() {
  test(
    'Thumbnail keeps ID/query; cache deduplicates and persists across instances',
    () async {
      final folder = await Directory.systemTemp.createTemp('mtg_images_');
      int calls = 0;
      final client = MockClient((r) async {
        calls++;
        return http.Response.bytes([1, 2, 3], 200);
      });
      final cache = OfficialImageCache(
        folder: () async => folder,
        client: client,
      );
      const url = 'https://cards.scryfall.io/normal/front/a/b/print.jpg?123';
      final small = OfficialImages.thumbnail(url);
      expect(small, 'https://cards.scryfall.io/small/front/a/b/print.jpg?123');
      try {
        final files = await Future.wait([cache.load(small), cache.load(small)]);
        expect(calls, 1);
        expect(files.first?.path, files.last?.path);
        await cache.load(small);
        expect(calls, 1);
        final offline = OfficialImageCache(
          folder: () async => folder,
          client: MockClient(
            (r) async => throw const SocketException('offline'),
          ),
        );
        expect(await offline.load(small), isNotNull);
        offline.close();
        expect(await cache.load('https://example.com/card.jpg'), isNull);
        expect(calls, 1);
      } finally {
        cache.close();
        await folder.delete(recursive: true);
      }
    },
  );
  test(
    'Requests bounded and failed downloads retry without poisoning cache',
    () async {
      final folder = await Directory.systemTemp.createTemp('mtg_images_queue_');
      int active = 0, peak = 0, calls = 0;
      bool failed = false;
      final cache = OfficialImageCache(
        folder: () async => folder,
        concurrency: 2,
        client: MockClient((r) async {
          calls++;
          final fail = r.url.path.endsWith('/0.jpg') && !failed;
          if (fail) failed = true;
          active++;
          if (active > peak) peak = active;
          await Future<void>.delayed(const Duration(milliseconds: 10));
          active--;
          return http.Response.bytes([1], fail ? 500 : 200);
        }),
      );
      try {
        const root = 'https://cards.scryfall.io/small/front/a/b/';
        await Future.wait(List.generate(5, (i) => cache.load('$root$i.jpg')));
        expect(peak, 2);
        expect(await cache.load('${root}0.jpg'), isNotNull);
        expect(calls, 6);
      } finally {
        cache.close();
        await folder.delete(recursive: true);
      }
    },
  );
  test(
    '100 prefetches do not queue; foreground keeps a reserved slot and duplicates join',
    () async {
      final folder = await Directory.systemTemp.createTemp('mtg_prefetch_');
      final release = Completer<void>();
      var calls = 0;
      final cache = OfficialImageCache(
        folder: () async => folder,
        client: MockClient((r) async {
          calls++;
          await release.future;
          return http.Response.bytes([1], 200);
        }),
      );
      const root = 'https://cards.scryfall.io/small/front/a/b/';
      final tasks = List.generate(
        100,
        (i) => cache.load('$root$i.jpg', background: true),
      );
      expect(cache.pending, 3);
      expect(cache.dropped, 97);
      final duplicate = cache.load('${root}0.jpg');
      final visible = cache.load('${root}visible.jpg');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(calls, 4);
      expect(cache.waiting, 0);
      release.complete();
      final files = await Future.wait(tasks);
      expect(files.whereType<File>(), hasLength(3));
      expect(await duplicate, isNotNull);
      expect(await visible, isNotNull);
      expect(cache.pending, 0);
      expect(cache.active, 0);
      // Dropped images remain retryable instead of poisoning the cache.
      expect(await cache.load('${root}99.jpg'), isNotNull);
      cache.close();
      expect(await cache.load('${root}0.jpg'), isNull);
      await folder.delete(recursive: true);
    },
  );
  test('Demand queue has a finite admission budget and drains', () async {
    final folder = await Directory.systemTemp.createTemp('mtg_demand_');
    final release = Completer<void>();
    final cache = OfficialImageCache(
      folder: () async => folder,
      concurrency: 2,
      maxPending: 6,
      client: MockClient((r) async {
        await release.future;
        return http.Response.bytes([1], 200);
      }),
    );
    final tasks = List.generate(
      100,
      (i) => cache.load('https://cards.scryfall.io/small/$i.jpg'),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(cache.pending, 6);
    expect(cache.waiting, 4);
    expect(cache.dropped, 94);
    release.complete();
    expect((await Future.wait(tasks)).whereType<File>(), hasLength(6));
    expect(cache.pending, 0);
    expect(cache.waiting, 0);
    expect(cache.active, 0);
    cache.close();
    await folder.delete(recursive: true);
  });
  test(
    'Image timeout signals transport abort and releases slot for retry',
    () async {
      final folder = await Directory.systemTemp.createTemp('mtg_abort_');
      final client = AbortClient();
      final cache = OfficialImageCache(
        folder: () async => folder,
        client: client,
        requestTimeout: const Duration(milliseconds: 20),
      );
      const url = 'https://cards.scryfall.io/small/timeout.jpg';
      expect(await cache.load(url), isNull);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(client.aborted, 1);
      expect(cache.pending, 0);
      expect(cache.active, 0);
      expect(await cache.load(url), isNull);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(client.aborted, 2);
      cache.close();
      await folder.delete(recursive: true);
    },
  );
  test(
    'Disk cache budget evicts old file and makes its memory entry retryable',
    () async {
      final folder = await Directory.systemTemp.createTemp('mtg_budget_');
      var calls = 0;
      final cache = OfficialImageCache(
        folder: () async => folder,
        diskBudgetBytes: 5,
        client: MockClient((r) async {
          calls++;
          return http.Response.bytes([1, 2, 3], 200);
        }),
      );
      const root = 'https://cards.scryfall.io/small/';
      final first = await cache.load('${root}a.jpg');
      await cache.load('${root}b.jpg');
      expect(await first!.exists(), false);
      expect(await cache.load('${root}a.jpg'), isNotNull);
      expect(calls, 3);
      cache.close();
      await folder.delete(recursive: true);
    },
  );
}
