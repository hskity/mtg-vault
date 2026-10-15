import 'dart:convert';
import 'package:flutter/services.dart';
import 'evidence.dart';

String printedNameKey(String name) {
  const accents = 'àáâãäåèéêëìíîïòóôõöùúûüçñýÿ';
  const ascii = 'aaaaaaeeeeiiiiooooouuuucnyy';
  final folded = name.toLowerCase().split('').map((c) {
    final index = accents.indexOf(c);
    return index < 0 ? c : ascii[index];
  }).join();
  return canonicalName(folded);
}

class PrintedIdentity {
  const PrintedIdentity(this.englishName, this.oracleId);
  final String englishName, oracleId;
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
      );
    }
  }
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
      'assets/catalogs/printed_names_pt_021.json',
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
}
