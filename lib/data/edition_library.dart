import 'dart:convert';
import '../domain/card_print.dart';
import '../recognition/evidence.dart';
import 'api_cache.dart';

class EditionSnapshot {
  EditionSnapshot(this.code, this.cards, this.downloadedAt, this.bytes);
  final String code;
  final List<CardPrint> cards;
  final DateTime downloadedAt;
  final int bytes;
  bool get stale =>
      DateTime.now().difference(downloadedAt) > const Duration(days: 7);
}

/// Uses the existing persistent SQLite cache; metadata does not download images.
class EditionLibrary {
  EditionLibrary(this.cache);
  final ApiCache cache;
  static const maxEditions = 5;
  static const maxBytesPerEdition = 20 * 1024 * 1024;
  final snapshots = <String, EditionSnapshot>{};
  final selected = <String>{};
  final _names = <String, List<CardPrint>>{},
      _footers = <String, List<CardPrint>>{};
  void _index() {
    _names.clear();
    _footers.clear();
    for (final code in selected) {
      for (final card in snapshots[code]?.cards ?? <CardPrint>[]) {
        for (final name in {
          canonicalName(card.name),
          canonicalName(card.displayName),
        }) {
          (_names[name] ??= []).add(card);
        }
        (_footers['${card.setCode}:${canonicalNumber(card.collectorNumber)}'] ??=
                [])
            .add(card);
      }
    }
  }

  static String validCode(String code) {
    final clean = code.trim().toLowerCase();
    if (!RegExp(r'^[a-z0-9]{2,6}$').hasMatch(clean))
      throw ArgumentError('Código de edição inválido.');
    return clean;
  }

  Future<void> load() async {
    final prefs = await cache.readCache('mtg-local:editions:selected');
    if (prefs != null) {
      selected.addAll(
        (jsonDecode(prefs.body) as List)
            .cast<String>()
            .take(maxEditions)
            .map(validCode),
      );
    }
    for (final code in selected) {
      final entry = await cache.readCache('mtg-local:edition:$code');
      if (entry == null) continue;
      final data = jsonDecode(entry.body) as Map<String, dynamic>;
      if (data['format'] != 1) continue;
      snapshots[code] = EditionSnapshot(
        code,
        (data['cards'] as List)
            .map((c) => CardPrint(Map<String, dynamic>.from(c as Map)))
            .toList(),
        DateTime.parse(data['downloaded_at'] as String),
        utf8.encode(entry.body).length,
      );
    }
    _index();
  }

  Future<void> select(Set<String> codes) async {
    if (codes.length > maxEditions)
      throw StateError('Selecione até $maxEditions edições por sessão.');
    final clean = codes.map(validCode).toSet();
    await cache.writeCache(
      'mtg-local:editions:selected',
      CacheEntry(jsonEncode(clean.toList()), DateTime.utc(2100)),
    );
    for (final removed in selected.difference(clean)) {
      await cache.writeCache(
        'mtg-local:edition:$removed',
        CacheEntry('{"format":0}', DateTime.now()),
      );
    }
    selected
      ..clear()
      ..addAll(clean);
    snapshots.removeWhere((code, _) => !selected.contains(code));
    // Reuse downloaded metadata if an edition is selected again.
    for (final code in clean) {
      if (snapshots.containsKey(code)) continue;
      final entry = await cache.readCache('mtg-local:edition:$code');
      if (entry == null) continue;
      final data = jsonDecode(entry.body) as Map<String, dynamic>;
      if (data['format'] == 1)
        snapshots[code] = EditionSnapshot(
          code,
          (data['cards'] as List)
              .map((c) => CardPrint(Map<String, dynamic>.from(c as Map)))
              .toList(),
          DateTime.parse(data['downloaded_at'] as String),
          utf8.encode(entry.body).length,
        );
    }
    _index();
  }

  Future<void> save(String code, List<CardPrint> cards) async {
    code = validCode(code);
    if (!selected.contains(code))
      throw StateError('Selecione a edição antes de baixar.');
    if (cards.isEmpty || cards.any((c) => c.setCode != code || !c.isPaper)) {
      throw StateError('Dados da edição inconsistentes.');
    }
    final now = DateTime.now();
    final body = jsonEncode({
      'format': 1,
      'downloaded_at': now.toIso8601String(),
      'cards': cards.map((c) => c.raw).toList(),
    });
    final bytes = utf8.encode(body).length;
    if (bytes > maxBytesPerEdition)
      throw StateError('Edição excede o orçamento local de 20 MB.');
    await cache.writeCache(
      'mtg-local:edition:$code',
      CacheEntry(body, now.add(const Duration(days: 7))),
    );
    snapshots[code] = EditionSnapshot(code, List.of(cards), now, bytes);
    _index();
  }

  List<CardPrint> candidates(CardEvidence evidence) {
    final options = evidence.setCode != null && evidence.number != null
        ? _footers['${evidence.setCode}:${evidence.number}'] ?? <CardPrint>[]
        : _names[canonicalName(evidence.name ?? '')] ?? <CardPrint>[];
    final result = <String, CardPrint>{};
    for (final c in options) {
      if (evidence.setCode != null && evidence.setCode != c.setCode) continue;
      if (evidence.number != null &&
          evidence.number != canonicalNumber(c.collectorNumber))
        continue;
      if (evidence.language != null && evidence.language != c.language)
        continue;
      if (evidence.name != null &&
          ![
            c.name,
            c.displayName,
          ].any((n) => canonicalName(n) == canonicalName(evidence.name!)))
        continue;
      result[c.id] = c;
    }
    return result.values.toList();
  }
}
