import 'dart:convert';

import 'package:http/http.dart' as http;

import 'deck.dart';
import 'deck_categorizer.dart';

class DeckUrlImportException implements Exception {
  const DeckUrlImportException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Importa listas diretamente de URLs públicas (Archidekt API).
abstract final class DeckUrlImporter {
  static final _archidektId = RegExp(r'archidekt\.com/decks/(\d+)');

  static Future<List<ParsedDeckEntry>> fetchFromUrl(
    String rawUrl, {
    http.Client? client,
  }) async {
    final trimmed = rawUrl.trim();
    final archidektMatch = _archidektId.firstMatch(trimmed);
    if (archidektMatch != null) {
      final deckId = archidektMatch.group(1)!;
      final httpClient = client ?? http.Client();
      try {
        final response = await httpClient
            .get(Uri.parse('https://archidekt.com/api/decks/$deckId/'))
            .timeout(const Duration(seconds: 15));
        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw DeckUrlImportException(
            'Não foi possível carregar o deck do Archidekt (${response.statusCode}).',
          );
        }
        return parseArchidektJson(response.body);
      } finally {
        if (client == null) httpClient.close();
      }
    }

    if (trimmed.contains('moxfield.com') || trimmed.contains('ligamagic.com')) {
      throw const DeckUrlImportException(
        'Moxfield e LigaMagic bloqueiam leitura direta por URL. Exporte como texto/CSV nesses sites e cole em "Importar lista (Texto ou CSV)".',
      );
    }

    throw const DeckUrlImportException(
      'Link não reconhecido. Cole um link do Archidekt (archidekt.com/decks/ID).',
    );
  }

  static List<ParsedDeckEntry> parseArchidektJson(String rawJson) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) return const [];
    final cards = decoded['cards'] as List? ?? const [];
    final entries = <ParsedDeckEntry>[];

    for (final item in cards) {
      if (item is! Map) continue;
      final qty = (item['quantity'] as num?)?.toInt() ?? 1;
      final categories = (item['categories'] as List? ?? const [])
          .whereType<String>()
          .toList();
      final cardMap = item['card'] as Map?;
      if (cardMap == null) continue;
      final oracleCard = cardMap['oracleCard'] as Map?;
      final name = (oracleCard?['name'] ?? cardMap['name']) as String? ?? '';
      if (name.trim().isEmpty) continue;
      final edition = cardMap['edition'] as Map?;
      final setCode = (edition?['editioncode'] as String?)?.toLowerCase();
      final collectorNumber = cardMap['collectorNumber'] as String?;
      final scryfallId = (cardMap['uid'] as String?)?.toLowerCase();

      final lowerCats = categories.map((c) => c.toLowerCase()).toSet();
      final zone = lowerCats.contains('commander')
          ? DeckZone.commander
          : lowerCats.contains('sideboard')
          ? DeckZone.sideboard
          : lowerCats.contains('maybeboard')
          ? DeckZone.maybeboard
          : DeckZone.mainboard;

      entries.add(
        ParsedDeckEntry(
          quantity: qty < 1 ? 1 : qty,
          name: name.trim(),
          setCode: setCode,
          collectorNumber: collectorNumber,
          scryfallId: scryfallId,
          zone: zone,
          category: categories.isEmpty ? null : categories.first,
          categories: categories,
        ),
      );
    }
    return entries;
  }
}
