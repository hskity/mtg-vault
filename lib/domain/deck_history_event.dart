import 'dart:convert';
import 'dart:math';

import '../data/api_cache.dart';
import '../data/collection_store.dart';
import 'deck.dart';

/// Origens suportadas para eventos do histórico de alterações de deck.
abstract final class DeckHistorySource {
  static const String local = 'local';
  static const String archidekt = 'archidekt';
  static const String sync = 'sync';
}

/// Operações suportadas em eventos do histórico de alterações de deck.
abstract final class DeckHistoryOp {
  static const String addCard = 'add_card';
  static const String removeCard = 'remove_card';
  static const String setQty = 'set_qty';
  static const String changeZone = 'change_zone';
  static const String rename = 'rename';
  static const String externalSync = 'external_sync';
}

/// Evento append-only que registra uma alteração em um deck.
class DeckHistoryEvent {
  const DeckHistoryEvent({
    required this.eventId,
    required this.deckKey,
    required this.deckName,
    required this.timestampMs,
    required this.source,
    required this.op,
    required this.summary,
    this.diff = const <String, dynamic>{},
    this.baseHash,
  });

  final String eventId;
  final String deckKey;
  final String deckName;
  final int timestampMs;
  final String source;
  final String op;
  final String summary;
  final Map<String, dynamic> diff;
  final String? baseHash;

  static final Random _random = Random();
  static int _seq = 0;

  /// Normaliza o nome de um deck para uma chave estável entre dispositivos.
  static String deckKeyForName(String deckName, {int? deckId}) {
    final normalized = deckName.trim().toLowerCase();
    if (normalized.isNotEmpty) return normalized;
    if (deckId != null) return 'deck:$deckId';
    return 'deck:unknown';
  }

  /// Gera um identificador único para um evento de histórico.
  static String generateEventId({int? timestampMs}) {
    final ts = timestampMs ?? DateTime.now().toUtc().millisecondsSinceEpoch;
    _seq = (_seq + 1) & 0xFFFF;
    final rand = _random.nextInt(0x7FFFFFFF).toRadixString(36);
    return '${ts.toRadixString(36)}_${_seq.toRadixString(36)}_$rand';
  }

  /// Cria um novo [DeckHistoryEvent] preenchendo `eventId`, `deckKey` e `timestampMs`.
  factory DeckHistoryEvent.create({
    required Deck deck,
    required String source,
    required String op,
    required String summary,
    Map<String, dynamic> diff = const <String, dynamic>{},
    String? baseHash,
    int? timestampMs,
    String? eventId,
  }) {
    final ts = timestampMs ?? DateTime.now().toUtc().millisecondsSinceEpoch;
    return DeckHistoryEvent(
      eventId: (eventId != null && eventId.trim().isNotEmpty)
          ? eventId.trim()
          : generateEventId(timestampMs: ts),
      deckKey: deckKeyForName(deck.name, deckId: deck.id),
      deckName: deck.name.trim(),
      timestampMs: ts,
      source: source.trim().isEmpty ? DeckHistorySource.local : source.trim(),
      op: op.trim(),
      summary: summary.trim(),
      diff: Map<String, dynamic>.unmodifiable(diff),
      baseHash: (baseHash != null && baseHash.trim().isNotEmpty)
          ? baseHash.trim()
          : null,
    );
  }

  Map<String, dynamic> toJson() => {
    'event_id': eventId,
    'deck_key': deckKey,
    'deck_name': deckName,
    'timestamp_ms': timestampMs,
    'source': source,
    'op': op,
    'summary': summary,
    'diff': diff,
    if (baseHash != null) 'base_hash': baseHash,
  };

  static DeckHistoryEvent? tryFromJson(Map<String, dynamic> json) {
    final eventId = (json['event_id'] as String? ?? '').trim();
    final deckKey = (json['deck_key'] as String? ?? '').trim();
    final deckName = (json['deck_name'] as String? ?? '').trim();
    final op = (json['op'] as String? ?? '').trim();
    if (eventId.isEmpty || (deckKey.isEmpty && deckName.isEmpty) || op.isEmpty) {
      return null;
    }
    final rawTs = json['timestamp_ms'];
    final timestampMs = rawTs is int
        ? rawTs
        : (rawTs is num
              ? rawTs.toInt()
              : int.tryParse(rawTs?.toString() ?? '') ?? 0);
    final rawDiff = json['diff'];
    final diff = rawDiff is Map
        ? Map<String, dynamic>.from(rawDiff)
        : const <String, dynamic>{};
    final rawBaseHash = (json['base_hash'] as String?)?.trim();
    return DeckHistoryEvent(
      eventId: eventId,
      deckKey: deckKey.isNotEmpty ? deckKey : deckKeyForName(deckName),
      deckName: deckName,
      timestampMs: timestampMs,
      source: (json['source'] as String? ?? DeckHistorySource.local).trim(),
      op: op,
      summary: (json['summary'] as String? ?? '').trim(),
      diff: diff,
      baseHash: (rawBaseHash == null || rawBaseHash.isEmpty)
          ? null
          : rawBaseHash,
    );
  }

  factory DeckHistoryEvent.fromJson(Map<String, dynamic> json) {
    final parsed = tryFromJson(json);
    if (parsed == null) {
      throw const FormatException('DeckHistoryEvent JSON inválido.');
    }
    return parsed;
  }
}

/// Helpers de persistência local e merge de [DeckHistoryEvent] usando [CollectionStore].
abstract final class DeckHistoryStore {
  static const String cacheKey = 'mtg-local:deck_history_events';
  static final DateTime _neverExpires = DateTime.utc(2099);

  /// Decodifica uma lista JSON serializada de eventos.
  static List<DeckHistoryEvent> decodeList(String? rawBody) {
    if (rawBody == null || rawBody.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(rawBody);
      return parseSnapshotEvents(decoded);
    } catch (_) {
      return const [];
    }
  }

  /// Converte uma lista dinâmica (ex.: `snapshot['deck_events']`) em eventos válidos.
  static List<DeckHistoryEvent> parseSnapshotEvents(Object? rawEvents) {
    if (rawEvents is! List) return const [];
    final out = <DeckHistoryEvent>[];
    for (final item in rawEvents) {
      if (item is! Map) continue;
      final ev = DeckHistoryEvent.tryFromJson(Map<String, dynamic>.from(item));
      if (ev != null) out.add(ev);
    }
    return out;
  }

  /// Serializa eventos para armazenamento local.
  static String encodeList(List<DeckHistoryEvent> events) =>
      jsonEncode([for (final e in events) e.toJson()]);

  /// Faz merge append-only deduplicando por `eventId` e ordenando por `timestampMs`.
  static List<DeckHistoryEvent> mergeLists(
    List<DeckHistoryEvent> existing,
    List<DeckHistoryEvent> incoming,
  ) {
    final byId = <String, DeckHistoryEvent>{};
    for (final ev in existing) {
      byId.putIfAbsent(ev.eventId, () => ev);
    }
    for (final ev in incoming) {
      byId.putIfAbsent(ev.eventId, () => ev);
    }
    final merged = byId.values.toList(growable: false);
    merged.sort((a, b) {
      final cmp = a.timestampMs.compareTo(b.timestampMs);
      return cmp != 0 ? cmp : a.eventId.compareTo(b.eventId);
    });
    return merged;
  }

  /// Carrega todos os eventos armazenados localmente em [store].
  static Future<List<DeckHistoryEvent>> loadAll(CollectionStore store) async {
    final entry = await store.readCache(cacheKey);
    return decodeList(entry?.body);
  }

  /// Carrega os eventos associados a um [deck] específico.
  static Future<List<DeckHistoryEvent>> loadForDeck(
    CollectionStore store,
    Deck deck,
  ) async {
    final targetKey = DeckHistoryEvent.deckKeyForName(
      deck.name,
      deckId: deck.id,
    );
    final all = await loadAll(store);
    return all
        .where((e) => e.deckKey == targetKey)
        .toList(growable: false);
  }

  /// Adiciona um único evento ao histórico local sem duplicar `eventId`.
  static Future<void> append(
    CollectionStore store,
    DeckHistoryEvent event,
  ) async {
    final existing = await loadAll(store);
    final merged = mergeLists(existing, [event]);
    await store.writeCache(cacheKey, CacheEntry(encodeList(merged), _neverExpires));
  }

  /// Mescla eventos recebidos (ex.: de `/sync/history`) no cache local.
  /// Retorna a quantidade de novos eventos adicionados.
  static Future<int> mergeEvents(
    CollectionStore store,
    List<DeckHistoryEvent> incoming,
  ) async {
    if (incoming.isEmpty) return 0;
    final existing = await loadAll(store);
    final existingIds = {for (final e in existing) e.eventId};
    final merged = mergeLists(existing, incoming);
    final addedCount = merged.where((e) => !existingIds.contains(e.eventId)).length;
    if (addedCount > 0) {
      await store.writeCache(cacheKey, CacheEntry(encodeList(merged), _neverExpires));
    }
    return addedCount;
  }
}
