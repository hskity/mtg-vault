enum ScanProfile {
  fast('Rápido', false, false, 12),
  balanced('Equilibrado', true, false, 20),
  rigorous('Rigoroso', true, true, 25);

  const ScanProfile(
    this.label,
    this.enhanceFooter,
    this.requireStrongEvidence,
    this.maxSeconds,
  );
  final String label;
  final bool enhanceFooter, requireStrongEvidence;
  final int maxSeconds;
  int get maxOcrWidth => switch (this) {
    fast => 1100,
    balanced => 1400,
    rigorous => 1800,
  };
  Duration get deadline => Duration(seconds: maxSeconds);
}
