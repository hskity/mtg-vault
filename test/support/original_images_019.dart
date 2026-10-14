import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';

/// Small official images for gallery tiles; full resolution remains available in details.
abstract final class OfficialImages {
  static final cache = OfficialImageCache(
    folder: () async =>
        Directory(path.join(await getDatabasesPath(), 'official_images')),
  );
  static String thumbnail(String url) {
    final uri = Uri.tryParse(url);
    if (uri != null &&
        (uri.host == 'scryfall.io' || uri.host.endsWith('.scryfall.io'))) {
      return uri
          .replace(
            path: uri.path
                .replaceFirst('/normal/', '/small/')
                .replaceFirst('/large/', '/small/'),
          )
          .toString();
    }
    return url;
  }

  static Future<File?> load(String url) => cache.load(url);
  static void prefetch(Iterable<String?> urls) {
    for (final url in urls.whereType<String>().take(12)) {
      unawaited(load(thumbnail(url)));
    }
  }
}

class OfficialImageCache {
  OfficialImageCache({
    required this.folder,
    http.Client? client,
    this.concurrency = 4,
  }) : _client = client ?? http.Client();
  final Future<Directory> Function() folder;
  final int concurrency;
  final http.Client _client;
  Future<Directory>? _folder;
  final _pending = <String, Future<File?>>{};
  final _ready = LinkedHashMap<String, File>();
  final _waiting = Queue<Completer<void>>();
  int _active = 0;
  int get active => _active;
  int get pending => _pending.length;
  int get waiting => _waiting.length;
  Future<File?> load(String url) {
    final cached = _ready[url];
    if (cached != null) return Future.value(cached);
    return _pending.putIfAbsent(
      url,
      () => _load(url).whenComplete(() {
        _pending.remove(url);
      }),
    );
  }

  Future<void> _acquire() async {
    if (_active < concurrency) {
      _active++;
      return;
    }
    final waiter = Completer<void>();
    _waiting.add(waiter);
    await waiter.future;
  }

  void _release() {
    if (_waiting.isNotEmpty) {
      _waiting.removeFirst().complete();
    } else {
      _active--;
    }
  }

  Future<File?> _load(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.scheme != 'https' ||
        !(uri.host == 'scryfall.io' || uri.host.endsWith('.scryfall.io')) ||
        uri.userInfo.isNotEmpty ||
        uri.port != 443)
      return null;
    final safeName = uri.path.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    if (safeName.length > 220 || safeName.isEmpty) return null;
    File? partial;
    bool acquired = false;
    try {
      final directory = await (_folder ??= folder());
      await directory.create(recursive: true);
      final file = File(path.join(directory.path, safeName));
      if (!await file.exists()) {
        await _acquire();
        acquired = true;
        final response = await _client
            .get(uri)
            .timeout(const Duration(seconds: 8));
        if (response.statusCode != 200 ||
            response.bodyBytes.isEmpty ||
            response.bodyBytes.length > 10 * 1024 * 1024)
          return null;
        partial = File('${file.path}.part');
        await partial.writeAsBytes(response.bodyBytes, flush: true);
        await partial.rename(file.path);
      }
      if (_ready.length >= 512) _ready.remove(_ready.keys.first);
      _ready[url] = file;
      return file;
    } catch (_) {
      _folder = null;
      return null;
    } finally {
      if (acquired) _release();
      try {
        if (partial != null && await partial.exists()) await partial.delete();
      } catch (_) {}
    }
  }

  void close() => _client.close();
}
