import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mtg_vault/core/app_theme.dart';
import 'package:mtg_vault/data/api_cache.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/data/deck_import_service.dart';
import 'package:mtg_vault/data/local_catalog.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/data/sync_client.dart';
import 'package:mtg_vault/domain/deck.dart';
import 'package:mtg_vault/domain/deck_categorizer.dart';
import 'package:mtg_vault/domain/deck_url_importer.dart';
import 'package:mtg_vault/features/decks/deck_builder_screen.dart';
import 'package:mtg_vault/features/decks/deck_picker.dart';
import 'package:mtg_vault/features/decks/decks_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Map<String, dynamic> _cardJson({
  required String id,
  required String oracleId,
  required String name,
  required String setCode,
  required String collectorNumber,
  required String typeLine,
  String oracleText = '',
  String manaCost = '{1}',
  double cmc = 1.0,
  List<String> colors = const [],
  List<String> colorIdentity = const [],
}) => {
  'id': id,
  'oracle_id': oracleId,
  'name': name,
  'set': setCode,
  'set_name': setCode.toUpperCase(),
  'collector_number': collectorNumber,
  'lang': 'en',
  'type_line': typeLine,
  'oracle_text': oracleText,
  'mana_cost': manaCost,
  'cmc': cmc,
  'colors': colors,
  'color_identity': colorIdentity,
  'games': ['paper'],
  'finishes': ['nonfoil', 'foil'],
};

Uint8List _encodeCatalogPackage(List<Map<String, dynamic>> cards) {
  final payload = jsonEncode({
    'version': 'test-direct-import',
    'descriptor': 'gray-art-title-512-v1',
    'created_utc': DateTime.now().toUtc().toIso8601String(),
    'cards': cards,
    'references': const [],
    'complete_oracles': [
      for (final c in cards) c['oracle_id'],
    ],
  });
  final digest = sha256.convert(utf8.encode(payload)).toString();
  return utf8.encode(
    jsonEncode({'format': 1, 'sha256': digest, 'payload': payload}),
  );
}

Future<void> _settleAsync(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 60; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump(const Duration(milliseconds: 50));
    if (find.byType(LinearProgressIndicator).evaluate().isEmpty &&
        find.byType(CircularProgressIndicator).evaluate().isEmpty) {
      break;
    }
  }
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await tester.pumpAndSettle();
}

http.Response _jsonResponse(Object data, [int statusCode = 200]) =>
    http.Response(
      jsonEncode(data),
      statusCode,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

ScryfallClient _buildMockScryfall(
  CollectionStore store,
  List<Map<String, dynamic>> catalogCards,
) {
  return ScryfallClient(
    cache: store,
    client: MockClient((request) async {
      final path = request.url.path;
      if (path.startsWith('/cards/') && path != '/cards/search' && path != '/cards/named') {
        final id = path.split('/').last.toLowerCase();
        for (final c in catalogCards) {
          if ((c['id'] as String).toLowerCase() == id) {
            return _jsonResponse(c);
          }
        }
        return _jsonResponse({}, 404);
      }
      if (path == '/cards/search') {
        final q = (request.url.queryParameters['q'] ?? '').toLowerCase();
        final matches = catalogCards.where((c) {
          final name = (c['name'] as String).toLowerCase();
          final set = (c['set'] as String).toLowerCase();
          if (!q.contains(name)) return false;
          final setMatch = RegExp(r'set:([a-z0-9]+)').firstMatch(q);
          if (setMatch != null && set != setMatch.group(1)) return false;
          return true;
        }).toList();
        return _jsonResponse({'data': matches, 'has_more': false});
      }
      if (path == '/cards/named') {
        final fuzzy = (request.url.queryParameters['fuzzy'] ?? '').toLowerCase();
        for (final c in catalogCards) {
          if ((c['name'] as String).toLowerCase() == fuzzy) {
            return _jsonResponse(c);
          }
        }
      }
      return _jsonResponse({}, 404);
    }),
  );
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  final atraxa = _cardJson(
    id: '11111111-1111-1111-1111-111111111111',
    oracleId: 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
    name: "Atraxa, Praetors' Voice",
    setCode: 'cmm',
    collectorNumber: '1',
    typeLine: 'Legendary Creature — Phyrexian Angel Horror',
    oracleText: 'Flying, vigilance, deathtouch, lifelink',
    manaCost: '{G}{W}{U}{B}',
    cmc: 4,
    colors: ['G', 'W', 'U', 'B'],
    colorIdentity: ['G', 'W', 'U', 'B'],
  );
  final solRing = _cardJson(
    id: '22222222-2222-2222-2222-222222222222',
    oracleId: 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
    name: 'Sol Ring',
    setCode: 'cmm',
    collectorNumber: '410',
    typeLine: 'Artifact',
    oracleText: '{T}: Add {C}{C}.',
    manaCost: '{1}',
    cmc: 1,
  );
  final bolt = _cardJson(
    id: '33333333-3333-3333-3333-333333333333',
    oracleId: 'cccccccc-cccc-cccc-cccc-cccccccccccc',
    name: 'Lightning Bolt',
    setCode: 'm11',
    collectorNumber: '149',
    typeLine: 'Instant',
    oracleText: 'Lightning Bolt deals 3 damage to any target.',
    manaCost: '{R}',
    cmc: 1,
    colors: ['R'],
    colorIdentity: ['R'],
  );
  final restInPeace = _cardJson(
    id: '44444444-4444-4444-4444-444444444444',
    oracleId: 'dddddddd-dddd-dddd-dddd-dddddddddddd',
    name: 'Rest in Peace',
    setCode: 'rtr',
    collectorNumber: '18',
    typeLine: 'Enchantment',
    oracleText: 'When Rest in Peace enters, exile all graveyards.',
    manaCost: '{1}{W}',
    cmc: 2,
    colors: ['W'],
    colorIdentity: ['W'],
  );

  final allCards = [atraxa, solRing, bolt, restInPeace];

  group('DeckUrlImporter metadados e formatos', () {
    test('extrai nome, formato, hubs, authorTags e zonas do Moxfield', () async {
      final client = MockClient((request) async {
        expect(
          request.url.toString(),
          'https://api2.moxfield.com/v3/decks/all/abc123',
        );
        return http.Response(
          jsonEncode({
            'name': 'Atraxa Superfriends',
            'format': 'commander',
            'description': 'Proliferate control',
            'hubs': [
              {'name': 'Planeswalkers'},
              {'name': 'ramp'},
            ],
            'authorTags': {
              'Sol Ring': ['Mana Rocks', 'Ramp'],
            },
            'boards': {
              'commanders': {
                'cards': {
                  "Atraxa, Praetors' Voice": {
                    'quantity': 1,
                    'card': {
                      'name': "Atraxa, Praetors' Voice",
                      'set': 'cmm',
                      'cn': '1',
                      'scryfall_id': atraxa['id'],
                    },
                  },
                },
              },
              'mainboard': {
                'cards': {
                  'Sol Ring': {
                    'quantity': 1,
                    'card': {
                      'name': 'Sol Ring',
                      'set': 'cmm',
                      'cn': '410',
                      'scryfall_id': solRing['id'],
                    },
                  },
                },
              },
              'sideboard': {
                'cards': {
                  'Rest in Peace': {
                    'quantity': 1,
                    'card': {
                      'name': 'Rest in Peace',
                      'set': 'rtr',
                      'cn': '18',
                      'scryfall_id': restInPeace['id'],
                    },
                  },
                },
              },
            },
          }),
          200,
        );
      });

      final payload = await DeckUrlImporter.fetchDeckFromUrl(
        'https://moxfield.com/decks/abc123',
        client: client,
      );
      expect(payload.name, 'Atraxa Superfriends');
      expect(payload.format, DeckFormat.commander);
      expect(payload.description, 'Proliferate control');
      expect(payload.tags, ['Planeswalkers', 'Ramp']);
      expect(payload.customCategories, ['Mana Rocks']);
      expect(payload.entries, hasLength(3));
      expect(payload.entries[0].zone, DeckZone.commander);
      expect(payload.entries[1].categories, ['Mana Rocks', 'Ramp']);
      expect(payload.entries[2].zone, DeckZone.sideboard);
    });

    test('extrai nome, deckFormat numérico e categorias do Archidekt', () async {
      final client = MockClient((request) async {
        expect(
          request.url.toString(),
          'https://archidekt.com/api/decks/98765/',
        );
        return http.Response(
          jsonEncode({
            'name': 'Boros Burn',
            'deckFormat': 2,
            'description': '<p>Fast red burn</p>',
            'categories': [
              {'name': 'Queima', 'includedInDeck': true, 'isPremier': false},
              {'name': 'Sideboard', 'includedInDeck': false, 'isPremier': false},
            ],
            'cards': [
              {
                'quantity': 4,
                'categories': ['Queima'],
                'card': {
                  'uid': bolt['id'],
                  'collectorNumber': '149',
                  'edition': {'editioncode': 'm11'},
                  'oracleCard': {'name': 'Lightning Bolt'},
                },
              },
              {
                'quantity': 2,
                'categories': ['Sideboard'],
                'card': {
                  'uid': restInPeace['id'],
                  'collectorNumber': '18',
                  'edition': {'editioncode': 'rtr'},
                  'oracleCard': {'name': 'Rest in Peace'},
                },
              },
            ],
          }),
          200,
        );
      });

      final payload = await DeckUrlImporter.fetchDeckFromUrl(
        'https://archidekt.com/decks/98765/boros_burn',
        client: client,
      );
      expect(payload.name, 'Boros Burn');
      expect(payload.format, DeckFormat.modern);
      expect(payload.description, 'Fast red burn');
      expect(payload.customCategories, ['Queima']);
      expect(payload.entries, hasLength(2));
      expect(payload.entries[0].quantity, 4);
      expect(payload.entries[0].categories, ['Queima']);
      expect(payload.entries[1].zone, DeckZone.sideboard);
      expect(payload.entries[1].categories, isEmpty);
    });

    test('parseTextInput extrai metadados e preserva comandante como fallback', () {
      const exported = '''
// Lista Rápida (Pauper)
// Tags: Burn, Budget

// Mainboard
4 Lightning Bolt (M11) 149 [Removal]
''';
      final parsed = DeckUrlImporter.parseTextInput(exported);
      expect(parsed.name, 'Lista Rápida');
      expect(parsed.format, DeckFormat.pauper);
      expect(parsed.tags, ['Burn', 'Budget']);
      expect(parsed.entries.single.name, 'Lightning Bolt');
      expect(parsed.entries.single.primaryOrNull, 'Removal');

      const commanderOnly = '''
// Commander
1 Atraxa, Praetors' Voice

// Mainboard
1 Sol Ring
''';
      final fallback = DeckUrlImporter.parseTextInput(commanderOnly);
      expect(fallback.suggestedName, "Atraxa, Praetors' Voice");
      expect(fallback.suggestedFormat, DeckFormat.commander);
    });

    test(
      'Archidekt categories com includedInDeck: false (exceto Commander/Sideboard) vão para Maybeboard',
      () {
        final rawJson = jsonEncode({
          'name': 'Commander Limpo',
          'deckFormat': 3,
          'categories': [
            {'name': 'Commander', 'includedInDeck': true, 'isPremier': true},
            {'name': 'Ramp', 'includedInDeck': true, 'isPremier': false},
            {'name': 'Sideboard', 'includedInDeck': false, 'isPremier': false},
            {'name': 'Upgrades', 'includedInDeck': false, 'isPremier': false},
            {'name': 'Considering', 'includedInDeck': false, 'isPremier': false},
          ],
          'cards': [
            {
              'quantity': 1,
              'categories': ['Commander'],
              'card': {
                'uid': atraxa['id'],
                'collectorNumber': '1',
                'edition': {'editioncode': 'cmm'},
                'oracleCard': {'name': "Atraxa, Praetors' Voice"},
              },
            },
            {
              'quantity': 1,
              'categories': ['Ramp'],
              'card': {
                'uid': solRing['id'],
                'collectorNumber': '410',
                'edition': {'editioncode': 'cmm'},
                'oracleCard': {'name': 'Sol Ring'},
              },
            },
            {
              'quantity': 1,
              'categories': ['Sideboard'],
              'card': {
                'uid': restInPeace['id'],
                'collectorNumber': '18',
                'edition': {'editioncode': 'rtr'},
                'oracleCard': {'name': 'Rest in Peace'},
              },
            },
            {
              'quantity': 1,
              'categories': ['Upgrades'],
              'card': {
                'uid': bolt['id'],
                'collectorNumber': '149',
                'edition': {'editioncode': 'm11'},
                'oracleCard': {'name': 'Lightning Bolt'},
              },
            },
          ],
        });

        final payload = DeckUrlImporter.parseArchidektDeckJson(rawJson);
        expect(payload.entries, hasLength(4));
        final cmdr = payload.entries.firstWhere(
          (e) => e.name == "Atraxa, Praetors' Voice",
        );
        final mainCard = payload.entries.firstWhere((e) => e.name == 'Sol Ring');
        final sideCard = payload.entries.firstWhere(
          (e) => e.name == 'Rest in Peace',
        );
        final excludedCard = payload.entries.firstWhere(
          (e) => e.name == 'Lightning Bolt',
        );

        expect(cmdr.zone, DeckZone.commander);
        expect(mainCard.zone, DeckZone.mainboard);
        expect(sideCard.zone, DeckZone.sideboard);
        expect(excludedCard.zone, DeckZone.maybeboard);
        expect(excludedCard.categories, ['Upgrades']);
      },
    );

    test(
      'Web fallback usa proxy quando requisição direta falha com ClientException (CORS)',
      () async {
        final visited = <Uri>[];
        final client = MockClient((request) async {
          visited.add(request.url);
          if (request.url.host == 'archidekt.com') {
            throw http.ClientException('CORS blocked', request.url);
          }
          expect(request.url.scheme, 'https');
          expect(request.url.host, 'skity-midia.tail04bcb5.ts.net');
          expect(request.url.port, 8443);
          expect(request.url.path, '/proxy/deck');
          expect(
            request.url.queryParameters['url'],
            'https://archidekt.com/api/decks/12345/',
          );
          expect(request.headers.containsKey('User-Agent'), isFalse);
          return http.Response(
            jsonEncode({
              'name': 'Web Proxied Deck',
              'deckFormat': 3,
              'cards': [
                {
                  'quantity': 1,
                  'categories': ['Ramp'],
                  'card': {
                    'uid': solRing['id'],
                    'collectorNumber': '410',
                    'edition': {'editioncode': 'cmm'},
                    'oracleCard': {'name': 'Sol Ring'},
                  },
                },
              ],
            }),
            200,
          );
        });

        final payload = await DeckUrlImporter.resolveInput(
          'https://archidekt.com/decks/12345/web_proxied',
          client: client,
          useWebProxy: true,
        );
        expect(visited, hasLength(2));
        expect(payload.name, 'Web Proxied Deck');
        expect(payload.entries.single.name, 'Sol Ring');
      },
    );

    test(
      'Web fallback usa proxy customizado quando resposta direta é não-200',
      () async {
        final visited = <Uri>[];
        final client = MockClient((request) async {
          visited.add(request.url);
          if (request.url.host == 'api2.moxfield.com') {
            return http.Response('Blocked', 403);
          }
          expect(
            request.url.toString(),
            'http://10.0.0.5:8090/proxy/deck?url=${Uri.encodeComponent('https://api2.moxfield.com/v3/decks/all/xyz')}',
          );
          return http.Response(
            jsonEncode({
              'name': 'Moxfield via Proxy',
              'format': 'modern',
              'boards': {
                'mainboard': {
                  'cards': {
                    'Lightning Bolt': {
                      'quantity': 4,
                      'card': {'name': 'Lightning Bolt', 'set': 'm11', 'cn': '149'},
                    },
                  },
                },
              },
            }),
            200,
          );
        });

        final entries = await DeckUrlImporter.fetchFromUrl(
          'https://moxfield.com/decks/xyz',
          client: client,
          proxyBaseUrl: 'http://10.0.0.5:8090/',
          useWebProxy: true,
        );
        expect(visited, hasLength(2));
        expect(entries.single.name, 'Lightning Bolt');
        expect(entries.single.quantity, 4);
      },
    );

    test(
      'Modo nativo (sem proxy Web) não aciona proxy em ClientException ou 403',
      () async {
        final visited = <Uri>[];
        final client = MockClient((request) async {
          visited.add(request.url);
          throw http.ClientException('Socket error', request.url);
        });

        await expectLater(
          () => DeckUrlImporter.fetchDeckFromUrl(
            'https://archidekt.com/decks/999',
            client: client,
            useWebProxy: false,
          ),
          throwsA(isA<http.ClientException>()),
        );
        expect(visited, hasLength(1));
        expect(visited.single.host, 'archidekt.com');
      },
    );
  });

  group('DeckImportService com Scryfall e LocalCatalog', () {
    test(
      'resolveProxyBaseUrl usa SyncSession.serverUrl quando disponível ou padrão',
      () async {
        final store = await CollectionStore.open(
          databasePath: inMemoryDatabasePath,
        );
        try {
          expect(
            await DeckImportService.resolveProxyBaseUrl(store),
            'https://skity-midia.tail04bcb5.ts.net:8443',
          );

          await store.writeCache(
            'mtg-local:sync_session',
            CacheEntry(
              jsonEncode(
                const SyncSession(
                  serverUrl: 'http://192.168.15.99:8090',
                  username: 'tester',
                  token: 'tok',
                ).toJson(),
              ),
              DateTime.utc(2099),
            ),
          );
          expect(
            await DeckImportService.resolveProxyBaseUrl(store),
            'http://192.168.15.99:8090',
          );
        } finally {
          await store.close();
        }
      },
    );
    test('usa LocalCatalog como fallback offline e faz rollback se 0 cartas resolverem', () async {
      final store = await CollectionStore.open(
        databasePath: inMemoryDatabasePath,
      );
      final failingApi = ScryfallClient(
        cache: store,
        client: MockClient((_) async => http.Response('{}', 503)),
      );
      final localCatalog = LocalCatalog.decode(
        store,
        _encodeCatalogPackage([solRing]),
        trustedCoverage: true,
      );

      try {
        final payload = DeckUrlImporter.parseTextInput('''
// Name: Sol Ring Offline
// Format: Commander
1 Sol Ring
''');
        final result = await DeckImportService.createAndImportDeck(
          store: store,
          api: failingApi,
          payload: payload,
          catalog: localCatalog,
          loadCatalogOnFallback: false,
        );
        expect(result.deck.name, 'Sol Ring Offline');
        expect(result.deck.format, DeckFormat.commander);
        expect(result.importedEntries, 1);

        final cards = await store.deckCards(result.deck.id!);
        expect(cards.single.name, 'Sol Ring');
        expect(cards.single.primaryCategory, 'Ramp');

        // Rollback caso nenhuma carta possa ser resolvida
        final emptyCatalog = LocalCatalog(store);
        final failPayload = DeckUrlImporter.parseTextInput('''
// Name: Inexistente
1 Carta Que Nao Existe
''');
        await expectLater(
          () => DeckImportService.createAndImportDeck(
            store: store,
            api: failingApi,
            payload: failPayload,
            catalog: emptyCatalog,
            loadCatalogOnFallback: false,
          ),
          throwsA(isA<DeckUrlImportException>()),
        );
        final decks = await store.decks();
        expect(decks, hasLength(1));
      } finally {
        failingApi.close();
        await store.close();
      }
    });
  });

  group('Importação direta na criação de deck (UI)', () {
    testWidgets(
      'DecksScreen cria deck direto de URL do Moxfield preenchendo nome, formato, comandante e categorias e abre DeckBuilderScreen',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final store = (await tester.runAsync(
          () => CollectionStore.open(databasePath: inMemoryDatabasePath),
        ))!;
        final api = _buildMockScryfall(store, allCards);
        final deckHttp = MockClient((request) async {
          expect(
            request.url.toString(),
            'https://api2.moxfield.com/v3/decks/all/atraxa-123',
          );
          return http.Response(
            jsonEncode({
              'name': 'Atraxa Superfriends',
              'format': 'commander',
              'hubs': [
                {'name': 'Planeswalkers'},
                {'name': 'Ramp'},
              ],
              'authorTags': {
                'Sol Ring': ['Mana Rocks'],
              },
              'boards': {
                'commanders': {
                  'cards': {
                    "Atraxa, Praetors' Voice": {
                      'quantity': 1,
                      'card': {
                        'name': "Atraxa, Praetors' Voice",
                        'set': 'cmm',
                        'cn': '1',
                        'scryfall_id': atraxa['id'],
                      },
                    },
                  },
                },
                'mainboard': {
                  'cards': {
                    'Sol Ring': {
                      'quantity': 1,
                      'card': {
                        'name': 'Sol Ring',
                        'set': 'cmm',
                        'cn': '410',
                        'scryfall_id': solRing['id'],
                      },
                    },
                  },
                },
                'sideboard': {
                  'cards': {
                    'Rest in Peace': {
                      'quantity': 1,
                      'card': {
                        'name': 'Rest in Peace',
                        'set': 'rtr',
                        'cn': '18',
                        'scryfall_id': restInPeace['id'],
                      },
                    },
                  },
                },
              },
            }),
            200,
          );
        });

        try {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.dark,
              home: DecksScreen(
                store: store,
                api: api,
                httpClient: deckHttp,
              ),
            ),
          );
          await _settleAsync(tester);

          await tester.tap(find.text('Novo deck'));
          await tester.pumpAndSettle();

          expect(find.text('Novo Deck'), findsOneWidget);
          expect(find.text('Criar vazio'), findsOneWidget);
          expect(find.text('Importar por URL / Lista'), findsOneWidget);

          await tester.tap(find.text('Importar por URL / Lista'));
          await tester.pumpAndSettle();

          // Cola URL e deixa nome e formato em branco/automático
          await tester.enterText(
            find.widgetWithText(TextField, 'URL ou lista de cartas'),
            'https://moxfield.com/decks/atraxa-123',
          );
          await tester.pump();

          await tester.tap(find.text('Importar e criar'));
          await _settleAsync(tester);

          // Navegou direto para DeckBuilderScreen com o deck importado pronto
          expect(find.byType(DeckBuilderScreen), findsOneWidget);
          expect(find.text('Atraxa Superfriends'), findsOneWidget);
          expect(find.textContaining('Commander / EDH · 2/100'), findsOneWidget);
          expect(find.text("Atraxa, Praetors' Voice"), findsOneWidget);
          expect(find.text('Sol Ring'), findsOneWidget);
          expect(find.text('Mana Rocks'), findsOneWidget);

          final savedDecks = (await tester.runAsync(store.decks))!;
          expect(savedDecks, hasLength(1));
          expect(savedDecks.single.name, 'Atraxa Superfriends');
          expect(savedDecks.single.format, DeckFormat.commander);
          expect(savedDecks.single.tags, ['Planeswalkers', 'Ramp']);
          expect(savedDecks.single.customCategories, ['Mana Rocks']);

          final savedCards = (await tester.runAsync(
            () => store.deckCards(savedDecks.single.id!),
          ))!;
          expect(savedCards, hasLength(3));
          final cmdr = savedCards.firstWhere(
            (c) => c.name == "Atraxa, Praetors' Voice",
          );
          expect(cmdr.zone, DeckZone.commander);
          expect(cmdr.primaryCategory, 'Commander');
          final sb = savedCards.firstWhere((c) => c.name == 'Rest in Peace');
          expect(sb.zone, DeckZone.sideboard);
        } finally {
          deckHttp.close();
          api.close();
          await tester.runAsync(store.close);
        }
      },
    );

    testWidgets(
      'DecksScreen carrega prévia do Archidekt, permite sobrescrever nome/formato e abre DeckBuilderScreen',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final store = (await tester.runAsync(
          () => CollectionStore.open(databasePath: inMemoryDatabasePath),
        ))!;
        final api = _buildMockScryfall(store, allCards);
        final deckHttp = MockClient((request) async {
          return http.Response(
            jsonEncode({
              'name': 'Boros Burn',
              'deckFormat': 2,
              'cards': [
                {
                  'quantity': 4,
                  'categories': ['Removal'],
                  'card': {
                    'uid': bolt['id'],
                    'collectorNumber': '149',
                    'edition': {'editioncode': 'm11'},
                    'oracleCard': {'name': 'Lightning Bolt'},
                  },
                },
              ],
            }),
            200,
          );
        });

        try {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.dark,
              home: DecksScreen(
                store: store,
                api: api,
                httpClient: deckHttp,
              ),
            ),
          );
          await _settleAsync(tester);

          await tester.tap(find.text('Novo deck'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Importar por URL / Lista'));
          await tester.pumpAndSettle();

          await tester.enterText(
            find.widgetWithText(TextField, 'URL ou lista de cartas'),
            'https://archidekt.com/decks/55555/boros_burn',
          );
          await tester.tap(find.text('Carregar prévia'));
          await _settleAsync(tester);

          // Pré-preencheu nome e formato detectados
          final nameField = tester.widget<TextField>(
            find.widgetWithText(TextField, 'Nome do deck'),
          );
          expect(nameField.controller?.text, 'Boros Burn');
          expect(find.text('Archidekt · Modern · 4 cartas'), findsOneWidget);

          // Sobrescreve nome e formato
          await tester.enterText(
            find.widgetWithText(TextField, 'Nome do deck'),
            'Burn Customizado',
          );
          await tester.tap(find.text('Modern').last);
          await tester.pumpAndSettle();
          await tester.tap(find.text('Legacy').last);
          await tester.pumpAndSettle();

          await tester.tap(find.text('Importar e criar'));
          await _settleAsync(tester);

          expect(find.byType(DeckBuilderScreen), findsOneWidget);
          expect(find.text('Burn Customizado'), findsOneWidget);
          expect(find.textContaining('Legacy · 4/60'), findsOneWidget);
          expect(find.text('Lightning Bolt'), findsOneWidget);
        } finally {
          deckHttp.close();
          api.close();
          await tester.runAsync(store.close);
        }
      },
    );

    testWidgets(
      'chooseOrCreateDeck importa deck via lista em texto e retorna deck populado',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final store = (await tester.runAsync(
          () => CollectionStore.open(databasePath: inMemoryDatabasePath),
        ))!;
        final api = _buildMockScryfall(store, allCards);
        Deck? chosen;

        try {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.dark,
              home: Builder(
                builder: (context) => Scaffold(
                  body: Center(
                    child: FilledButton(
                      onPressed: () async {
                        chosen = await chooseOrCreateDeck(
                          context,
                          store,
                          api: api,
                        );
                      },
                      child: const Text('Escolher Deck'),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.text('Escolher Deck'));
          await _settleAsync(tester);

          await tester.tap(find.text('Criar novo deck'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Importar por URL / Lista'));
          await tester.pumpAndSettle();

          await tester.enterText(
            find.widgetWithText(TextField, 'URL ou lista de cartas'),
            '// Name: Pauper Burn\n// Format: Pauper\n4 Lightning Bolt',
          );
          await tester.pumpAndSettle();

          final nameField = tester.widget<TextField>(
            find.widgetWithText(TextField, 'Nome do deck'),
          );
          expect(nameField.controller?.text, 'Pauper Burn');
          expect(find.text('Lista · Pauper · 4 cartas'), findsOneWidget);

          await tester.tap(find.text('Importar e criar'));
          await _settleAsync(tester);

          expect(chosen, isNotNull);
          expect(chosen!.name, 'Pauper Burn');
          expect(chosen!.format, DeckFormat.pauper);

          final cards = (await tester.runAsync(
            () => store.deckCards(chosen!.id!),
          ))!;
          expect(cards.single.name, 'Lightning Bolt');
          expect(cards.single.quantity, 4);
        } finally {
          api.close();
          await tester.runAsync(store.close);
        }
      },
    );

    testWidgets(
      'DecksScreen exibe loading durante importação e trata falha de URL sem criar deck vazio',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final store = (await tester.runAsync(
          () => CollectionStore.open(databasePath: inMemoryDatabasePath),
        ))!;
        final api = _buildMockScryfall(store, allCards);
        final responseGate = Completer<http.Response>();
        final deckHttp = MockClient((_) => responseGate.future);

        try {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.dark,
              home: DecksScreen(
                store: store,
                api: api,
                httpClient: deckHttp,
              ),
            ),
          );
          await _settleAsync(tester);

          await tester.tap(find.text('Novo deck'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Importar por URL / Lista'));
          await tester.pumpAndSettle();

          await tester.enterText(
            find.widgetWithText(TextField, 'URL ou lista de cartas'),
            'https://moxfield.com/decks/blocked-deck',
          );
          await tester.tap(find.text('Importar e criar'));
          await tester.pump();

          // Indicador de carregamento visível enquanto busca o link
          expect(find.byType(LinearProgressIndicator), findsOneWidget);
          expect(find.text('Buscando lista do link...'), findsOneWidget);

          // Libera resposta 403 do Moxfield
          responseGate.complete(http.Response('{}', 403));
          await _settleAsync(tester);

          // Permanece no diálogo exibindo erro e sem criar deck vazio
          expect(find.text('Novo Deck'), findsOneWidget);
          expect(
            find.textContaining('Moxfield bloqueou a requisição direta'),
            findsOneWidget,
          );
          expect((await tester.runAsync(store.decks))!, isEmpty);
        } finally {
          deckHttp.close();
          api.close();
          await tester.runAsync(store.close);
        }
      },
    );
  });
}

extension on ParsedDeckEntry {
  String? get primaryOrNull =>
      categories.isNotEmpty ? categories.first : category;
}
