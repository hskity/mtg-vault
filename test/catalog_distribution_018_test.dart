import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mtg_vault/data/catalog_distribution.dart';
import 'package:mtg_vault/data/local_catalog.dart';
import 'package:mtg_vault/domain/card_print.dart';
import 'package:mtg_vault/recognition/print_resolver.dart';
import 'package:mtg_vault/recognition/scan_profile.dart';
import 'recognition_test.dart' show reading;
import 'scanner_017_test.dart' show NoNetwork;
import 'edition_library_test.dart' show MemoryCache;
import 'scanner_017_test.dart' show package, starter;

Future<(Uint8List, String)> signed(Map data, SimpleKeyPair key) async {
  final body = jsonEncode(data),
      signature = await Ed25519().sign(utf8.encode(body), keyPair: key);
  final pub = await key.extractPublicKey();
  return (
    Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'format': 2,
          'payload': body,
          'signature': base64Encode(signature.bytes),
        }),
      ),
    ),
    base64Encode(pub.bytes),
  );
}

Map object(Map<String, dynamic> data, String id) {
  final bytes = Uint8List.fromList(gzip.encode(package(data)));
  final hash = sha256.convert(bytes).toString();
  return {
    'id': id,
    'path': 'catalogs/$hash.json.gz',
    'sha256': hash,
    'bytes': bytes.length,
    'unpacked_bytes': package(data).length,
    'cards': (data['cards'] as List).length,
    'references': (data['references'] as List).length,
    'content': bytes,
  };
}

Map<String, dynamic> manifest(List<Map> objects, int sequence) => {
  'channel': 'mtg-retail-en',
  'sequence': sequence,
  'created_utc': DateTime.now().toUtc().toIso8601String(),
  'expires_utc': DateTime.now()
      .toUtc()
      .add(const Duration(days: 7))
      .toIso8601String(),
  'packages': [
    for (final p in objects) {...p}..remove('content'),
  ],
};
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Python-signed UTF8 manifests verify in the Dart reader', () async {
    final fixture = jsonDecode(
      File('test/fixtures/catalog_signature_018.json').readAsStringSync(),
    );
    final sync = CatalogDistribution(
      LocalCatalog(MemoryCache()),
      publicKey: fixture['public_key'],
    );
    final data = await sync.verifyManifest(
      Uint8List.fromList(utf8.encode(jsonEncode(fixture['manifest']))),
      allowExpired: true,
    );
    expect(data['description'], 'Éowyn — referência pública');
  });
  test(
    'Reversible physical prints use the one Oracle shared by both faces',
    () {
      final raw = Map<String, dynamic>.from((starter()['cards'] as List).first)
        ..remove('oracle_id');
      raw['card_faces'] = [
        {'name': 'Face A // Spell', 'oracle_id': 'same'},
        {'name': 'Face A // Spell', 'oracle_id': 'same'},
      ];
      expect(CardPrint(raw).oracleId, 'same');
      expect(CardPrint(raw).recognitionNames, containsAll(['Face A', 'Spell']));
      raw['card_faces'] = [
        {'oracle_id': 'a'},
        {'oracle_id': 'b'},
      ];
      expect(CardPrint(raw).oracleId, isEmpty);
    },
  );
  test(
    'Joint lookup exceeds the per-package reference limit without unproven uniqueness',
    () {
      final one = starter(), two = starter();
      final ref = (one['references'] as List).first;
      Map vector(int index) {
        final bytes = Uint8List(512)..fillRange(0, 512, 128);
        bytes[0] = index ~/ 256;
        bytes[1] = index % 256;
        return {...ref, 'vector': base64Encode(bytes)};
      }

      one['references'] = List.generate(6000, vector);
      two['references'] = List.generate(6000, (i) => vector(i + 6000));
      (two['aliases'] as Map)[(two['cards'] as List).first['oracle_id']] = [
        'Invented alias',
      ];
      final a = LocalCatalog.decode(
        MemoryCache(),
        package(one),
        trustedCoverage: true,
      );
      final b = LocalCatalog.decode(MemoryCache(), package(two));
      final aggregate = LocalCatalog(MemoryCache())..activatePackages([a, b]);
      expect(aggregate.packageCount, 2);
      expect(aggregate.referenceCount, 12000);
      expect(aggregate.identity('Attercop'), isNotEmpty);
      expect(aggregate.identity('Invented alias'), isEmpty);
      final onlyUnverified = LocalCatalog(MemoryCache())..activatePackages([b]);
      expect(onlyUnverified.identity('Attercop'), isEmpty);
      // Expiry of a proof must take effect without reopening the screen.
      a.trustSignedSnapshotUntil(
        DateTime.now().subtract(const Duration(seconds: 1)),
      );
      expect(aggregate.identity('Attercop'), isEmpty);
    },
  );
  for (final mode in [
    'success',
    'corrupt',
    'missing',
    'cancel',
    'tamper',
    'oversized',
    'rollback',
    'gzip-bomb',
    'expired',
  ]) {
    test('Signed differential set update is transactional: $mode', () async {
      final dir = await Directory.systemTemp.createTemp('catalog_sync_018_');
      final cache = MemoryCache(),
          catalog = LocalCatalog(
            MemoryCache(),
            folder: Directory('${dir.path}/legacy'),
          );
      final key = await Ed25519().newKeyPair();
      final first = object(starter(), 'a');
      var objects = [first];
      var sequence = 2;
      var calls = <String>[];
      var phase = 0;
      final manifestCache = <int, Uint8List>{};
      final client = MockClient((request) async {
        calls.add(request.url.path);
        if (request.url.path.endsWith('channel.json')) {
          if (manifestCache.containsKey(phase))
            return http.Response.bytes(manifestCache[phase]!, 200);
          final data = manifest(objects, sequence);
          if (phase == 1 && mode == 'oversized')
            (data['packages'] as List).first['unpacked_bytes'] =
                LocalCatalog.maxPackageBytes + 1;
          if (phase == 1 && mode == 'gzip-bomb')
            (data['packages'] as List).last['unpacked_bytes'] = 1;
          if (phase == 1 && mode == 'expired') {
            data['created_utc'] = DateTime.now()
                .subtract(const Duration(days: 8))
                .toUtc()
                .toIso8601String();
            data['expires_utc'] = DateTime.now()
                .subtract(const Duration(days: 1))
                .toUtc()
                .toIso8601String();
          }
          final pair = await signed(data, key);
          final bytes = phase == 1 && mode == 'tamper'
              ? Uint8List.fromList(
                  utf8.encode(
                    utf8
                        .decode(pair.$1)
                        .replaceFirst('mtg-retail-en', 'mtg-other-en'),
                  ),
                )
              : pair.$1;
          manifestCache[phase] = bytes;
          return http.Response.bytes(bytes, 200);
        }
        final obj = objects.firstWhere(
          (p) => request.url.path.endsWith(p['path']),
        );
        if (phase == 1 && mode == 'missing') return http.Response('', 404);
        if (phase == 1 && mode == 'corrupt')
          return http.Response.bytes(List.filled(obj['bytes'] as int, 42), 200);
        return http.Response.bytes(obj['content'] as Uint8List, 200);
      });
      final public = base64Encode((await key.extractPublicKey()).bytes);
      final sync = CatalogDistribution(
        catalog,
        folder: dir,
        publicKey: public,
        client: client,
      );
      try {
        await sync.synchronize(
          address: CatalogDistribution.defaultServer,
          current: () => true,
        );
        final pointer = File('${dir.path}/current.json');
        final original = await pointer.readAsBytes();
        expect(catalog.identity('Attercop'), isNotEmpty);
        calls.clear();
        // A second unchanged check fetches only the small manifest.
        await sync.synchronize(
          address: CatalogDistribution.defaultServer,
          current: () => true,
        );
        expect(calls, ['/biblioteca/channel.json']);
        phase = 1;
        sequence = mode == 'rollback' ? 1 : 3;
        final next = starter()..['version'] = 'changed';
        objects = [first, object(next, 'b')];
        calls.clear();
        var active = true;
        if (mode == 'success') {
          await sync.synchronize(
            address: CatalogDistribution.defaultServer,
            current: () => active,
          );
          expect(
            catalog.packageCount,
            3,
          ); // preserved legacy base + two remote packages
          expect(calls.where((p) => p.contains('/catalogs/')).length, 1);
          expect(await pointer.readAsBytes(), isNot(original));
          final reopened = LocalCatalog(
            cache,
            folder: Directory('${dir.path}/legacy'),
          );
          final restored = CatalogDistribution(
            reopened,
            folder: dir,
            publicKey: public,
            client: client,
          );
          await restored.load();
          expect(reopened.packageCount, 3);
          expect(reopened.identity('Attercop'), isNotEmpty);
        } else {
          await expectLater(
            sync.synchronize(
              address: CatalogDistribution.defaultServer,
              current: () => active,
              progress: (done, total, bytes) {
                if (mode == 'cancel' && done >= 1) active = false;
              },
            ),
            throwsA(anything),
          );
          expect(await pointer.readAsBytes(), original);
          expect(catalog.identity('Attercop'), isNotEmpty);
          expect(dir.listSync().where((f) => f.path.endsWith('.tmp')), isEmpty);
          expect(
            dir.listSync().where((f) => f.path.endsWith('.json.gz')).length,
            1,
          );
        }
      } finally {
        client.close();
        await dir.delete(recursive: true);
      }
    });
  }
  test(
    'Complete history of2000prints does not inflate each persisted scan or fake uniqueness',
    () async {
      final source = Map<String, dynamic>.from(
        (starter()['cards'] as List).first,
      );
      final cards = List.generate(
        2000,
        (i) => <String, dynamic>{
          ...source,
          'id':
              '${i.toRadixString(16).padLeft(8, '0')}-0000-4000-8000-000000000000',
          'collector_number': '$i',
          'finishes': ['nonfoil'],
          'promo': false,
          'full_art': false,
          'variation': false,
          'textless': false,
          'oversized': false,
          'border_color': 'black',
          'set_type': 'expansion',
          'frame_effects': <String>[],
          'promo_types': <String>[],
        },
      );
      final data = <String, dynamic>{
        'version': 'history',
        'created_utc': DateTime.now().toUtc().toIso8601String(),
        'cards': cards,
        'references': [],
        'complete_oracles': [source['oracle_id']],
        'aliases': {},
        'descriptor': 'gray-art-title-512-v1',
      };
      final catalog = LocalCatalog.decode(
        MemoryCache(),
        package(data),
        trustedCoverage: true,
      );
      final api = NoNetwork();
      try {
        final result = await PrintResolver(api).resolve(
          reading('', name: source['name']),
          profile: ScanProfile.balanced,
          catalog: catalog,
        );
        expect(result.standardAssumed, true);
        expect(result.uniquePrintVerified, false);
        expect(result.candidates.length, 32);
        expect(result.suggestedPrint, isNotNull);
        expect(catalog.identity(source['name']).length, 2000);
      } finally {
        api.close();
      }
    },
  );
  test('Storage setup failure releases the update guard for a retry', () async {
    final dir = await Directory.systemTemp.createTemp('catalog_no_storage_');
    final file = File('${dir.path}/not_a_directory')
      ..writeAsStringSync('preserve');
    final catalog = LocalCatalog(
      MemoryCache(),
      folder: Directory('${dir.path}/legacy'),
    );
    final client = MockClient((_) async => http.Response('', 404));
    final sync = CatalogDistribution(
      catalog,
      folder: Directory(file.path),
      client: client,
    );
    try {
      await expectLater(
        sync.synchronize(
          address: CatalogDistribution.defaultServer,
          current: () => true,
        ),
        throwsA(anything),
      );
      expect(sync.updating, false);
      expect(file.readAsStringSync(), 'preserve');
    } finally {
      client.close();
      await dir.delete(recursive: true);
    }
  });
  test('Untrusted URLs and traversal are refused before fetching', () {
    for (final s in [
      'http://public.example/',
      'file:///tmp/',
      'https://user:secret@example.com/',
      'https://x/?token=abc',
    ]) {
      expect(() => CatalogDistribution.serverUri(s), throwsFormatException);
    }
    expect(
      CatalogDistribution.serverUri(
        'http://192.168.15.4:8088/biblioteca',
      ).toString(),
      CatalogDistribution.defaultServer,
    );
  });
}
