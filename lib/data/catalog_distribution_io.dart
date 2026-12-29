import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';
import 'catalog_trust.dart';
import 'local_catalog.dart';
import 'scryfall_client.dart';

/// Downloads are explicit and run on the paused catalog screen, never during capture.
/// One manifest switch commits the whole set. SHA-addressed objects allow differential updates.
class CatalogDistribution {
  CatalogDistribution(
    this.catalog, {
    this.folder,
    this.publicKey,
    http.Client? client,
  }) : _client = client;
  final LocalCatalog catalog;
  final Directory? folder;
  final String? publicKey;
  final http.Client? _client;
  static const defaultServer = 'http://192.168.15.4:8088/biblioteca/';
  static const maxSetBytes = 128 * 1024 * 1024;
  static const maxDownloadBytes = 32 * 1024 * 1024;
  String server = defaultServer, channelVersion = '', lastWarning = '';
  int installedBytes = 0;
  bool updating = false;
  bool _loaded = false;
  Future<void>? _loading;
  LocalCatalog? _base;
  List<LocalCatalog> _installed = [];
  Map<String, dynamic>? _lastManifest;
  Future<Directory> get directory async =>
      folder ??
      Directory(
        path.join(await getDatabasesPath(), 'mtg_recognition', 'packages'),
      );

  static Uri serverUri(String input) {
    final uri = Uri.parse(input.trim());
    final privateIp = RegExp(
      r'^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)',
    ).hasMatch(uri.host);
    if (uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        !(uri.scheme == 'https' || (uri.scheme == 'http' && privateIp)) ||
        uri.host.isEmpty) {
      throw const FormatException(
        'Use HTTPS ou o endereço IP do servidor na rede local.',
      );
    }
    return uri.replace(
      path: uri.path.endsWith('/') ? uri.path : '${uri.path}/',
    );
  }

  static Uri _objectUri(Uri base, String value) {
    if (!RegExp(r'^catalogs/[a-f0-9]{64}\.json\.gz$').hasMatch(value)) {
      throw const FormatException('Caminho de pacote inválido.');
    }
    return base.resolve(value);
  }

  Future<Map<String, dynamic>> verifyManifest(
    Uint8List bytes, {
    bool allowExpired = false,
  }) async {
    if (bytes.length > 1024 * 1024)
      throw const FormatException('Manifesto excede o limite.');
    final outer = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    if (outer['format'] != 2 || outer['payload'] is! String)
      throw const FormatException('Canal incompatível.');
    final body = outer['payload'] as String;
    final key = SimplePublicKey(
      base64Decode(publicKey ?? catalogPublicKey),
      type: KeyPairType.ed25519,
    );
    if (!await Ed25519().verify(
      utf8.encode(body),
      signature: Signature(
        base64Decode(outer['signature'] as String),
        publicKey: key,
      ),
    )) {
      throw const FormatException('Assinatura do catálogo não confere.');
    }
    final data = jsonDecode(body) as Map<String, dynamic>;
    if (data['channel'] != 'mtg-retail-en')
      throw const FormatException('Canal de atualização desconhecido.');
    final created = DateTime.parse(data['created_utc'] as String);
    final expires = DateTime.parse(data['expires_utc'] as String);
    final now = DateTime.now();
    if (created.isAfter(now.add(const Duration(days: 1))) ||
        expires.isAfter(created.add(const Duration(days: 8))) ||
        !expires.isAfter(created) ||
        (!allowExpired && !expires.isAfter(now)))
      throw const FormatException(
        'Catálogo vencido; atualize a preparação no servidor.',
      );
    final list = (data['packages'] as List).cast<Map<String, dynamic>>();
    if (list.isEmpty || list.length > 128 || data['sequence'] is! int)
      throw const FormatException('Conjunto fora do limite.');
    var unpacked = 0, downloaded = 0, cards = 0, refs = 0;
    final ids = <String>{}, hashes = <String>{};
    for (final p in list) {
      if (!ids.add(p['id'] as String) ||
          !hashes.add(p['sha256'] as String) ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(p['sha256'] as String) ||
          p['path'] != 'catalogs/${p['sha256']}.json.gz')
        throw const FormatException('Pacote duplicado ou inválido.');
      for (final field in ['bytes', 'unpacked_bytes', 'cards', 'references']) {
        if (p[field] is! int || (p[field] as int) < 0)
          throw const FormatException('Tamanho inválido.');
      }
      if (p['bytes'] == 0 ||
          p['bytes'] > LocalCatalog.maxPackageBytes ||
          p['unpacked_bytes'] > LocalCatalog.maxPackageBytes ||
          p['cards'] == 0 ||
          p['cards'] > LocalCatalog.maxCards ||
          p['references'] > LocalCatalog.maxReferences)
        throw const FormatException('Pacote fora do limite.');
      unpacked += p['unpacked_bytes'] as int;
      downloaded += p['bytes'] as int;
      cards += p['cards'] as int;
      refs += p['references'] as int;
    }
    if (unpacked > maxSetBytes ||
        downloaded > maxDownloadBytes ||
        cards > 120000 ||
        refs > 40000)
      throw const FormatException('A base excede o orçamento do aparelho.');
    return data;
  }

  Future<void> load() async {
    if (_loaded) return;
    final running = _loading ??= _readInstalled();
    try {
      await running;
      _loaded = true;
      if (lastWarning.isEmpty || _lastManifest != null)
        await _cleanup(await directory);
    } finally {
      if (identical(_loading, running)) _loading = null;
    }
  }

  Future<void> _readInstalled() async {
    await catalog.load();
    // Snapshot the loaded base: activation replaces maps rather than mutating them.
    // Avoid reading and decoding the same catalog twice during scanner startup.
    _base = LocalCatalog(catalog.cache, folder: catalog.folder)
      ..adoptPrepared(catalog);
    final dir = await directory;
    try {
      final config = File(path.join(dir.path, 'server.txt'));
      if (await config.exists())
        server = serverUri(await config.readAsString()).toString();
      final pointer = File(path.join(dir.path, 'current.json'));
      if (!await pointer.exists()) return;
      final bytes = await pointer.readAsBytes();
      final data = await verifyManifest(bytes, allowExpired: true);
      final loaded = <LocalCatalog>[];
      for (final p in data['packages'] as List) {
        final file = File(path.join(dir.path, '${p['sha256']}.json.gz'));
        if (!await file.exists() || await file.length() != p['bytes'])
          throw const FormatException('Pacote local incompleto.');
        loaded.add(
          _decodeObject(
            await file.readAsBytes(),
            p,
            DateTime.parse(data['expires_utc']),
          ),
        );
        await Future<void>.delayed(Duration.zero);
      }
      _activate(loaded, data);
    } catch (_) {
      lastWarning =
          'Base do servidor indisponível ou incompleta. A base anterior do aplicativo continua disponível.';
    }
  }

  static Uint8List _unzipBounded(Uint8List bytes, int expected) {
    final sink = _BoundedBytes(expected);
    final decoder = gzip.decoder.startChunkedConversion(sink);
    decoder.add(bytes);
    decoder.close();
    return sink.result;
  }

  LocalCatalog _decodeObject(Uint8List bytes, Map p, DateTime expiry) {
    if (bytes.length != p['bytes'] ||
        sha256.convert(bytes).toString() != p['sha256'])
      throw const FormatException('Integridade do pacote não confere.');
    final unpacked = _unzipBounded(bytes, p['unpacked_bytes'] as int);
    final decoded = LocalCatalog.decode(catalog.cache, unpacked);
    if (decoded.cards.length != p['cards'] ||
        decoded.referenceCount != p['references'])
      throw const FormatException('Cobertura do pacote não confere.');
    decoded.trustSignedSnapshotUntil(expiry);
    return decoded;
  }

  void _activate(
    List<LocalCatalog> packages,
    Map<String, dynamic> data, {
    LocalCatalog? aggregate,
  }) {
    if (aggregate != null) {
      catalog.adoptPrepared(aggregate);
    } else {
      catalog.activatePackages([if (_base != null) _base!, ...packages]);
    }
    _installed = packages;
    _lastManifest = data;
    channelVersion = '${data['sequence']}';
    installedBytes = (data['packages'] as List).fold<int>(
      0,
      (a, p) => a + (p['bytes'] as int),
    );
    lastWarning = DateTime.parse(data['expires_utc']).isAfter(DateTime.now())
        ? ''
        : 'Base vencida: imagens sugerem candidatos; impressão volta à verificação online.';
  }

  Future<Uint8List> _download(
    http.Client client,
    Uri url,
    int limit,
    bool Function() current,
    void Function(int)? bytesReceived,
  ) async {
    if (!current()) throw StateError('Atualização cancelada.');
    final response = await client
        .send(http.Request('GET', url)..followRedirects = false)
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200)
      throw HttpException('Servidor respondeu ${response.statusCode}.');
    if (response.contentLength != null && response.contentLength! > limit)
      throw const FormatException('Download excede o limite.');
    final out = BytesBuilder(copy: false);
    var count = 0;
    await for (final chunk in response.stream.timeout(
      const Duration(seconds: 20),
    )) {
      if (!current()) throw StateError('Atualização cancelada.');
      count += chunk.length;
      if (count > limit)
        throw const FormatException('Download excede o limite.');
      out.add(chunk);
      bytesReceived?.call(count);
    }
    return out.takeBytes();
  }

  Future<void> synchronize({
    required String address,
    required bool Function() current,
    void Function(int done, int total, int downloaded)? progress,
  }) async {
    if (updating) throw StateError('Já existe uma atualização em andamento.');
    updating = true;
    final client = _client ?? http.Client();
    Directory? dir;
    var downloaded = 0;
    try {
      if (!_loaded) await load();
      dir = await directory;
      await dir.create(recursive: true);
      final base = serverUri(address);
      final manifestBytes = await _download(
        client,
        base.resolve('channel.json'),
        1024 * 1024,
        current,
        null,
      );
      final data = await verifyManifest(manifestBytes);
      if (_lastManifest != null &&
          (data['sequence'] as int) < (_lastManifest!['sequence'] as int))
        throw const FormatException(
          'O servidor ofereceu uma versão mais antiga.',
        );
      final list = (data['packages'] as List).cast<Map<String, dynamic>>();
      final loaded = <LocalCatalog>[];
      for (var index = 0; index < list.length; index++) {
        if (!current()) throw StateError('Atualização cancelada.');
        final p = list[index];
        final file = File(path.join(dir.path, '${p['sha256']}.json.gz'));
        Uint8List bytes;
        if (await file.exists() && await file.length() == p['bytes']) {
          bytes = await file.readAsBytes();
          if (sha256.convert(bytes).toString() != p['sha256']) {
            bytes = await _download(
              client,
              _objectUri(base, p['path']),
              p['bytes'],
              current,
              null,
            );
            downloaded += bytes.length;
          }
        } else {
          bytes = await _download(
            client,
            _objectUri(base, p['path']),
            p['bytes'],
            current,
            (n) => progress?.call(index, list.length, downloaded + n),
          );
          downloaded += bytes.length;
        }
        final decoded = _decodeObject(
          bytes,
          p,
          DateTime.parse(data['expires_utc']),
        );
        if (!current()) throw StateError('Atualização cancelada.');
        if (!await file.exists() ||
            sha256.convert(await file.readAsBytes()).toString() !=
                p['sha256']) {
          final stage = File('${file.path}.tmp');
          await stage.writeAsBytes(bytes, flush: true);
          await stage.rename(file.path);
        }
        loaded.add(decoded);
        progress?.call(index + 1, list.length, downloaded);
        await Future<void>.delayed(Duration.zero);
      }
      if (!current()) throw StateError('Atualização cancelada.');
      // Validate aggregate bounds before the pointer changes.
      final probe = LocalCatalog(catalog.cache)
        ..activatePackages([if (_base != null) _base!, ...loaded]);
      if (!probe.ready) throw const FormatException('Base vazia.');
      final pointer = File(path.join(dir.path, 'current.json'));
      final stage = File('${pointer.path}.tmp');
      await stage.writeAsBytes(manifestBytes, flush: true);
      if (!current()) throw StateError('Atualização cancelada.');
      await stage.rename(pointer.path);
      server = base.toString();
      try {
        await File(
          path.join(dir.path, 'server.txt'),
        ).writeAsString(server, flush: true);
      } catch (_) {}
      _activate(loaded, data, aggregate: probe);
      // Only referenced objects survive. Failed transfers are cleaned in finally as well.
    } finally {
      if (_client == null) client.close();
      updating = false;
      if (dir != null) await _cleanup(dir);
    }
  }

  Future<void> _cleanup(Directory dir) async {
    final keep = {
      for (final p in _lastManifest?['packages'] as List? ?? [])
        '${p['sha256']}.json.gz',
    };
    try {
      await for (final file in dir.list(followLinks: false)) {
        if (file is! File) continue;
        final name = path.basename(file.path);
        if (name.endsWith('.tmp') ||
            (RegExp(r'^[a-f0-9]{64}\.json\.gz$').hasMatch(name) &&
                !keep.contains(name)))
          await file.delete();
      }
    } catch (_) {
      /* Keep the valid pointer even if stale-object cleanup fails. */
    }
  }

  Future<void> importLegacy(
    Uint8List bytes, {
    required ScryfallClient api,
    required bool Function() current,
  }) async {
    final next = LocalCatalog(catalog.cache, folder: catalog.folder);
    await next.importPackage(bytes, api: api, current: current);
    // Rebuild the base from all bundled sets plus the imported package, so a
    // legacy import cannot hide a newly bundled set during this session.
    await catalog.load();
    _base = LocalCatalog(catalog.cache, folder: catalog.folder)
      ..adoptPrepared(catalog);
    if (_installed.isNotEmpty) {
      catalog.activatePackages([_base!, ..._installed]);
    }
  }
}

class _BoundedBytes implements Sink<List<int>> {
  _BoundedBytes(this.expected);
  final int expected;
  final BytesBuilder _out = BytesBuilder(copy: false);
  int count = 0;
  @override
  void add(List<int> bytes) {
    count += bytes.length;
    if (count > expected || count > LocalCatalog.maxPackageBytes)
      throw const FormatException('Descompressão excede o tamanho declarado.');
    _out.add(bytes);
  }

  @override
  void close() {
    if (count != expected) throw const FormatException('Pacote truncado.');
  }

  Uint8List get result => _out.takeBytes();
}
