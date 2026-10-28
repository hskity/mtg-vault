/// Script preference directs OCR, never the language/printing of the inventory.
enum OcrLanguage {
  automatic('Automático'),
  latin('Alfabeto latino'),
  japanese('Japonês'),
  chinese('Chinês');

  const OcrLanguage(this.label);
  final String label;
  String get script => this == automatic ? 'latin' : name;
}

List<(int, String)> ocrRetryPasses(
  OcrLanguage language, {
  bool sideways = false,
}) {
  if (language != OcrLanguage.automatic) {
    return [
      (0, language.script),
      (90, language.script),
      (270, language.script),
    ];
  }
  // Try Asian titles before spending two full-frame rotations on an upright card.
  // Rooms keep the rotation-first path when the user chooses the horizontal guide.
  return [
    (0, 'latin'),
    if (sideways) ...[(90, 'latin'), (270, 'latin')],
    (0, 'japanese'),
    (0, 'chinese'),
    if (!sideways) ...[(90, 'latin'), (270, 'latin')],
  ];
}
