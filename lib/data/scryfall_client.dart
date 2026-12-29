import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart';

import '../domain/card_print.dart';
import 'api_cache.dart';
import 'bounded_response.dart';
import '../core/scan_performance.dart';

class ScryfallException implements Exception {
  const ScryfallException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Resultado explicita cache vencido para não tratar preços antigos como atuais.
class ScryfallResult<T> {
  const ScryfallResult(this.value, {this.stale = false});
  final T value;
  final bool stale;
}

class ScryfallClient {
  ScryfallClient({
    required this.cache,
    http.Client? client,
    this.requestTimeout = const Duration(seconds: 10),
    this.requestInterval = const Duration(milliseconds: 150),
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null {
    if (requestInterval < const Duration(milliseconds: 150)) {
      throw ArgumentError('Intervalo mínimo de 150 ms para consultas remotas.');
    }
  }
  final ApiCache cache;
  final Duration requestTimeout;
  final Duration requestInterval;
  final http.Client _client;
  final bool _ownsClient;
  Future<void> _tail = Future<void>.value();
  final _sharedReads =
      <String, Future<ScryfallResult<Map<String, dynamic>?>>>{};
  final _recent = LinkedHashMap<String, CacheEntry>();
  int _hotBytes = 0;
  int _queued = 0;
  int get queued => _queued;
  int get hotPayloadBytes => _hotBytes;
  bool _closed = false;
  DateTime? _lastRequest;
  DateTime? _blockedUntil;
  static const _ttl = Duration(days: 7);

  void _checkOpen() {
    if (_closed) throw const ScryfallException('Consulta encerrada.');
  }

  void _remember(String key, CacheEntry entry) {
    if (_closed) return;
    final previous = _recent.remove(key);
    if (previous != null) _hotBytes -= previous.body.length * 2;
    final size =
        entry.body.length *
        2; // Conservative UTF-16 payload budget, not a heap measurement.
    if (size > 8 * 1024 * 1024) return;
    _recent[key] = entry;
    _hotBytes += size;
    while (_recent.length > 128 || _hotBytes > 8 * 1024 * 1024) {
      _hotBytes -= _recent.remove(_recent.keys.first)!.body.length * 2;
    }
  }

  Future<ScryfallResult<CardPrint?>> cardById(String id) async {
    if (!RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(id))
      throw ArgumentError('Scryfall ID inválido.');
    final result = await _get(Uri.https('api.scryfall.com', '/cards/$id'));
    final card = result.value == null ? null : CardPrint(result.value!);
    if (card != null && card.id.toLowerCase() != id.toLowerCase())
      throw const ScryfallException('Impressão diferente da solicitada.');
    return ScryfallResult(card, stale: result.stale);
  }

  /// Atualiza em lote impressões pelo Scryfall ID (`POST /cards/collection`, até 75 IDs por lote).
  Future<List<CardPrint>> fetchCollectionPrintsBatch(
    Iterable<String> scryfallIds, {
    void Function(int fetched, int total)? onProgress,
  }) async {
    final uuidPattern = RegExp(r'^[0-9a-fA-F-]{36}$');
    final uniqueIds = <String>[];
    final seen = <String>{};
    for (final raw in scryfallIds) {
      final normalized = raw.trim().toLowerCase();
      if (!uuidPattern.hasMatch(normalized)) continue;
      if (seen.add(normalized)) {
        uniqueIds.add(normalized);
      }
    }
    if (uniqueIds.isEmpty) return const [];

    final results = <CardPrint>[];
    var processedIds = 0;
    for (var i = 0; i < uniqueIds.length; i += 75) {
      final end = (i + 75) < uniqueIds.length ? i + 75 : uniqueIds.length;
      final chunk = uniqueIds.sublist(i, end);

      _checkOpen();
      final last = _lastRequest;
      if (last != null) {
        final wait = requestInterval - DateTime.now().difference(last);
        if (wait > Duration.zero) {
          await Future<void>.delayed(wait);
        }
      }
      _checkOpen();
      _lastRequest = DateTime.now();

      final resp = await _client
          .post(
            Uri.https('api.scryfall.com', '/cards/collection'),
            headers: const {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
              'User-Agent': 'MTGVault/0.1 (Android collection catalog)',
            },
            body: jsonEncode({
              'identifiers': [
                for (final id in chunk) {'id': id},
              ],
            }),
          )
          .timeout(requestTimeout);
      if (resp.statusCode != 200) {
        throw ScryfallException(
          'Falha ao atualizar preços no Scryfall (${resp.statusCode}).',
        );
      }
      final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
      if (decoded is Map) {
        final data = decoded['data'] as List? ?? const [];
        for (final item in data) {
          if (item is Map) {
            try {
              results.add(CardPrint(Map<String, dynamic>.from(item)));
            } catch (_) {}
          }
        }
      }
      processedIds += chunk.length;
      onProgress?.call(processedIds, uniqueIds.length);
    }
    return results;
  }

  Future<ScryfallResult<CardPrint?>> exactPrint(
    String set,
    String number,
    String language,
  ) async {
    if ([set, number, language].any((value) => value.trim().isEmpty)) {
      throw ArgumentError('Set, número e idioma são obrigatórios.');
    }
    final uri = Uri(
      scheme: 'https',
      host: 'api.scryfall.com',
      pathSegments: [
        'cards',
        set.trim().toLowerCase(),
        number.trim(),
        language.trim().toLowerCase(),
      ],
    );
    final result = await _get(uri);
    final card = result.value == null ? null : CardPrint(result.value!);
    if (card != null &&
        (card.setCode != set.trim().toLowerCase() ||
            card.collectorNumber != number.trim() ||
            card.language != language.trim().toLowerCase())) {
      throw const ScryfallException(
        'A resposta não corresponde à impressão solicitada.',
      );
    }
    return ScryfallResult(card, stale: result.stale);
  }

  /// Retorna todas as páginas até o limite; nunca devolve lista truncada silenciosamente.
  Future<ScryfallResult<List<CardPrint>>> searchPrints(
    String query, {
    int maxPages = 4,
  }) async {
    if (query.trim().isEmpty || maxPages < 1)
      throw ArgumentError('Busca inválida.');
    Uri? next = Uri.https('api.scryfall.com', '/cards/search', {
      'q': '($query) game:paper',
      'unique': 'prints',
      'include_multilingual': 'true',
      'include_variations': 'true',
      'order': 'released',
      'dir': 'desc',
    });
    final cards = <String, CardPrint>{};
    var stale = false;
    for (var page = 0; next != null && page < maxPages; page++) {
      final result = await _get(next);
      stale = stale || result.stale;
      final json = result.value;
      if (json == null) {
        if (page > 0)
          throw const ScryfallException('Página de resultados indisponível.');
        next = null;
        break;
      }
      for (final item in (json['data'] as List)) {
        final card = CardPrint(Map<String, dynamic>.from(item as Map));
        if (card.isPaper) cards[card.id] = card;
      }
      next = json['has_more'] == true
          ? Uri.parse(json['next_page'] as String)
          : null;
      if (next != null &&
          (next.scheme != 'https' ||
              next.host != 'api.scryfall.com' ||
              next.path != '/cards/search' ||
              next.userInfo.isNotEmpty ||
              next.port != 443)) {
        throw const ScryfallException(
          'Paginação inválida recebida do Scryfall.',
        );
      }
    }
    if (next != null) {
      throw const ScryfallException(
        'Muitas impressões. Refine por edição ou idioma.',
      );
    }
    return ScryfallResult(cards.values.toList(growable: false), stale: stale);
  }

  Future<ScryfallResult<List<CardPrint>>> printsForOracle(String oracleId) {
    if (!RegExp(r'^[a-fA-F0-9-]{36}$').hasMatch(oracleId)) {
      throw ArgumentError('Oracle ID inválido.');
    }
    return searchPrints('oracleid:$oracleId');
  }

  Future<ScryfallResult<List<CardPrint>>> printsOf(
    String name, {
    int maxPages = 4,
  }) {
    final clean = name.trim().replaceAll('"', '').replaceAll('\\', '');
    if (clean.isEmpty) {
      throw ArgumentError('Nome obrigatório.');
    }
    return searchPrints('!"$clean"', maxPages: maxPages);
  }

  /// Busca aproximada identifica o Oracle; não determina impressão física.
  Future<ScryfallResult<CardPrint?>> fuzzyName(String name) async {
    if (name.trim().isEmpty) throw ArgumentError('Nome obrigatório.');
    final result = await _get(
      Uri.https('api.scryfall.com', '/cards/named', {'fuzzy': name}),
    );
    return ScryfallResult(
      result.value == null ? null : CardPrint(result.value!),
      stale: result.stale,
    );
  }

  /// The List/Mystery/promos podem preservar o rodapé de uma impressão anterior.
  Future<ScryfallResult<List<CardPrint>>> possibleReprints(
    CardPrint card,
  ) async {
    if (!RegExp(r'^[a-fA-F0-9-]{36}$').hasMatch(card.oracleId)) {
      throw const ScryfallException(
        'Impressão sem Oracle ID para verificar reimpressões.',
      );
    }
    final result = await searchPrints(
      'oracleid:${card.oracleId} '
      '(set:plst or set:mb1 or set:fmb1 or set:mb2 or st:promo) lang:${card.language}',
    );
    final art = card.raw['illustration_id'];
    return ScryfallResult(
      result.value
          .where(
            (other) =>
                other.id != card.id &&
                (art == null ||
                    other.raw['illustration_id'] == null ||
                    art == other.raw['illustration_id']),
          )
          .toList(),
      stale: result.stale,
    );
  }

  Future<ScryfallResult<Map<String, dynamic>?>> _get(
    Uri uri, {
    bool refresh = false,
    bool Function()? current,
  }) async {
    _checkOpen();
    // Coalesce ordinary reads of one URI, while keeping download cancellation independent.
    if (!refresh && current == null) {
      final key = uri.toString();
      final hot = _recent[key];
      if (hot != null && hot.expiresAt.isAfter(DateTime.now())) {
        ScanPerformance.current?.count('api_memory_hits');
        debugPrint('MTG_API ${uri.path} cache=memory queue_wait=0ms');
        return _decode(hot, false);
      }
      final existing = _sharedReads[key];
      if (existing != null) {
        ScanPerformance.current?.count('api_shared_reads');
        return existing;
      }
      final read = _cachedOrQueued(uri).whenComplete(() {
        _sharedReads.remove(key);
      });
      _sharedReads[key] = read;
      return read;
    }
    return _cachedOrQueued(uri, refresh: refresh, current: current);
  }

  Future<ScryfallResult<Map<String, dynamic>?>> _cachedOrQueued(
    Uri uri, {
    bool refresh = false,
    bool Function()? current,
  }) async {
    void checkCurrent() {
      if (current != null && !current()) {
        throw const ScryfallException('Download cancelado.');
      }
    }

    checkCurrent();
    final cacheTiming = Stopwatch()..start();
    final key = uri.toString(), hot = _recent[uri.toString()];
    CacheEntry? stored = hot;
    if (stored == null) {
      try {
        stored = await cache.readCache(key);
      } catch (error) {
        debugPrint('MTG_API cache_read_failed type=${error.runtimeType}');
      }
    }
    ScanPerformance.current?.add('api_cache', cacheTiming.elapsedMicroseconds);
    checkCurrent();
    if (hot == null && stored != null) _remember(key, stored);
    if (!refresh &&
        stored != null &&
        stored.expiresAt.isAfter(DateTime.now())) {
      ScanPerformance.current?.count(
        hot == null ? 'api_disk_hits' : 'api_memory_hits',
      );
      debugPrint(
        'MTG_API ${uri.path} cache=${hot == null ? "disk" : "memory"} duration=${cacheTiming.elapsedMilliseconds}ms queue_wait=0ms',
      );
      return _decode(stored, false);
    }
    // Only requests needing the network enter the serialized transport queue.
    final queueTiming = Stopwatch()..start();
    _queued++;
    final previous = _tail;
    final done = Completer<void>();
    _tail = done.future;
    await previous;
    ScanPerformance.current?.add('api_queue', queueTiming.elapsedMicroseconds);
    try {
      debugPrint(
        'MTG_API ${uri.path} queue_wait=${queueTiming.elapsedMilliseconds}ms queued=$_queued',
      );
      _checkOpen();
      checkCurrent();
      return await _request(
        uri,
        refresh: refresh,
        storedBeforeQueue: stored,
        current: current,
      );
    } finally {
      _queued--;
      done.complete();
    }
  }

  ScryfallResult<Map<String, dynamic>?> _decode(CacheEntry entry, bool stale) {
    final json = jsonDecode(entry.body) as Map<String, dynamic>;
    return ScryfallResult(
      json['_not_found'] == true ? null : json,
      stale: stale,
    );
  }

  Future<ScryfallResult<Map<String, dynamic>?>> _request(
    Uri uri, {
    bool refresh = false,
    CacheEntry? storedBeforeQueue,
    bool Function()? current,
  }) async {
    final timing = Stopwatch()..start();
    final key = uri.toString();
    final hot = _recent[key];
    final stored = hot ?? storedBeforeQueue;
    if (hot == null && stored != null) _remember(key, stored);
    if (!refresh &&
        stored != null &&
        stored.expiresAt.isAfter(DateTime.now())) {
      debugPrint(
        'MTG_API ${uri.path} cache=${hot == null ? 'disk' : 'memory'} duration=${timing.elapsedMilliseconds}ms',
      );
      return _decode(stored, false);
    }
    if (_blockedUntil?.isAfter(DateTime.now()) == true) {
      if (stored != null) return _decode(stored, true);
      throw const ScryfallException(
        'Limite do Scryfall atingido. Aguarde antes de tentar novamente.',
      );
    }
    final last = _lastRequest;
    if (last != null) {
      final wait = requestInterval - DateTime.now().difference(last);
      if (wait > Duration.zero) {
        final rateTiming = Stopwatch()..start();
        await Future<void>.delayed(wait);
        ScanPerformance.current?.add(
          'api_rate_wait',
          rateTiming.elapsedMicroseconds,
        );
      }
    }
    if (current != null && !current()) {
      throw const ScryfallException('Download cancelado.');
    }
    _checkOpen();
    _lastRequest = DateTime.now();
    http.Response response;
    final transportTiming = Stopwatch()..start();
    ScanPerformance.current?.count('api_requests');
    try {
      final abort = Completer<void>();
      final timer = Timer(requestTimeout, () => abort.complete());
      try {
        final request = http.AbortableRequest(
          'GET',
          uri,
          abortTrigger: abort.future,
        );
        request.headers.addAll({
          'User-Agent': 'MTGVault/0.1 (Android collection catalog)',
          'Accept': 'application/json',
        });
        response = await _client
            .send(request)
            .then(
              (response) =>
                  readBoundedResponse(response, maxBytes: 8 * 1024 * 1024),
            )
            .timeout(requestTimeout);
      } finally {
        if (!abort.isCompleted) abort.complete();
        timer.cancel();
        ScanPerformance.current?.add(
          'api_network',
          transportTiming.elapsedMicroseconds,
        );
      }
    } on Exception {
      if (stored != null) return _decode(stored, true);
      throw const ScryfallException(
        'Sem conexão e sem dados em cache para esta consulta.',
      );
    }
    if (response.statusCode == 429) {
      final seconds = int.tryParse(response.headers['retry-after'] ?? '') ?? 60;
      _blockedUntil = DateTime.now().add(
        Duration(seconds: seconds.clamp(1, 3600).toInt()),
      );
      if (stored != null) return _decode(stored, true);
      throw const ScryfallException(
        'Limite do Scryfall atingido. Aguarde antes de tentar novamente.',
      );
    }
    if (response.statusCode >= 500 && stored != null)
      return _decode(stored, true);
    if (response.statusCode != 200 && response.statusCode != 404) {
      throw ScryfallException('Scryfall retornou erro ${response.statusCode}.');
    }
    final json = response.statusCode == 404
        ? <String, dynamic>{'_not_found': true}
        : jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    final entry = CacheEntry(
      jsonEncode(json),
      DateTime.now().add(
        response.statusCode == 404 ? const Duration(hours: 1) : _ttl,
      ),
    );
    try {
      await cache.writeCache(key, entry);
    } catch (error) {
      // Optional cache persistence cannot invalidate a successful lookup.
      debugPrint('MTG_API cache_write_failed type=${error.runtimeType}');
    }
    _remember(key, entry);
    debugPrint(
      'MTG_API ${uri.path} status=${response.statusCode} network_and_cache=${timing.elapsedMilliseconds}ms',
    );
    return _decode(entry, false);
  }

  Future<Map<String, dynamic>> editionInfo(String code) async {
    if (!RegExp(r'^[a-z0-9]{2,6}$').hasMatch(code))
      throw ArgumentError('Código inválido.');
    final result = await _get(Uri.https('api.scryfall.com', '/sets/$code'));
    if (result.value == null)
      throw const ScryfallException('Edição não encontrada.');
    return result.value!;
  }

  /// Pages of all paper printings, languages and variations; no per-card crawl.
  Future<List<CardPrint>> downloadEdition(
    String code, {
    required bool Function() current,
    required void Function(int count, int total, int bytes) progress,
  }) async {
    if (!RegExp(r'^[a-z0-9]{2,6}$').hasMatch(code))
      throw ArgumentError('Código inválido.');
    Uri? next = Uri.https('api.scryfall.com', '/cards/search', {
      'q': 'set:$code game:paper',
      'unique': 'prints',
      'include_multilingual': 'true',
      'include_variations': 'true',
    });
    final cards = <String, CardPrint>{};
    var bytes = 0, pages = 0;
    while (next != null) {
      if (!current()) throw const ScryfallException('Download cancelado.');
      if (++pages > 64)
        throw const ScryfallException(
          'Edição muito grande; nenhum dado parcial foi instalado.',
        );
      final result = await _get(next, refresh: true, current: current);
      if (!current()) throw const ScryfallException('Download cancelado.');
      if (result.stale || result.value == null)
        throw const ScryfallException(
          'Sem dados novos; a versão local foi preservada.',
        );
      final data = result.value!;
      bytes += utf8.encode(jsonEncode(data)).length;
      if (bytes > 20 * 1024 * 1024)
        throw const ScryfallException(
          'Download excede 20 MB; a versão local foi preservada.',
        );
      for (final item in data['data'] as List) {
        final card = CardPrint(Map<String, dynamic>.from(item as Map));
        if (card.isPaper && card.setCode == code) cards[card.id] = card;
      }
      progress(
        cards.length,
        data['total_cards'] as int? ?? cards.length,
        bytes,
      );
      next = data['has_more'] == true
          ? Uri.parse(data['next_page'] as String)
          : null;
      if (next != null &&
          (next.scheme != 'https' ||
              next.host != 'api.scryfall.com' ||
              next.path != '/cards/search' ||
              next.userInfo.isNotEmpty ||
              next.port != 443)) {
        throw const ScryfallException('Paginação inválida.');
      }
    }
    return cards.values.toList();
  }

  void close() {
    _closed = true;
    _recent.clear();
    _hotBytes = 0;
    if (_ownsClient) _client.close();
  }
}
