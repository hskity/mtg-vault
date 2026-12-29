import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'bounded_response.dart';

/// Cache de imagens oficiais na Web: o navegador já gerencia cache HTTP
/// das imagens de carta carregadas via `Image.network`.
abstract final class OfficialImages {
  static final cache = OfficialImageCache();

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

  static Future<Object?> load(String url) async => null;

  static Future<Uint8List?> loadBytes(String url) => cache.loadBytes(url);

  static void prefetch(Iterable<String?> urls) {}
}

class OfficialImageCache {
  OfficialImageCache({
    Object? folder,
    http.Client? client,
    this.concurrency = 4,
    this.maxPending = 32,
    this.diskBudgetBytes = 256 * 1024 * 1024,
    this.requestTimeout = const Duration(seconds: 8),
  }) : _client = client ?? http.Client();

  final int concurrency, maxPending, diskBudgetBytes;
  final Duration requestTimeout;
  final http.Client _client;
  int dropped = 0, peakPending = 0;

  int get active => 0;
  int get pending => 0;
  int get waiting => 0;
  String get diagnostics => 'images_web=true';

  Future<Uint8List?> loadBytes(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.scheme != 'https' ||
        !(uri.host == 'scryfall.io' || uri.host.endsWith('.scryfall.io')) ||
        uri.userInfo.isNotEmpty) {
      return null;
    }
    try {
      final res = await _client
          .send(http.Request('GET', uri))
          .then((r) => readBoundedResponse(r, maxBytes: 10 * 1024 * 1024))
          .timeout(requestTimeout);
      if (res.statusCode != 200 || res.bodyBytes.isEmpty) return null;
      return res.bodyBytes;
    } catch (_) {
      return null;
    }
  }

  void close() {
    _client.close();
  }
}
