import 'evidence.dart';
import 'print_resolver.dart';
import 'standard_print_policy.dart';

/// An explicit temporary inventory preference, never evidence about the camera.
Recognition preferBatchSet(
  Recognition result,
  CardEvidence evidence,
  String? set,
) {
  if (set == null ||
      set.isEmpty ||
      !result.standardAssumed ||
      result.stale ||
      result.requireReview ||
      evidence.conflicting ||
      evidence.setCode != null)
    return result;
  final pool = result.candidates
      .map((c) => c.card)
      .where((c) => c.setCode == set)
      .toList();
  if (pool.isEmpty || pool.map((c) => c.oracleId).toSet().length != 1)
    return result;
  final chosen = StandardPrintPolicy.choose(pool, preferredSet: set);
  if (chosen == null) return result;
  return Recognition(
    [
      PrintCandidate(
        chosen,
        .90,
        'Básica assumida pela preferência temporária do lote; edição física não lida.',
      ),
      for (final c in result.candidates)
        if (c.card.id != chosen.id) PrintCandidate(c.card, .60, c.reason),
    ],
    standardAssumed: true,
    warning:
        'Básica assumida no lote ${set.toUpperCase()}; confira a edição física.',
  );
}
