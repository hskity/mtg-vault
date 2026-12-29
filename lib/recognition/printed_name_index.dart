import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'evidence.dart';
import 'ocr_service.dart';

final _kanaVariants = RegExp(r'[\uff61-\uff9f\u3099\u309a]');
final _oracleIdPattern = RegExp(r'^[a-f0-9-]{36}$');
final _affixKeyPattern = RegExp(r'^[a-z]{2}.*[a-z]{2}$');

PrintedNameIndex _decodePrintedNameBytes(Uint8List bytes) {
  return PrintedNameIndex.decode(
    jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>,
  );
}

String printedNameKey(String name, {bool foldAccents = true}) {
  const accents = 'àáâãäåèéêëìíîïòóôõöùúûüçñýÿ';
  const ascii = 'aaaaaaeeeeiiiiooooouuuucnyy';
  final folded = name.toLowerCase().split('').map((c) {
    if (!foldAccents) return c;
    final index = accents.indexOf(c);
    return index < 0 ? c : ascii[index];
  }).join();
  final widthFolded = String.fromCharCodes(
    folded.runes.map((r) => r >= 0xff01 && r <= 0xff5e ? r - 0xfee0 : r),
  );
  if (!_kanaVariants.hasMatch(widthFolded)) return canonicalName(widthFolded);
  const half =
      '｡｢｣､･ｦｧｨｩｪｫｬｭｮｯｰｱｲｳｴｵｶｷｸｹｺｻｼｽｾｿﾀﾁﾂﾃﾄﾅﾆﾇﾈﾉﾊﾋﾌﾍﾎﾏﾐﾑﾒﾓﾔﾕﾖﾗﾘﾙﾚﾛﾜﾝﾞﾟ';
  const full =
      '。「」、・ヲァィゥェォャュョッーアイウエオカキクケコサシスセソタチツテトナニヌネノハヒフヘホマミムメモヤユヨラリルレロワン\u3099\u309a';
  var kana = widthFolded.split('').map((c) {
    final i = half.indexOf(c);
    return i < 0 ? c : full[i];
  }).join();
  const bases = 'かきくけこさしすせそたちつてとはひふへほうカキクケコサシスセソタチツテトハヒフヘホウ';
  const voiced = 'がぎぐげござじずぜぞだぢづでどばびぶべぼゔガギグゲゴザジズゼゾダヂヅデドバビブベボヴ';
  for (var i = 0; i < bases.length; i++) {
    kana = kana.replaceAll('${bases[i]}\u3099', voiced[i]);
  }
  const semiBase = 'はひふへほハヒフヘホ', semi = 'ぱぴぷぺぽパピプペポ';
  for (var i = 0; i < semiBase.length; i++) {
    kana = kana.replaceAll('${semiBase[i]}\u309a', semi[i]);
  }
  return canonicalName(kana);
}

class PrintedIdentity {
  const PrintedIdentity(this.englishName, this.oracleId, {this.printedTitle});
  final String englishName, oracleId;
  final String? printedTitle;
}

/// Names identify candidates only; this index never proves printing completeness.
class PrintedNameIndex {
  PrintedNameIndex.decode(Map<String, dynamic> data) {
    if (data['format'] != 1 && data['format'] != 2)
      throw const FormatException('Índice de nomes inválido.');
    final identities = data['format'] == 2
        ? [
            for (final row in data['identities'] as List)
              PrintedIdentity(row[0] as String, row[1] as String),
          ]
        : <PrintedIdentity>[];
    for (final row in data['entries'] as List) {
      final title = row[0] as String;
      final identity = data['format'] == 2
          ? identities[row[1] as int]
          : PrintedIdentity(
              row[1] as String,
              row[2] as String,
              printedTitle: title,
            );
      final name = identity.englishName, oracle = identity.oracleId;
      if (title.isEmpty ||
          name.isEmpty ||
          !_oracleIdPattern.hasMatch(oracle)) {
        throw const FormatException('Identidade de nome inválida.');
      }
      (_titles[oracle] ??= {}).add(title);
      final key = printedNameKey(title);
      if (key.isEmpty) throw const FormatException('Nome sem chave legível.');
      (_names[key] ??= {})[oracle] = identity;
    }
    for (final key in _names.keys) {
      if (key.length >= 6 && _affixKeyPattern.hasMatch(key)) {
        (_prefix[key.substring(0, 2)] ??= []).add(key);
        (_suffix[key.substring(key.length - 2)] ??= []).add(key);
      }
    }
    // Preserve exact accents only where folding would merge different cards.
    for (final entry in _titles.entries) {
      for (final title in entry.value) {
        final key = printedNameKey(title);
        if (_names[key]!.length > 1) {
          (_exactNames[printedNameKey(title, foldAccents: false)] ??=
                  {})[entry.key] =
              _names[key]![entry.key]!;
        }
      }
    }
  }
  final Map<String, List<String>> _prefix = {};
  final Map<String, List<String>> _suffix = {};
  final Map<String, Map<String, PrintedIdentity>> _names = {};
  final Map<String, Map<String, PrintedIdentity>> _exactNames = {};
  final Map<String, Set<String>> _titles = {};
  int get aliasCount => _names.length;
  List<String> titlesFor(Iterable<String> oracles) =>
      {for (final oracle in oracles) ...?_titles[oracle]}.toList();
  static PrintedNameIndex? _cached;
  static Future<PrintedNameIndex>? _bundled;
  static Future<PrintedNameIndex> load() async {
    if (_cached != null) return _cached!;
    return _bundled ??= _load().then(
      (index) {
        _cached = index;
        _bundled = null;
        return index;
      },
      onError: (Object error, StackTrace stack) {
        _bundled = null;
        Error.throwWithStackTrace(error, stack);
      },
    );
  }

  static Future<PrintedNameIndex> _load() async {
    final data = await rootBundle.load(
      'assets/catalogs/printed_names_031.json',
    );
    final bytes = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
    return compute(
      _decodePrintedNameBytes,
      bytes,
      debugLabel: 'PrintedNameIndex.decode',
    );
  }

  PrintedIdentity? _repair(String name) {
    final exact = lookup(name);
    if (exact != null) return exact;
    final key = printedNameKey(name);
    if (key.length < 6 || !RegExp(r'^[a-z0-9]+$').hasMatch(key)) return null;
    var best = 3;
    final matches = <String, PrintedIdentity>{};
    final pool = <String>{
      if (key.length >= 2) ...?_prefix[key.substring(0, 2)],
      if (key.length >= 2) ...?_suffix[key.substring(key.length - 2)],
    };
    for (final other in pool) {
      final cap = math.min(key.length, other.length) >= 14 ? 2 : 1;
      if ((key.length - other.length).abs() > cap) continue;
      var row = List<int>.generate(other.length + 1, (i) => i);
      for (var i = 0; i < key.length; i++) {
        final next = List<int>.filled(other.length + 1, 0)..[0] = i + 1;
        for (var j = 0; j < other.length; j++) {
          next[j + 1] = math.min(
            math.min(row[j + 1] + 1, next[j] + 1),
            row[j] + (key[i] == other[j] ? 0 : 1),
          );
        }
        row = next;
      }
      final distance = row.last;
      if (distance > cap || distance > best) continue;
      if (distance < best) {
        best = distance;
        matches.clear();
      }
      matches.addAll(_names[other]!);
    }
    return matches.length == 1 ? matches.values.single : null;
  }

  String? selectTitle(OcrReading reading) {
    // Normalize a known name even on frames whose title is below the top strip.
    final parsed = CardEvidence.fromReading(reading, assumeEnglish: true).name;
    final known = parsed == null ? null : lookup(parsed);
    final lines =
        reading.lines
            .where((l) => l.top < .24 && hasTitleLetters(l.text))
            .toList()
          ..sort((a, b) => a.top.compareTo(b.top));
    if (lines.isEmpty) return known?.englishName;
    String clean(String value) => value
        .replaceAll(RegExp(r'\{[^}]*\}'), '')
        .replaceFirst(RegExp(r'\s+[0-9]+.*$'), '')
        .trim();
    final first = lines.first;
    final candidates = <String>[];
    if (lines.length > 1) {
      final second = lines[1];
      if ((first.top - second.top).abs() < .06 &&
          first.left < .45 &&
          second.left > .45) {
        candidates.add('${clean(first.text)} // ${clean(second.text)}');
      } else if ((first.left - second.left).abs() < .25 &&
          second.top - first.top < .24) {
        candidates.add('${clean(first.text)} ${clean(second.text)}');
      }
    }
    final cjk = RegExp(r'^[\u3040-\u30ff\u3400-\u9fff\s・ー]+$');
    final joined = <String>[];
    for (final line in lines.take(4)) {
      if (!cjk.hasMatch(line.text.trim())) break;
      joined.add(line.text.trim());
    }
    // Longest complete title first, so a short indexed prefix cannot win.
    if (joined.length >= 2) {
      for (var end = joined.length; end >= 2; end--) {
        candidates.insert(0, joined.take(end).join());
      }
      candidates.insert(0, joined.join());
    }
    for (final line in lines.take(3)) {
      if (RegExp(r'[\u3400-\u9fff]').hasMatch(line.text))
        candidates.add(clean(line.text));
    }
    // Rotated Rooms can have the sideways footer above their two door titles.
    for (final line in lines.take(6)) {
      candidates.add(clean(line.text));
    }
    candidates.add(
      CardEvidence.fromReading(reading, assumeEnglish: true).name ?? first.text,
    );
    for (final candidate in candidates) {
      final exact = lookup(candidate);
      if (exact != null) return exact.englishName;
    }
    if (known != null) return known.englishName;
    for (final candidate in candidates) {
      final repaired = _repair(candidate);
      if (repaired != null) return repaired.englishName;
    }
    return null;
  }

  /// Display only an exact official alias for the accepted identity; never infer physical language.
  String? printedTitleFor(OcrReading reading, String englishName) {
    final lines = reading.lines
        .where((l) => l.top < .24)
        .take(6)
        .map((l) => l.text.trim())
        .toList();
    final candidates = <String>[
      for (var n = lines.length.clamp(0, 4); n >= 2; n--) ...[
        lines.take(n).join(' '),
        lines.take(n).join(),
      ],
      ...lines,
    ];
    for (final title in candidates) {
      if (lookup(title)?.englishName == englishName && title != englishName)
        return title;
    }
    return null;
  }

  /// Inventory identity is EN as soon as a printed title is known, independent
  /// of whether the edition can be fetched. Keep raw OCR/photo for diagnosis.
  OcrReading englishReading(OcrReading reading) {
    final name = reading.nameHint == null
        ? selectTitle(reading)
        : lookup(reading.nameHint!)?.englishName ?? selectTitle(reading);
    if (name == null || name == reading.nameHint) return reading;
    return OcrReading(
      reading.text,
      reading.lines,
      photo: reading.photo,
      thumbnail: reading.thumbnail,
      quality: reading.quality,
      nameHint: name,
    );
  }

  PrintedIdentity? lookup(String name) {
    final key = printedNameKey(name);
    var values = _names[key];
    if (values != null) {
      if (values.length == 1) return values.values.single;
      final exactKey = printedNameKey(name, foldAccents: false);
      final exact = exactKey == key ? null : _exactNames[exactKey];
      return exact?.length == 1 ? exact!.values.single : null;
    }
    // Remove a single spurious mana digit only if the remaining full title is indexed.
    if (key.length >= 12 && RegExp(r'^\d[a-z]').hasMatch(key)) {
      values = _names[key.substring(1)];
      if (values != null)
        return values.length == 1 ? values.values.single : null;
    }
    return null;
  }

  /// A one-glyph Japanese repair is only a candidate for independent footer proof.
  /// Never used as an OCR name hint or as a name-only identification.
  List<PrintedIdentity> japaneseFooterCandidates(String name) {
    final key = printedNameKey(name);
    if (_names.containsKey(key)) return const [];
    if (!RegExp(r'^[\u3040-\u30ff\u4e00-\u9fff]{5,}$').hasMatch(key))
      return const [];
    final matches = <String, PrintedIdentity>{};
    for (final entry in _names.entries) {
      final other = entry.key;
      if (other.length != key.length || !other.startsWith(key.substring(0, 2)))
        continue;
      var differences = 0;
      for (var i = 0; i < key.length; i++) {
        if (key[i] != other[i]) differences++;
        if (differences > 1) break;
      }
      if (differences == 1) matches.addAll(entry.value);
    }
    return matches.values.toList();
  }
}
