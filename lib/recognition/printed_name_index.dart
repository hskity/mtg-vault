import 'dart:convert';
import 'package:flutter/services.dart';
import 'evidence.dart';
import 'ocr_service.dart';
import 'dart:math' as math;

String printedNameKey(String name) {
  const accents = 'àáâãäåèéêëìíîïòóôõöùúûüçñýÿ';
  const ascii = 'aaaaaaeeeeiiiiooooouuuucnyy';
  final folded = name.toLowerCase().split('').map((c) {
    final index = accents.indexOf(c);
    return index < 0 ? c : ascii[index];
  }).join();
  final widthFolded = String.fromCharCodes(
    folded.runes.map((r) => r >= 0xff01 && r <= 0xff5e ? r - 0xfee0 : r),
  );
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
    if (data['format'] != 1)
      throw const FormatException('Índice de nomes inválido.');
    for (final row in data['entries'] as List) {
      final title = row[0] as String,
          name = row[1] as String,
          oracle = row[2] as String;
      if (title.isEmpty ||
          name.isEmpty ||
          !RegExp(r'^[a-f0-9-]{36}$').hasMatch(oracle)) {
        throw const FormatException('Identidade de nome inválida.');
      }
      (_titles[oracle] ??= {}).add(title);
      (_names[printedNameKey(title)] ??= {})[oracle] = PrintedIdentity(
        name,
        oracle,
        printedTitle: title,
      );
    }
    for (final key in _names.keys) {
      if (key.length >= 10 && RegExp(r'^[a-z]{2}').hasMatch(key)) {
        (_prefix[key.substring(0, 2)] ??= []).add(key);
      }
    }
  }
  final Map<String, List<String>> _prefix = {};
  final Map<String, Map<String, PrintedIdentity>> _names = {};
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
    final bytes = await rootBundle.load(
      'assets/catalogs/printed_names_022.json',
    );
    return PrintedNameIndex.decode(
      jsonDecode(
            utf8.decode(
              bytes.buffer.asUint8List(
                bytes.offsetInBytes,
                bytes.lengthInBytes,
              ),
            ),
          )
          as Map<String, dynamic>,
    );
  }

  PrintedIdentity? _repair(String name) {
    final exact = lookup(name);
    if (exact != null) return exact;
    final key = printedNameKey(name);
    if (key.length < 10 || !RegExp(r'^[a-z]{2}').hasMatch(key)) return null;
    var best = 3;
    final matches = <String, PrintedIdentity>{};
    for (final other in _prefix[key.substring(0, 2)] ?? <String>[]) {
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
    final lines =
        reading.lines
            .where(
              (l) =>
                  l.top < .24 &&
                  RegExp(
                    r'[A-Za-zÀ-ÿ\u3040-\u30ff\u4e00-\u9fff]{2}',
                  ).hasMatch(l.text),
            )
            .toList()
          ..sort((a, b) => a.top.compareTo(b.top));
    if (lines.isEmpty) return null;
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
    for (final candidate in candidates) {
      final repaired = _repair(candidate);
      if (repaired != null) return repaired.englishName;
    }
    return null;
  }

  PrintedIdentity? lookup(String name) {
    final key = printedNameKey(name);
    var values = _names[key];
    if (values != null) return values.length == 1 ? values.values.single : null;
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
