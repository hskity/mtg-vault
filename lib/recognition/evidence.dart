import 'ocr_service.dart';

String canonicalNumber(String number) =>
    number.trim().toLowerCase().replaceFirst(RegExp(r'^0+(?=\d)'), '');

final _nonNameCharacters = RegExp(r'[^\p{L}\p{N}]', unicode: true);
String canonicalName(String name) =>
    name.toLowerCase().replaceAll(_nonNameCharacters, '');

final _titleLetters = RegExp(r'\p{L}', unicode: true);
bool hasTitleLetters(String text) =>
    _titleLetters.allMatches(text).take(2).length >= 2 ||
    RegExp(r'[\u3400-\u9fff]').hasMatch(text);

class CardEvidence {
  const CardEvidence({
    this.name,
    this.setCode,
    this.number,
    this.language,
    this.conflicting = false,
    this.numberCorrected = false,
    this.footerIndicatesFoil,
  });
  final String? name, setCode, number, language;
  final bool conflicting, numberCorrected;

  /// `true` se o rodapé contém separador foil (`★`/`*`/`✦`), `false` se contém
  /// separador normal (`•`/`·`), e `null` quando ausente ou ambíguo.
  final bool? footerIndicatesFoil;

  factory CardEvidence.fromReading(
    OcrReading reading, {
    bool assumeEnglish = false,
  }) {
    final titles = reading.lines
        .where((line) => line.top < .18 && hasTitleLetters(line.text))
        .toList();
    // Some alternate frames place the title below the usual top strip.
    final fallbackTitles = titles.isEmpty
        ? reading.lines
              .where(
                (line) =>
                    line.top < .42 &&
                    line.left < .8 &&
                    hasTitleLetters(line.text),
              )
              .toList()
        : titles;
    final title =
        reading.nameHint ??
        (fallbackTitles.isEmpty
            ? null
            : fallbackTitles.first.text
                  .replaceAll(RegExp(r'\{[^}]*\}'), '')
                  .replaceFirst(RegExp(r'\s+[0-9]+.*$'), '')
                  .trim());
    final lowerLines = reading.lines.where((line) => line.top > .72).toList();
    final footer =
        (lowerLines.isEmpty
                ? reading.lines.where((line) => line.top > .58)
                : lowerLines)
            .map((line) => line.text.toUpperCase())
            .join(' ');
    final codePattern = RegExp(
      r'\b([A-Z0-9]{2,6})(?:\s*([★*✦⭐☆•·∙|—-])\s*|\s+)(EN|PT|ES|FR|DE|IT|JA|JP|KO|RU|ZHS|ZHT)\b',
    );
    final codes = codePattern
        .allMatches(footer)
        .where((m) => !RegExp(r'^\d+$').hasMatch(m[1]!))
        .toList();
    final pairs = codes
        .map((m) => '${m[1]!.toLowerCase()}:${m[3]!.toLowerCase()}')
        .toSet();
    final bottomFooter = reading.lines
        .where((line) => line.top >= .82)
        .map((line) => line.text.toUpperCase())
        .join(' ');
    final bottomCodes = codePattern
        .allMatches(bottomFooter)
        .where((m) => !RegExp(r'^\d+$').hasMatch(m[1]!))
        .toList();
    final foilMatchSource = bottomCodes.isNotEmpty ? bottomCodes : codes;
    final separators = foilMatchSource
        .map((m) => m[2])
        .whereType<String>()
        .toList();
    final hasStar = separators.any(
      (sep) => RegExp(r'^[★*✦⭐☆]$').hasMatch(sep),
    );
    final hasDot = separators.any(
      (sep) => RegExp(r'^[•·∙]$').hasMatch(sep),
    );
    final bool? footerIndicatesFoil = hasStar && hasDot
        ? null
        : hasStar
        ? true
        : hasDot
        ? false
        : null;
    final sets = pairs.map((p) => p.split(':').first).toSet();
    final standaloneSets = RegExp(
      r'\b(?=[A-Z0-9]{2,6}\b)(?=[A-Z0-9]*[A-Z])(?=[A-Z0-9]*\d)[A-Z0-9]+\b',
    ).allMatches(footer).map((m) => m[0]!.toLowerCase()).toSet();
    // Repair only collector-number fields, never names or set codes.
    final numbers = <String>{};
    var corrected = false;
    String? collector(String token) {
      if (RegExp(r'^[0-9]{1,5}[A-Z★†*]?$').hasMatch(token)) {
        return canonicalNumber(token);
      }
      if (!RegExp(r'[0-9]').hasMatch(token)) return null;
      final fixed = token
          .replaceAll(RegExp('[OQ]'), '0')
          .replaceAll(RegExp(r'[IL|]'), '1')
          .replaceAll('S', '5')
          .replaceAll('B', '8');
      if (!RegExp(r'^[0-9]{1,5}[A-Z★†*]?$').hasMatch(fixed)) return null;
      corrected = true;
      return canonicalNumber(fixed);
    }

    final collectorSets = <String>{};
    for (final match in RegExp(
      r'\b[CURML]\s+([0-9OQIL|SB]{1,5}[A-Z★†*]?)(?![A-Z0-9★†*])(?:\s+([A-Z0-9]{2,6})\b)?',
    ).allMatches(footer)) {
      final number = collector(match[1]!);
      if (number == null) continue;
      numbers.add(number);
      standaloneSets.remove(match[1]!.toLowerCase());
      final code = match[2]?.toLowerCase();
      if (code != null &&
          !RegExp(r'^\d+$').hasMatch(code) &&
          ![
            'en',
            'pt',
            'es',
            'fr',
            'de',
            'it',
            'ja',
            'jp',
            'ko',
            'ru',
            'zhs',
            'zht',
          ].contains(code)) {
        collectorSets.add(code);
      }
    }
    for (final match in RegExp(
      r'\b([0-9OQIL|SB]{1,5}[A-Z★†*]?)\s*/\s*[0-9]{1,5}\b',
    ).allMatches(footer)) {
      final number = collector(match[1]!);
      if (number != null) {
        numbers.add(number);
        standaloneSets.remove(match[1]!.toLowerCase());
      }
    }
    // Modern footers often put the collector number on its own line. Require
    // a separately read set+language pair; never treat a copyright year as CN.
    if (numbers.isEmpty && sets.length == 1) {
      for (final line in lowerLines) {
        final isolated = RegExp(
          r'^\s*([0-9]{1,5}[A-Za-z★†*]?)\s*$',
        ).firstMatch(line.text);
        if (isolated != null) {
          final number = canonicalNumber(isolated[1]!);
          final year = int.tryParse(number);
          if (year == null || year < 1900 || year > 2099) numbers.add(number);
        }
      }
    }
    if (pairs.isEmpty) standaloneSets.addAll(collectorSets);
    final languages = assumeEnglish
        ? <String>{}
        : RegExp(r'\b(EN|PT|ES|FR|DE|IT|JA|JP|KO|RU|ZHS|ZHT)\b')
              .allMatches(footer)
              .map(
                (m) => m[1]!.toLowerCase() == 'jp' ? 'ja' : m[1]!.toLowerCase(),
              )
              .toSet();
    return CardEvidence(
      numberCorrected: corrected,
      name: title?.isEmpty == true ? null : title,
      setCode: sets.length == 1
          ? sets.single
          : pairs.isEmpty && standaloneSets.length == 1
          ? standaloneSets.single
          : null,
      language: assumeEnglish
          ? 'en'
          : languages.length == 1
          ? languages.single
          : null,
      number: numbers.length == 1 ? numbers.single : null,
      conflicting:
          sets.length > 1 ||
          numbers.length > 1 ||
          (pairs.isEmpty && standaloneSets.length > 1),
      footerIndicatesFoil: footerIndicatesFoil,
    );
  }
}
