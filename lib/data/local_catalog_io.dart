import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';
import '../domain/card_print.dart';
import '../recognition/evidence.dart';
import '../recognition/frame_quality.dart';
import 'api_cache.dart';
import 'scryfall_client.dart';

Uint8List catalogDescriptor(FrameSample sample) {
  final result = <int>[];
  for (final region in [(24, 16, .17, .58), (32, 4, .025, .145)]) {
    final (cols, rows, top, bottom) = region;
    final x0 = (sample.width * .12).round(), x1 = (sample.width * .88).round();
    final y0 = (sample.height * top).round(),
        y1 = (sample.height * bottom).round();
    final values = <double>[];
    for (var yy = 0; yy < rows; yy++) {
      for (var xx = 0; xx < cols; xx++) {
        final left = x0 + (x1 - x0) * xx ~/ cols,
            right = x0 + (x1 - x0) * (xx + 1) ~/ cols;
        final up = y0 + (y1 - y0) * yy ~/ rows,
            down = y0 + (y1 - y0) * (yy + 1) ~/ rows;
        var sum = 0, count = 0;
        for (var y = up; y < math.max(up + 1, down); y++) {
          for (var x = left; x < math.max(left + 1, right); x++) {
            sum += sample.pixels[y * sample.width + x];
            count++;
          }
        }
        values.add(sum / count);
      }
    }
    final mean = values.reduce((a, b) => a + b) / values.length;
    final std = math.max(
      12.0,
      math.sqrt(
        values.fold<double>(0, (n, v) => n + (v - mean) * (v - mean)) /
            values.length,
      ),
    );
    result.addAll(
      values.map((v) => (128 + (v - mean) / std * 32).round().clamp(0, 255)),
    );
  }
  return Uint8List.fromList(result);
}

Uint8List _coarse(Uint8List vector) => Uint8List.fromList([
  for (var by = 0; by < 4; by++)
    for (var bx = 0; bx < 4; bx++)
      [
            for (var y = by * 4; y < (by + 1) * 4; y++)
              for (var x = bx * 6; x < (bx + 1) * 6; x++) vector[y * 24 + x],
          ].reduce((a, b) => a + b) ~/
          24,
]);

class CatalogVisualMatch {
  const CatalogVisualMatch(this.cards, this.distance);
  final List<CardPrint> cards;
  final double distance;
  bool get accepted => cards.isNotEmpty && distance <= 28;
}

class _Reference {
  _Reference(this.id, this.vector) : coarse = _coarse(vector);
  final String id;
  final Uint8List vector, coarse;
}

class _DetachedCatalogCache implements ApiCache {
  const _DetachedCatalogCache();
  @override
  Future<CacheEntry?> readCache(String key) async => null;
  @override
  Future<void> writeCache(String key, CacheEntry entry) async {}
}

List<LocalCatalog> _decodeBundledCatalogs(List<Uint8List> assets) => [
  for (final bytes in assets)
    LocalCatalog.decode(
      const _DetachedCatalogCache(),
      bytes,
      trustedCoverage: true,
    ),
];

/// Bounded catalog, separate from collection DB; bundled starter has declared coverage.
class LocalCatalog {
  LocalCatalog(this.cache, {this.folder});
  final ApiCache cache;
  final Directory? folder;
  static const maxPackageBytes = 32 * 1024 * 1024,
      maxCards = 10000,
      maxReferences = 10000;
  String version = '', digest = '';
  DateTime created = DateTime.utc(2000);
  Map<String, CardPrint> cards = {};
  Map<String, Set<String>> aliases = {};
  Set<String> completeOracles = {};
  bool _verified = false;
  DateTime? _trustedUntil;
  List<LocalCatalog> _children = [];
  Map<String, Set<String>> _names = {};
  Map<String, List<CardPrint>> _byOracle = {};
  final Map<String, LocalCatalog> _proofs = {};
  int get packageCount =>
      _children.isEmpty ? (ready ? 1 : 0) : _children.length;
  void trustSignedSnapshotUntil(DateTime expiry) {
    _trustedUntil = expiry;
    _verified = true;
  }

  void _index() {
    _names = {};
    _byOracle = {};
    for (final card in cards.values) {
      (_byOracle[card.oracleId] ??= []).add(card);
    }
    for (final e in aliases.entries) {
      for (final name in e.value) {
        (_names[canonicalName(name)] ??= {}).add(e.key);
      }
    }
  }

  /// Merge once outside capture. References are shared, not copied per frame.
  void activatePackages(List<LocalCatalog> packages) {
    if (packages.isEmpty) throw const FormatException('Nenhum pacote válido.');
    final mergedCards = <String, CardPrint>{};
    final mergedAliases = <String, Set<String>>{};
    final mergedRefs = <String, _Reference>{};
    final mergedProofs = <String, LocalCatalog>{};
    for (final p in packages) {
      mergedCards.addAll(p.cards);
      for (final a in p.aliases.entries) {
        (mergedAliases[a.key] ??= {}).addAll(a.value);
      }
      for (final r in p._references) {
        mergedRefs['${r.id}:${base64Encode(r.vector)}'] = r;
      }
      for (final oracle in p.completeOracles) {
        if (p.verified) mergedProofs[oracle] = p;
      }
    }
    if (mergedCards.length > 120000 || mergedRefs.length > 40000) {
      throw const FormatException('Cobertura excede o orçamento do aparelho.');
    }
    // A newer partial set may reveal prints absent from an older full-history
    // proof. Keep the data, but never retain a uniqueness proof that omits them.
    for (final card in mergedCards.values) {
      final proof = mergedProofs[card.oracleId];
      if (proof != null && !proof.cards.containsKey(card.id)) {
        mergedProofs.remove(card.oracleId);
      }
    }
    _proofs
      ..clear()
      ..addAll(mergedProofs);
    _children = List.of(packages);
    cards = mergedCards;
    aliases = mergedAliases;
    _references = mergedRefs.values.toList();
    completeOracles = _proofs.keys.toSet();
    version = '${packages.length} pacotes';
    created = packages
        .map((p) => p.created)
        .reduce((a, b) => a.isAfter(b) ? a : b);
    _index();
  }

  List<_Reference> _references = [];
  bool get ready => cards.isNotEmpty;
  bool get fresh => _children.isNotEmpty
      ? _children.any((p) => p.verified)
      : _trustedUntil != null
      ? DateTime.now().isBefore(_trustedUntil!)
      : DateTime.now().difference(created) <= const Duration(days: 7) &&
            created.isBefore(DateTime.now().add(const Duration(days: 1)));
  bool get verified => _children.isNotEmpty
      ? _children.any((p) => p.verified)
      : _verified && fresh;
  int get identityCount => cards.values.map((c) => c.oracleId).toSet().length;
  int get referenceCount => _references.length;
  Future<Directory> _folder() async =>
      folder ??
      Directory(path.join(await getDatabasesPath(), 'mtg_recognition'));

  static LocalCatalog decode(
    ApiCache cache,
    Uint8List bytes, {
    bool trustedCoverage = false,
    Directory? folder,
  }) {
    if (bytes.length > maxPackageBytes)
      throw const FormatException('Pacote excede32MiB.');
    final outer = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    if (outer['format'] != 1 || outer['payload'] is! String)
      throw const FormatException('Formato de catálogo inválido.');
    final body = outer['payload'] as String;
    final digest = sha256.convert(utf8.encode(body)).toString();
    if (digest != outer['sha256'])
      throw const FormatException('Integridade do catálogo inválida.');
    final data = jsonDecode(body) as Map<String, dynamic>;
    if (data['descriptor'] != 'gray-art-title-512-v1')
      throw const FormatException('Índice incompatível.');
    final rows = data['cards'] as List, refs = data['references'] as List;
    if (rows.isEmpty || rows.length > maxCards || refs.length > maxReferences)
      throw const FormatException('Cobertura fora do limite.');
    final catalog = LocalCatalog(cache, folder: folder)
      ..version = data['version'] as String
      ..created = DateTime.parse(data['created_utc'] as String)
      ..digest = digest
      .._verified = trustedCoverage;
    for (final row in rows) {
      final card = CardPrint(Map<String, dynamic>.from(row as Map));
      if (!card.isPaper ||
          card.language != 'en' ||
          !RegExp(r'^[a-fA-F0-9-]{36}$').hasMatch(card.oracleId) ||
          catalog.cards.containsKey(card.id))
        throw const FormatException(
          'Identidade/idioma/impressão inconsistente.',
        );
      catalog.cards[card.id] = card;
      (catalog.aliases[card.oracleId] ??= {}).addAll(card.recognitionNames);
    }
    for (final entry in (data['aliases'] as Map? ?? {}).entries) {
      if (!catalog.aliases.containsKey(entry.key))
        throw const FormatException('Alias sem identidade.');
      catalog.aliases[entry.key]!.addAll((entry.value as List).cast<String>());
    }
    catalog.completeOracles = (data['complete_oracles'] as List)
        .cast<String>()
        .toSet();
    if (catalog.completeOracles.any((id) => !catalog.aliases.containsKey(id)))
      throw const FormatException('Cobertura inconsistente.');
    for (final row in refs) {
      final vector = base64Decode(row['vector'] as String),
          id = row['id'] as String;
      if (vector.length != 512 || !catalog.cards.containsKey(id))
        throw const FormatException('Referência visual inconsistente.');
      catalog._references.add(_Reference(id, vector));
    }
    catalog._index();
    return catalog;
  }

  void _replace(LocalCatalog other) {
    version = other.version;
    digest = other.digest;
    created = other.created;
    cards = other.cards;
    aliases = other.aliases;
    completeOracles = other.completeOracles;
    _verified = other._verified;
    _references = other._references;
    _trustedUntil = other._trustedUntil;
    _children = other._children;
    _proofs
      ..clear()
      ..addAll(other._proofs);
    _index();
  }

  void adoptPrepared(LocalCatalog prepared) => _replace(prepared);

  Future<void> load() async {
    final bundledBytes = <Uint8List>[];
    for (final asset in [
      'assets/catalogs/starter_017.json',
      'assets/catalogs/star_trek_031.json',
    ]) {
      final data = await rootBundle.load(asset);
      bundledBytes.add(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
    }
    final detached = await compute(
      _decodeBundledCatalogs,
      bundledBytes,
      debugLabel: 'LocalCatalog.load',
    );
    final packages = [
      for (final pkg in detached)
        LocalCatalog(cache, folder: folder)..adoptPrepared(pkg),
    ];
    try {
      final file = File(path.join((await _folder()).path, 'active.json'));
      if (await file.exists() && await file.length() <= maxPackageBytes) {
        final loaded = decode(cache, await file.readAsBytes(), folder: folder);
        final proof = await cache.readCache(
          'mtg-local:catalog:verification:${loaded.digest}',
        );
        loaded._verified =
            proof?.body == loaded.digest &&
            proof!.expiresAt.isAfter(DateTime.now());
        packages.add(loaded);
      }
    } catch (_) {
      // Preserve the bundled base when an optional installed update is corrupt.
    }
    // Installed packages must not hide newer bundled sets. No persistent file,
    // collection, scan draft or personal correction is rewritten by this merge.
    packages.sort((a, b) => a.created.compareTo(b.created));
    activatePackages(packages);
  }

  Future<void> importPackage(
    Uint8List bytes, {
    required ScryfallClient api,
    required bool Function() current,
  }) async {
    final next = decode(cache, bytes, folder: folder);
    if (!next.fresh)
      throw const FormatException(
        'Recrie o pacote para obter referências recentes.',
      );
    // A checksum detects corruption; imported completeness additionally needs official verification.
    for (final oracle in next.cards.values.map((c) => c.oracleId).toSet()) {
      if (!current()) throw StateError('Importação cancelada.');
      final all = await api.searchPrints('oracleid:$oracle lang:en');
      final expected = next.cards.values
          .where((c) => c.oracleId == oracle)
          .map((c) => c.id)
          .toSet();
      final actual = all.value
          .where((c) => c.isPaper && c.language == 'en')
          .map((c) => c.id)
          .toSet();
      if (all.stale ||
          all.value.any((c) => c.oracleId != oracle) ||
          expected.difference(actual).isNotEmpty ||
          (next.completeOracles.contains(oracle) &&
              actual.difference(expected).isNotEmpty))
        throw StateError(
          'Cobertura incompleta ou vencida; pacote anterior preservado.',
        );
      final official = {for (final card in all.value) card.id: card};
      for (final id in expected) {
        final supplied = next.cards[id]!.raw;
        for (final field in supplied.keys) {
          if (jsonEncode(_canonical(supplied[field])) !=
              jsonEncode(_canonical(official[id]!.raw[field]))) {
            throw StateError('Metadados divergentes do catálogo oficial.');
          }
        }
      }
      final knownNames = {
        for (final card in all.value)
          ...card.recognitionNames.map(canonicalName),
        if (verified) ...?aliases[oracle]?.map(canonicalName),
      };
      for (final alias in next.aliases[oracle] ?? <String>{}) {
        if (knownNames.contains(canonicalName(alias))) continue;
        if (!current()) throw StateError('Importação cancelada.');
        final named = await api.fuzzyName(alias);
        if (named.stale ||
            named.value?.oracleId != oracle ||
            !(named.value?.recognitionNames.any(
                  (n) => canonicalName(n) == canonicalName(alias),
                ) ??
                false)) {
          throw StateError('Nome alternativo sem confirmação oficial.');
        }
      }
    }
    if (!current()) throw StateError('Importação cancelada.');
    final directory = await _folder();
    await directory.create(recursive: true);
    final stage = File(
      path.join(
        directory.path,
        'staging-${DateTime.now().microsecondsSinceEpoch}.json',
      ),
    );
    try {
      await stage.writeAsBytes(bytes, flush: true);
      if (!current()) throw StateError('Importação cancelada.');
      await cache.writeCache(
        'mtg-local:catalog:verification:${next.digest}',
        CacheEntry(next.digest, DateTime.now().add(const Duration(days: 7))),
      );
      if (!current()) throw StateError('Importação cancelada.');
      await stage.rename(path.join(directory.path, 'active.json'));
      next._verified = true;
      _replace(next);
    } finally {
      if (await stage.exists()) await stage.delete();
    }
  }

  List<CardPrint> identity(String name) {
    final oracles = _names[canonicalName(name)] ?? <String>{};
    if (oracles.length != 1) return [];
    final oracle = oracles.single;
    if (_children.isNotEmpty) {
      final proof = _proofs[oracle];
      final trustedName = _children.any(
        (p) =>
            p.verified &&
            (p._names[canonicalName(name)]?.contains(oracle) ?? false),
      );
      return proof != null && proof.verified && trustedName
          ? proof._byOracle[oracle] ?? []
          : [];
    }
    if (!verified || !completeOracles.contains(oracle)) return [];
    return _byOracle[oracle] ?? [];
  }

  List<CardPrint> printsForOracle(String oracle) => _byOracle[oracle] ?? [];

  bool hasVerifiedCompleteOracle(String oracle) => _children.isNotEmpty
      ? _proofs[oracle]?.verified ?? false
      : verified && completeOracles.contains(oracle);

  List<String> namesFor(Iterable<CardPrint> candidates) => {
    for (final c in candidates) ...aliases[c.oracleId] ?? c.recognitionNames,
  }.toList();
  CatalogVisualMatch match(FrameSample sample) {
    if (!ready ||
        _references.isEmpty ||
        sample.width < 32 ||
        sample.height < 32)
      return const CatalogVisualMatch([], 255);
    if (sample.contrast < 8 || sample.detail < 4)
      return const CatalogVisualMatch([], 255);
    final vector = catalogDescriptor(sample), coarse = _coarse(vector);
    double difference(Uint8List a, Uint8List b) {
      var sum = 0;
      for (var i = 0; i < a.length; i++) sum += (a[i] - b[i]).abs();
      return sum / a.length;
    }

    final shortlist =
        _references.map((r) => (r, difference(coarse, r.coarse))).toList()
          ..sort((a, b) => a.$2.compareTo(b.$2));
    final ranked = shortlist.take(64).map((pair) {
      final ref = pair.$1;
      var art = 0, title = 0;
      for (var i = 0; i < 384; i++) art += (vector[i] - ref.vector[i]).abs();
      for (var i = 384; i < 512; i++)
        title += (vector[i] - ref.vector[i]).abs();
      return (ref, .9 * art / 384 + .1 * title / 128);
    }).toList()..sort((a, b) => a.$2.compareTo(b.$2));
    final best = ranked.first.$2;
    if (best > 28) return CatalogVisualMatch([], best);
    final ids = <String>{};
    final selected = <CardPrint>[];
    for (final pair in ranked) {
      if (pair.$2 > math.min(28, best + 6)) break;
      if (ids.add(pair.$1.id)) selected.add(cards[pair.$1.id]!);
      if (selected.length >= 8) break;
    }
    return CatalogVisualMatch(selected, best);
  }
}

// Stable deep comparison; package metadata must match the official response.
Object? _canonical(Object? value) {
  if (value is Map) {
    final keys = value.keys.cast<String>().toList()..sort();
    return {for (final key in keys) key: _canonical(value[key])};
  }
  if (value is List) return value.map(_canonical).toList();
  return value;
}
