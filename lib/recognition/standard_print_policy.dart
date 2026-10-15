import '../domain/card_print.dart';

/// The user's inventory default, not evidence that the physical edition was read.
class StandardPrintPolicy {
  static bool isBasic(CardPrint card) {
    final raw = card.raw;
    const specialFrames = {
      'showcase',
      'extendedart',
      'inverted',
      'shatteredglass',
      'etched',
      'textured',
      'confetti',
      'surgefoil',
    };
    return raw['promo'] != true &&
        raw['variation'] != true &&
        raw['full_art'] != true &&
        raw['textless'] != true &&
        raw['oversized'] != true &&
        !{'borderless', 'gold', 'silver'}.contains(raw['border_color']) &&
        !{'promo', 'memorabilia', 'token', 'funny'}.contains(raw['set_type']) &&
        !(raw['promo_types'] as List? ?? []).any(
          (type) => type != 'universesbeyond',
        ) &&
        !(raw['frame_effects'] as List? ?? []).any(specialFrames.contains);
  }

  static CardPrint? choose(List<CardPrint> prints, {String? preferredSet}) {
    final basic = prints.where(isBasic).toList();
    if (basic.isEmpty) return null;
    // Prefer the readable edition only when it contains a basic printing.
    final preferred = basic.where((c) => c.setCode == preferredSet).toList();
    final pool = preferred.isEmpty ? basic : preferred;
    pool.sort((a, b) {
      final finish = (a.finishes.contains('nonfoil') ? 0 : 1).compareTo(
        b.finishes.contains('nonfoil') ? 0 : 1,
      );
      if (finish != 0) return finish;
      // Without an edition, use the first ordinary release as a stable default.
      final date = (a.raw['released_at'] as String? ?? '9999').compareTo(
        b.raw['released_at'] as String? ?? '9999',
      );
      if (date != 0) return date;
      final set = a.setCode.compareTo(b.setCode);
      if (set != 0) return set;
      final aNumber = int.tryParse(a.collectorNumber);
      final bNumber = int.tryParse(b.collectorNumber);
      if (aNumber != null && bNumber != null && aNumber != bNumber)
        return aNumber.compareTo(bNumber);
      final number = a.collectorNumber.compareTo(b.collectorNumber);
      return number != 0 ? number : a.id.compareTo(b.id);
    });
    return pool.first;
  }
}
