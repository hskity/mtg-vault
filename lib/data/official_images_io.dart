import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';
import 'bounded_response.dart';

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

  static Future<Uint8List?> loadBytes(String url) async {
    final file = await load(url);
    return file == null ? null : file.readAsBytes();
  }

  static void prefetch(Iterable<String?> urls) {
    for (final url in urls.whereType<String>().take(12)) {
      unawaited(cache.load(thumbnail(url), background: true));
    }
  }
}

class OfficialImageCache {
  OfficialImageCache({
    required this.folder,
    http.Client? client,
    this.concurrency = 4,
    this.maxPending = 32,
    this.diskBudgetBytes = 256 * 1024 * 1024,
    this.requestTimeout = const Duration(seconds: 8),
  }) : assert(concurrency > 0),
       assert(maxPending >= concurrency),
       _client = client ?? http.Client();
  final Future<Directory> Function() folder;
  final int concurrency, maxPending, diskBudgetBytes;
  Future<void> _pruneTail = Future.value();
  final _diskEntries = LinkedHashMap<String, int>();
  bool _diskIndexed = false;
  int _diskBytes = 0;
  final Duration requestTimeout;
  int dropped = 0, peakPending = 0;
  bool _closed = false;
  int get active => _active;
  int get pending => _pending.length;
  int get waiting => _waiting.length;
  String get diagnostics =>
      "images_active=$active images_pending=$pending images_waiting=$waiting images_dropped=$dropped images_peak=$peakPending";
  final http.Client _client;
  Future<Directory>? _folder;
  final _pending = <String, Future<File?>>{};
  final _ready = LinkedHashMap<String, File>();
  final _waiting = Queue<Completer<void>>();
  int _active = 0;
  Future<File?> load(String url, {bool background = false}) {
    if (_closed) return Future.value(null);
    final cached = _ready[url];
    if (cached != null) return Future.value(cached);
    final existing = _pending[url];
    if (existing != null) return existing;
    // Optional prefetch never occupies every download slot or builds a backlog.
    // Demand requests retain a bounded queue and can retry from the UI.
    final limit = background ? (concurrency - 1) : maxPending;
    if (_pending.length >= limit) {
      dropped++;
      if (dropped == 1 || dropped % 32 == 0)
        debugPrint('MTG_IMAGES dropped background=$background $diagnostics');
      return Future.value(null);
    }
    final result = _load(url).whenComplete(() {
      _pending.remove(url);
    });
    _pending[url] = result;
    if (_pending.length > peakPending) peakPending = _pending.length;
    return result;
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
        if (_closed) return null;
        final abort = Completer<void>();
        final timer = Timer(requestTimeout, () => abort.complete());
        late http.Response response;
        try {
          response = await _client
              .send(
                http.AbortableRequest('GET', uri, abortTrigger: abort.future),
              )
              .then(
                (response) =>
                    readBoundedResponse(response, maxBytes: 10 * 1024 * 1024),
              )
              .timeout(requestTimeout);
        } finally {
          if (!abort.isCompleted) abort.complete();
          timer.cancel();
        }
        if (response.statusCode != 200 ||
            response.bodyBytes.isEmpty ||
            response.bodyBytes.length > 10 * 1024 * 1024)
          return null;
        partial = File('${file.path}.part');
        await partial.writeAsBytes(response.bodyBytes, flush: true);
        await partial.rename(file.path);
        final previousPrune = _pruneTail;
        final donePrune = Completer<void>();
        _pruneTail = donePrune.future;
        await previousPrune;
        try {
          await _prune(directory, file);
        } finally {
          donePrune.complete();
        }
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

  Future<void> _prune(Directory directory, File keep) async {
    // Index once, then maintain an incremental budget. No full historical scan per photo.
    if (!_diskIndexed) {
      _diskEntries.clear();
      _diskBytes = 0;
      final initial = <(File, FileStat)>[];
      await for (final entry in directory.list()) {
        if (entry is! File || entry.path.endsWith('.part')) continue;
        initial.add((entry, await entry.stat()));
      }
      initial.sort((a, b) => a.$2.modified.compareTo(b.$2.modified));
      for (final item in initial) {
        _diskEntries[item.$1.path] = item.$2.size;
        _diskBytes += item.$2.size;
      }
      _diskIndexed = true;
    }
    _diskBytes -= _diskEntries.remove(keep.path) ?? 0;
    final size = await keep.length();
    _diskEntries[keep.path] = size;
    _diskBytes += size;
    while (_diskBytes > diskBudgetBytes && _diskEntries.length > 1) {
      final oldest = _diskEntries.keys.first;
      if (oldest == keep.path) break;
      try {
        await File(oldest).delete();
      } catch (_) {
        _diskIndexed = false;
        break;
      }
      _diskBytes -= _diskEntries.remove(oldest)!;
      _ready.removeWhere((_, file) => file.path == oldest);
    }
  }

  void close() {
    _closed = true;
    _client.close();
  }
}
