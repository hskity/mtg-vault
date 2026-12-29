/// Pure, platform-agnostic helpers shared by IO (SQLite) and Web
/// (`IndexedDB` / `localStorage`) [CollectionStore] implementations so sync
/// natural keys, monotonic timestamps, tombstones, and achievements never drift.

/// Builds the canonical natural key for a collection card slot.
String buildCollectionCardNaturalKey({
  required String collectionName,
  required String scryfallId,
  required String language,
  required String finish,
  required String condition,
}) {
  final col = collectionName.trim().toLowerCase();
  final sid = scryfallId.trim().toLowerCase();
  final lang = language.trim().toLowerCase();
  final fin = finish.trim().toLowerCase();
  final cond = condition.trim().toLowerCase();
  return '${col.isEmpty ? 'minha coleção' : col}|'
      '$sid|'
      '${lang.isEmpty ? 'en' : lang}|'
      '${fin.isEmpty ? 'nonfoil' : fin}|'
      '${cond.isEmpty ? 'unspecified' : cond}';
}

/// Computes the next strictly monotonic UTC millisecond timestamp for a card
/// mutation or deletion relative to its previous update/tombstone timestamps
/// and `dateAddedMs`.
int nextMonotonicCardTimestamp(
  int currentUpdated,
  int currentDeleted,
  int dateAddedMs, {
  bool strictAfterDateAdded = false,
  int? nowMs,
}) {
  final minExclusive =
      currentUpdated > currentDeleted ? currentUpdated : currentDeleted;
  var ts = nowMs ?? DateTime.now().toUtc().millisecondsSinceEpoch;
  if (ts <= minExclusive) ts = minExclusive + 1;
  if (strictAfterDateAdded) {
    if (ts <= dateAddedMs) ts = dateAddedMs + 1;
  } else {
    if (ts < dateAddedMs) ts = dateAddedMs;
  }
  return ts;
}

/// Parses a JSON-decoded tombstone/timestamp map `{key: epochMs}`, discarding
/// empty keys and non-positive timestamps.
Map<String, int> parseSyncTombstoneMap(
  Object? raw, {
  bool lowercaseKeys = false,
}) {
  final out = <String, int>{};
  if (raw is! Map) return out;
  for (final entry in raw.entries) {
    var key = entry.key.toString().trim();
    if (lowercaseKeys) key = key.toLowerCase();
    if (key.isEmpty) continue;
    final val = entry.value;
    final ts = val is num ? val.toInt() : int.tryParse(val?.toString() ?? '');
    if (ts != null && ts > 0) {
      final prev = out[key] ?? 0;
      if (ts > prev) {
        out[key] = ts;
      }
    }
  }
  return out;
}

/// Merges two timestamp maps using LWW (`max`, default) or earliest-seen
/// (`takeMin: true`, e.g. for achievement unlock timestamps).
Map<String, int> mergeSyncTombstoneMaps(
  Map<String, int> a,
  Map<String, int> b, {
  bool takeMin = false,
}) {
  final out = <String, int>{};
  void apply(Map<String, int> source) {
    for (final entry in source.entries) {
      final key = entry.key.trim();
      final ts = entry.value;
      if (key.isEmpty || ts <= 0) continue;
      final existing = out[key];
      if (existing == null) {
        out[key] = ts;
      } else if (takeMin ? ts < existing : ts > existing) {
        out[key] = ts;
      }
    }
  }

  apply(a);
  apply(b);
  return out;
}

/// Parses a JSON-decoded achievements map `{id: epochMs | iso8601}`, keeping
/// the earliest unlock instant if duplicate keys appear.
Map<String, DateTime> parseSyncAchievementsMap(Object? raw) {
  final out = <String, DateTime>{};
  if (raw is! Map) return out;
  for (final entry in raw.entries) {
    final id = entry.key.toString().trim();
    if (id.isEmpty) continue;
    final rawTs = entry.value;
    DateTime? unlockedAt;
    if (rawTs is int) {
      unlockedAt = DateTime.fromMillisecondsSinceEpoch(rawTs, isUtc: true);
    } else if (rawTs is num) {
      unlockedAt = DateTime.fromMillisecondsSinceEpoch(
        rawTs.toInt(),
        isUtc: true,
      );
    } else if (rawTs is String) {
      unlockedAt = DateTime.tryParse(rawTs)?.toUtc();
    }
    if (unlockedAt != null) {
      final existing = out[id];
      if (existing == null || unlockedAt.isBefore(existing)) {
        out[id] = unlockedAt;
      }
    }
  }
  return out;
}
