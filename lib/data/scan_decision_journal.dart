import '../domain/card_print.dart';
import 'dart:convert';
import '../recognition/evidence.dart';
import '../recognition/ocr_service.dart';
import '../recognition/print_resolver.dart';
import 'api_cache.dart';

/// Bounded local metadata only. Photos/full OCR never leave the scanner here.
/// Export requires a user gesture; no upload, collection migration or logcat copy.
class ScanDecisionJournal {
  ScanDecisionJournal(this.cache);
  final ApiCache cache;
  static const key = 'mtg-local:scan-decisions:v1', maxRecords = 200;
  static final _tails = Expando<Future<void>>();
  static final _pending = Expando<int>();
  static String? _clip(String? s, [int n = 256]) =>
      s == null ? null : s.substring(0, s.length.clamp(0, n));

  Future<List<dynamic>> _read() async {
    try {
      final entry = await cache.readCache(key);
      if (entry == null ||
          entry.expiresAt.isBefore(DateTime.now()) ||
          entry.body.length > 512 * 1024)
        return [];
      final cutoff = DateTime.now().toUtc().subtract(const Duration(days: 30));
      return (jsonDecode(entry.body) as List)
          .where((row) {
            final at = DateTime.tryParse(row['at_utc'] as String? ?? '');
            return at != null && !at.isBefore(cutoff);
          })
          .take(maxRecords)
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> append({
    required String session,
    required int attempt,
    required String profile,
    required String outcome,
    OcrReading? reading,
    Recognition? result,
    int? elapsedMs,
    Map<String, Object?>? performance,
    Future<Map<String, Object?>>? performanceReady,
    String? draftId,
    String? preferredSet,
    String? ocrLanguage,
    CardPrint? manualChoice,
  }) {
    if ((_pending[cache] ?? 0) >= 8) return Future.value();
    _pending[cache] = (_pending[cache] ?? 0) + 1;
    final evidence = reading == null
        ? null
        : CardEvidence.fromReading(reading, assumeEnglish: true);
    final row = <String, Object?>{
      'at_utc': DateTime.now().toUtc().toIso8601String(),
      'app_version': '0.1.29',
      'ocr_language': ocrLanguage,
      'session': _clip(session, 96),
      'attempt': attempt,
      'draft_id': draftId,
      'preferred_set': preferredSet,
      'profile': profile,
      'outcome': outcome,
      'elapsed_ms': elapsedMs,
      if (performance != null) 'performance': performance,
      'printed_title': [
        for (final l in reading?.lines ?? <OcrLine>[])
          if (l.top < .42) _clip(l.text, 128),
      ].take(4).toList(),
      'footer_text': [
        for (final l in reading?.lines ?? <OcrLine>[])
          if (l.top > .72) _clip(l.text, 128),
      ].take(4).toList(),
      'english_name': _clip(evidence?.name),
      'set': evidence?.setCode,
      'number': evidence?.number,
      'conflicting': evidence?.conflicting,
      'number_corrected': evidence?.numberCorrected,
      'print_id': _clip(manualChoice?.id ?? result?.suggestedPrint?.id, 96),
      'oracle_id': _clip(
        manualChoice?.oracleId ?? result?.suggestedPrint?.oracleId,
        96,
      ),
      'choice_basis': manualChoice != null ? 'manual' : result?.choiceBasis,
      'candidate_count': result?.candidates.length,
      'stale': result?.stale,
      'needs_review': result?.requireReview,
    };
    final task = (_tails[cache] ?? Future.value())
        .then((_) async {
          try {
            if (performanceReady != null)
              row['performance'] = await performanceReady;
            final rows = await _read();
            rows.add(row);
            if (rows.length > maxRecords)
              rows.removeRange(0, rows.length - maxRecords);
            final encoded = rows.map(jsonEncode).toList();
            var length =
                2 +
                encoded.fold<int>(0, (n, row) => n + row.length) +
                (encoded.isEmpty ? 0 : encoded.length - 1);
            while (encoded.isNotEmpty && length > 480 * 1024) {
              length -= encoded.removeAt(0).length + (encoded.isEmpty ? 0 : 1);
            }
            await cache.writeCache(
              key,
              CacheEntry(
                '[${encoded.join(',')}]',
                DateTime.now().add(const Duration(days: 30)),
              ),
            );
          } catch (_) {
            /* Diagnostics never block capture or persistence. */
          }
        })
        .whenComplete(() => _pending[cache] = (_pending[cache] ?? 1) - 1);
    _tails[cache] = task;
    return task;
  }

  Future<String> export() async {
    await _tails[cache];
    return const JsonEncoder.withIndent('  ').convert({
      'format': 1,
      'app_version': '0.1.29',
      'max_records': maxRecords,
      'notice':
          'Metadados locais das últimas tentativas; sem fotos. '
          'Não são uma medida de precisão sem conferir as cartas físicas.',
      'records': await _read(),
    });
  }
}
