import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../domain/card_print.dart';
import '../recognition/print_details.dart';
import 'api_cache.dart';

/// Local reviewer hints only. Same identity + image details required, not name→set.
class PrintCorrectionMemory {
  PrintCorrectionMemory(this.cache);
  final ApiCache cache;
  static const key = 'mtg-local:print-corrections:v1';
  static final _tails = Expando<Future<void>>();
  static final _pending = Expando<int>();
  Future<List<dynamic>> _read() async {
    try {
      final entry = await cache.readCache(key);
      if (entry == null ||
          entry.body.length > 256 * 1024 ||
          entry.expiresAt.isBefore(DateTime.now()))
        return [];
      return (jsonDecode(entry.body) as List).take(64).toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> remember(CardPrint card, Uint8List photo) {
    if ((_pending[cache] ?? 0) >= 4) return Future.value();
    _pending[cache] = (_pending[cache] ?? 0) + 1;
    final task = (_tails[cache] ?? Future.value()).then((_) async {
      try {
        final vector = await compute(printDetails, photo);
        if (vector.isEmpty || card.oracleId.isEmpty) return;
        final rows = await _read();
        rows.removeWhere((r) => r['id'] == card.id);
        rows.add({
          'id': card.id,
          'oracle': card.oracleId,
          'set': card.setCode,
          'number': card.collectorNumber,
          'vector': vector,
          'at': DateTime.now().millisecondsSinceEpoch,
        });
        if (rows.length > 64) rows.removeRange(0, rows.length - 64);
        await cache.writeCache(
          key,
          CacheEntry(
            jsonEncode(rows),
            DateTime.now().add(const Duration(days: 30)),
          ),
        );
      } catch (_) {
        /* Learning a hint cannot undo a manual choice. */
      }
    });
    final completed = task.whenComplete(
      () => _pending[cache] = (_pending[cache] ?? 1) - 1,
    );
    _tails[cache] = completed;
    return completed;
  }

  Future<Set<String>> hints(
    String oracle,
    Uint8List photo,
    List<CardPrint> candidates,
  ) async {
    try {
      await _tails[cache];
      final rows = await _read();
      if (rows.isEmpty) return {};
      final query = await compute(printDetails, photo);
      if (query.isEmpty) return {};
      final valid = {
        for (final c in candidates)
          if (c.oracleId == oracle) c.id: c,
      };
      final hints = <String>{};
      for (final row in rows) {
        final card = valid[row['id']];
        if (card == null ||
            row['oracle'] != oracle ||
            row['set'] != card.setCode ||
            row['number'] != card.collectorNumber ||
            DateTime.now().millisecondsSinceEpoch - (row['at'] as int) >
                30 * 86400000)
          continue;
        final ref = (row['vector'] as List)
            .map((r) => (r as List).cast<int>())
            .toList();
        if (ref.length != 3) continue;
        if (detailDistance(query[0], ref[0]) < .04 &&
            detailDistance(query[1], ref[1]) < .045 &&
            detailDistance(query[2], ref[2]) < .045)
          hints.add(card.id);
      }
      return hints;
    } catch (_) {
      return {};
    }
  }
}
