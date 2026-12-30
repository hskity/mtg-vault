import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:http/http.dart' as http;

import 'deck.dart';
import 'deck_categorizer.dart';

class DeckUrlImportException implements Exception {
  const DeckUrlImportException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Resultado estruturado da importação de um deck (metadados + cartas).
class ImportedDeckPayload {
  const ImportedDeckPayload({
    this.name,
    this.format,
    this.description = '',
    this.tags = const [],
    this.customCategories = const [],
    required this.entries,
    this.source,
  });

  final String? name;
  final DeckFormat? format;
  final String description;
  final List<String> tags;
  final List<String> customCategories;
  final List<ParsedDeckEntry> entries;
  final String? source;

  /// Nome sugerido: usa o nome explícito ou deriva dos comandantes quando ausente.
  String? get suggestedName {
    final clean = name?.trim();
    if (clean != null && clean.isNotEmpty) {
      return clean.length > 80 ? clean.substring(0, 80).trim() : clean;
    }
    final commanders = entries
        .where((e) => e.zone == DeckZone.commander)
        .map((e) => e.name.trim())
        .where((n) => n.isNotEmpty)
        .toList();
    if (commanders.isNotEmpty) {
      final joined = commanders.join(' & ');
      return joined.length > 80 ? joined.substring(0, 80).trim() : joined;
    }
    return null;
  }

  /// Formato sugerido: explícito nos metadados ou inferido pela presença de comandante.
  DeckFormat? get suggestedFormat {
    if (format != null) return format;
    if (entries.any((e) => e.zone == DeckZone.commander)) {
      return DeckFormat.commander;
    }
    return null;
  }
}

/// Importa listas e metadados diretamente de URLs públicas (Archidekt, Moxfield,
/// MTGGoldfish, TappedOut, Deckstats, LigaMagic ou links .txt/.csv) e texto/CSV.
abstract final class DeckUrlImporter {
  static final _archidektId = RegExp(
    r'archidekt\.com/decks/(\d+)(?:/([A-Za-z0-9_-]+))?',
  );
  static final _moxfieldId = RegExp(r'moxfield\.com/decks/([A-Za-z0-9_-]+)');
  static final _goldfishId = RegExp(r'mtggoldfish\.com/deck/(\d+)');
  static final _tappedoutSlug = RegExp(
    r'tappedout\.net/mtg-decks/([A-Za-z0-9_-]+)',
  );
  static final _deckstatsIds = RegExp(
    r'deckstats\.net/decks/(\d+)/(\d+)(?:-([A-Za-z0-9_-]+))?',
  );

  static const defaultWebProxyBaseUrl =
      'https://skity-midia.tail04bcb5.ts.net:8443';

  static const _headers = <String, String>{
    'Accept': 'application/json, text/plain, */*',
    'User-Agent': 'MTGVault/1.0 (Flutter)',
  };

  static const _zoneOnlyCategories = {
    'commander',
    'comandante',
    'mainboard',
    'deck',
    'deck principal',
    'sideboard',
    'maybeboard',
    'considering',
    'considerando',
  };

  static bool _isExplicitTrue(Object? value) =>
      value == true ||
      value == 1 ||
      (value is String && value.trim().toLowerCase() == 'true');

  static bool _isExplicitFalse(Object? value) =>
      value == false ||
      value == 0 ||
      (value is String && value.trim().toLowerCase() == 'false');

  /// Indica se a entrada parece uma URL (com ou sem esquema) de deck suportado.
  static bool looksLikeUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed.contains('\n')) return false;
    final lower = trimmed.toLowerCase();
    if (lower.startsWith('http://') || lower.startsWith('https://')) {
      return true;
    }
    return _archidektId.hasMatch(trimmed) ||
        _moxfieldId.hasMatch(trimmed) ||
        _goldfishId.hasMatch(trimmed) ||
        _tappedoutSlug.hasMatch(trimmed) ||
        _deckstatsIds.hasMatch(trimmed) ||
        lower.contains('ligamagic.com');
  }

  /// Resolve tanto URL pública quanto decklist em texto/CSV para um [ImportedDeckPayload].
  static Future<ImportedDeckPayload> resolveInput(
    String rawInput, {
    http.Client? client,
    String? proxyBaseUrl,
    String? authToken,
    @visibleForTesting bool? useWebProxy,
  }) async {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      throw const DeckUrlImportException('Cole um link ou lista de cartas.');
    }
    if (looksLikeUrl(trimmed)) {
      return fetchDeckFromUrl(
        trimmed,
        client: client,
        proxyBaseUrl: proxyBaseUrl,
        authToken: authToken,
        useWebProxy: useWebProxy,
      );
    }
    final payload = parseTextInput(trimmed, source: 'Lista');
    if (payload.entries.isEmpty) {
      throw const DeckUrlImportException(
        'Nenhuma carta válida encontrada no texto.',
      );
    }
    return payload;
  }

  static Future<List<ParsedDeckEntry>> fetchFromUrl(
    String rawUrl, {
    http.Client? client,
    String? proxyBaseUrl,
    String? authToken,
    @visibleForTesting bool? useWebProxy,
  }) async => (await fetchDeckFromUrl(
    rawUrl,
    client: client,
    proxyBaseUrl: proxyBaseUrl,
    authToken: authToken,
    useWebProxy: useWebProxy,
  )).entries;

  /// Busca deck completo (nome, formato, descrição, tags, categorias e cartas) de uma URL.
  static Future<ImportedDeckPayload> fetchDeckFromUrl(
    String rawUrl, {
    http.Client? client,
    String? proxyBaseUrl,
    String? authToken,
    @visibleForTesting bool? useWebProxy,
  }) async {
    final trimmed = rawUrl.trim();
    final httpClient = client ?? http.Client();
    try {
      // 1. Archidekt
      final archidektMatch = _archidektId.firstMatch(trimmed);
      if (archidektMatch != null) {
        final deckId = archidektMatch.group(1)!;
        final slugName = _slugToTitle(archidektMatch.group(2));
        final response = await _getWithWebFallback(
          httpClient,
          Uri.parse('https://archidekt.com/api/decks/$deckId/'),
          proxyBaseUrl: proxyBaseUrl,
          authToken: authToken,
          useWebProxy: useWebProxy,
        );
        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw DeckUrlImportException(
            'Não foi possível carregar o deck do Archidekt (${response.statusCode}).',
          );
        }
        return parseArchidektDeckJson(response.body, fallbackName: slugName);
      }

      // 2. Moxfield
      final moxfieldMatch = _moxfieldId.firstMatch(trimmed);
      if (moxfieldMatch != null) {
        final deckId = moxfieldMatch.group(1)!;
        final response = await _getWithWebFallback(
          httpClient,
          Uri.parse('https://api2.moxfield.com/v3/decks/all/$deckId'),
          proxyBaseUrl: proxyBaseUrl,
          useWebProxy: useWebProxy,
        );
        if (response.statusCode == 403 || response.statusCode == 429) {
          throw const DeckUrlImportException(
            'O Moxfield bloqueou a requisição direta no momento (403/429). Exporte como texto no Moxfield e cole na lista.',
          );
        }
        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw DeckUrlImportException(
            'Não foi possível carregar o deck do Moxfield (${response.statusCode}).',
          );
        }
        return parseMoxfieldDeckJson(response.body);
      }

      // 3. MTGGoldfish
      final goldfishMatch = _goldfishId.firstMatch(trimmed);
      if (goldfishMatch != null) {
        final deckId = goldfishMatch.group(1)!;
        final response = await _getWithWebFallback(
          httpClient,
          Uri.parse('https://www.mtggoldfish.com/deck/download/$deckId'),
          proxyBaseUrl: proxyBaseUrl,
          useWebProxy: useWebProxy,
        );
        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw DeckUrlImportException(
            'Não foi possível baixar o deck do MTGGoldfish (${response.statusCode}).',
          );
        }
        final payload = parseTextInput(
          response.body,
          source: 'MTGGoldfish',
        );
        if (payload.entries.isEmpty) {
          throw const DeckUrlImportException(
            'MTGGoldfish retornou uma lista vazia.',
          );
        }
        return payload;
      }

      // 4. TappedOut
      final tappedMatch = _tappedoutSlug.firstMatch(trimmed);
      if (tappedMatch != null) {
        final slug = tappedMatch.group(1)!;
        final response = await _getWithWebFallback(
          httpClient,
          Uri.parse('https://tappedout.net/mtg-decks/$slug/?fmt=txt'),
          proxyBaseUrl: proxyBaseUrl,
          useWebProxy: useWebProxy,
        );
        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw DeckUrlImportException(
            'Não foi possível baixar o deck do TappedOut (${response.statusCode}).',
          );
        }
        final payload = parseTextInput(
          response.body,
          source: 'TappedOut',
          fallbackName: _slugToTitle(slug),
        );
        if (payload.entries.isEmpty) {
          throw const DeckUrlImportException(
            'TappedOut retornou uma lista vazia ou privada.',
          );
        }
        return payload;
      }

      // 5. Deckstats
      final deckstatsMatch = _deckstatsIds.firstMatch(trimmed);
      if (deckstatsMatch != null) {
        final userId = deckstatsMatch.group(1)!;
        final deckId = deckstatsMatch.group(2)!;
        final slugName = _slugToTitle(deckstatsMatch.group(3));
        final response = await _getWithWebFallback(
          httpClient,
          Uri.parse(
            'https://deckstats.net/decks/$userId/$deckId/?export_txt=1',
          ),
          proxyBaseUrl: proxyBaseUrl,
          useWebProxy: useWebProxy,
        );
        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw DeckUrlImportException(
            'Não foi possível baixar o deck do Deckstats (${response.statusCode}).',
          );
        }
        final payload = parseTextInput(
          response.body,
          source: 'Deckstats',
          fallbackName: slugName,
        );
        if (payload.entries.isEmpty) {
          throw const DeckUrlImportException(
            'Deckstats retornou uma lista vazia.',
          );
        }
        return payload;
      }

      // 6. LigaMagic (tenta extrair lista do HTML público)
      if (trimmed.toLowerCase().contains('ligamagic.com')) {
        final normalizedUrl =
            trimmed.startsWith('http://') || trimmed.startsWith('https://')
            ? trimmed
            : 'https://$trimmed';
        final uri = Uri.tryParse(normalizedUrl);
        if (uri == null) {
          throw const DeckUrlImportException('URL da LigaMagic inválida.');
        }
        final response = await _getWithWebFallback(
          httpClient,
          uri,
          proxyBaseUrl: proxyBaseUrl,
          useWebProxy: useWebProxy,
        );
        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw const DeckUrlImportException(
            'A LigaMagic bloqueou a leitura direta por URL. Exporte a lista como texto na LigaMagic e cole na lista.',
          );
        }
        final extracted = parseLigaMagicDeckHtml(response.body);
        if (extracted.entries.isEmpty) {
          throw const DeckUrlImportException(
            'Não foi possível extrair as cartas desse link da LigaMagic. Exporte como texto e cole na lista.',
          );
        }
        return extracted;
      }

      // 7. Link direto para arquivo texto / CSV / raw
      final uri = Uri.tryParse(trimmed);
      if (uri != null &&
          (uri.scheme == 'http' || uri.scheme == 'https') &&
          (trimmed.endsWith('.txt') ||
              trimmed.endsWith('.csv') ||
              trimmed.contains('raw'))) {
        final response = await _getWithWebFallback(
          httpClient,
          uri,
          proxyBaseUrl: proxyBaseUrl,
          useWebProxy: useWebProxy,
        );
        if (response.statusCode >= 200 && response.statusCode < 300) {
          final lastSeg = uri.pathSegments.isNotEmpty
              ? uri.pathSegments.last.replaceAll(RegExp(r'\.(txt|csv)$'), '')
              : null;
          final payload = parseTextInput(
            response.body,
            source: 'URL',
            fallbackName: _slugToTitle(lastSeg),
          );
          if (payload.entries.isNotEmpty) return payload;
        }
      }

      throw const DeckUrlImportException(
        'Link não reconhecido. Suportados: Archidekt, Moxfield, MTGGoldfish, TappedOut, Deckstats, LigaMagic ou links .txt/.csv.',
      );
    } finally {
      if (client == null) httpClient.close();
    }
  }

  static String? _normalizeProxyBaseUrl(String? raw) {
    final trimmed = (raw ?? '').trim().replaceAll(RegExp(r'/+$'), '');
    if (trimmed.isEmpty) return null;
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      return 'http://$trimmed';
    }
    return trimmed;
  }

  static Uri _buildProxyUri(Uri targetUri, {String? proxyBaseUrl}) {
    final base = _normalizeProxyBaseUrl(proxyBaseUrl) ?? defaultWebProxyBaseUrl;
    return Uri.parse(
      '$base/proxy/deck?url=${Uri.encodeComponent(targetUri.toString())}',
    );
  }

  static Future<http.Response> _getWithWebFallback(
    http.Client httpClient,
    Uri targetUri, {
    String? proxyBaseUrl,
    String? authToken,
    bool? useWebProxy,
  }) async {
    final enableProxy = useWebProxy ?? kIsWeb;
    if (!enableProxy) {
      return httpClient
          .get(targetUri, headers: _headers)
          .timeout(const Duration(seconds: 15));
    }

    final proxyUri = _buildProxyUri(targetUri, proxyBaseUrl: proxyBaseUrl);
    final cleanToken = authToken?.trim() ?? '';
    final proxyHeaders = cleanToken.isEmpty
        ? null
        : <String, String>{'Authorization': 'Bearer $cleanToken'};
    try {
      final response = await httpClient
          .get(targetUri, headers: _headers)
          .timeout(const Duration(seconds: 15));
      if (response.statusCode == 200) {
        return response;
      }
      try {
        return await httpClient
            .get(proxyUri, headers: proxyHeaders)
            .timeout(const Duration(seconds: 15));
      } catch (_) {
        return response;
      }
    } on http.ClientException {
      try {
        return await httpClient
            .get(proxyUri, headers: proxyHeaders)
            .timeout(const Duration(seconds: 15));
      } catch (proxyError) {
        throw DeckUrlImportException(
          'Não foi possível carregar a lista pelo navegador nem pelo proxy ($proxyError).',
        );
      }
    }
  }

  static List<ParsedDeckEntry> parseArchidektJson(String rawJson) =>
      parseArchidektDeckJson(rawJson).entries;

  /// Interpreta o JSON da API do Archidekt preservando nome, formato, tags e categorias.
  static ImportedDeckPayload parseArchidektDeckJson(
    String rawJson, {
    String? fallbackName,
  }) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) {
      return const ImportedDeckPayload(entries: [], source: 'Archidekt');
    }

    final rawName = (decoded['name'] as String?)?.trim();
    final name = (rawName != null && rawName.isNotEmpty)
        ? rawName
        : fallbackName;
    final description = _cleanDescription(decoded['description'] as String?);
    var format = _parseArchidektFormat(
      decoded['deckFormat'] ?? decoded['format'],
    );
    final deckTags = _extractTagsList(decoded['tags']);

    final premierLower = <String>{'commander', 'comandante'};
    final excludedLower = <String>{
      'maybeboard',
      'considering',
      'considerando',
    };
    final declaredCategories = <String>[];
    final topCategories = decoded['categories'];
    final topCategoryEntries = topCategories is List
        ? topCategories
        : (topCategories is Map ? topCategories.values : const []);
    for (final item in topCategoryEntries) {
      if (item is Map) {
        final catName = (item['name'] as String? ?? '').trim();
        if (catName.isEmpty) continue;
        final lower = catName.toLowerCase();
        final isExplicitCommanderName =
            lower == 'commander' || lower == 'comandante';
        if (isExplicitCommanderName ||
            (_isExplicitTrue(item['isPremier']) &&
                !_isExplicitFalse(item['includedInDeck']))) {
          premierLower.add(lower);
        } else if (_isExplicitFalse(item['includedInDeck']) &&
            lower != 'sideboard') {
          excludedLower.add(lower);
        }
        declaredCategories.add(catName);
      } else if (item is String && item.trim().isNotEmpty) {
        declaredCategories.add(item.trim());
      }
    }

    final cards = decoded['cards'] as List? ?? const [];
    final entries = <ParsedDeckEntry>[];

    for (final item in cards) {
      if (item is! Map) continue;
      final qty = (item['quantity'] as num?)?.toInt() ?? 1;
      final rawCategories = <String>[];
      var cardItemHasExcludedCat = _isExplicitFalse(item['includedInDeck']);
      for (final rawCat in (item['categories'] as List? ?? const [])) {
        if (rawCat is String) {
          final trimmed = rawCat.trim();
          if (trimmed.isNotEmpty) rawCategories.add(trimmed);
        } else if (rawCat is Map) {
          final catName = (rawCat['name'] as String? ?? '').trim();
          if (catName.isEmpty) continue;
          rawCategories.add(catName);
          final lower = catName.toLowerCase();
          final isExplicitCommanderName =
              lower == 'commander' || lower == 'comandante';
          if (isExplicitCommanderName ||
              (_isExplicitTrue(rawCat['isPremier']) &&
                  !_isExplicitFalse(rawCat['includedInDeck']))) {
            premierLower.add(lower);
          } else if (_isExplicitFalse(rawCat['includedInDeck']) &&
              lower != 'sideboard') {
            excludedLower.add(lower);
            cardItemHasExcludedCat = true;
          }
        }
      }
      final cardMap = item['card'] as Map?;
      if (cardMap == null) continue;
      final oracleCard = cardMap['oracleCard'] as Map?;
      final cardName =
          (oracleCard?['name'] ?? cardMap['name'] ?? cardMap['displayName'])
              as String? ??
          '';
      if (cardName.trim().isEmpty) continue;
      final edition = cardMap['edition'] as Map?;
      final setCode = (edition?['editioncode'] as String?)?.toLowerCase();
      final collectorNumber = cardMap['collectorNumber']?.toString();
      final scryfallId = (cardMap['uid'] as String?)?.toLowerCase();

      final lowerCats = rawCategories.map((c) => c.toLowerCase()).toSet();
      final zone = lowerCats.any(premierLower.contains)
          ? DeckZone.commander
          : lowerCats.contains('sideboard')
          ? DeckZone.sideboard
          : (cardItemHasExcludedCat || lowerCats.any(excludedLower.contains))
          ? DeckZone.maybeboard
          : DeckZone.mainboard;

      final cleanCats = rawCategories
          .where((c) {
            final lower = c.toLowerCase();
            return lower != 'sideboard' &&
                lower != 'maybeboard' &&
                lower != 'considering' &&
                lower != 'considerando';
          })
          .toList(growable: false);

      entries.add(
        ParsedDeckEntry(
          quantity: qty < 1 ? 1 : qty,
          name: cardName.trim(),
          setCode: setCode,
          collectorNumber: collectorNumber,
          scryfallId: scryfallId,
          zone: zone,
          category: cleanCats.isEmpty ? null : cleanCats.first,
          categories: cleanCats,
        ),
      );
    }

    if (format == null && entries.any((e) => e.zone == DeckZone.commander)) {
      format = DeckFormat.commander;
    }

    return ImportedDeckPayload(
      name: name,
      format: format,
      description: description,
      tags: deckTags,
      customCategories: _extractCustomCategories(entries, declaredCategories),
      entries: entries,
      source: 'Archidekt',
    );
  }

  static List<ParsedDeckEntry> parseMoxfieldJson(String rawJson) =>
      parseMoxfieldDeckJson(rawJson).entries;

  /// Interpreta o JSON da API v3 do Moxfield preservando nome, formato, hubs e authorTags.
  static ImportedDeckPayload parseMoxfieldDeckJson(
    String rawJson, {
    String? fallbackName,
  }) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) {
      return const ImportedDeckPayload(entries: [], source: 'Moxfield');
    }
    final boards = decoded['boards'] as Map?;
    if (boards == null) {
      return const ImportedDeckPayload(entries: [], source: 'Moxfield');
    }

    final rawName = (decoded['name'] as String?)?.trim();
    final name = (rawName != null && rawName.isNotEmpty)
        ? rawName
        : fallbackName;
    final description = _cleanDescription(decoded['description'] as String?);
    var format = DeckFormat.tryParse(decoded['format'] as String?);
    final deckTags = _extractTagsList(decoded['hubs']);

    const boardMapping = <String, DeckZone>{
      'commanders': DeckZone.commander,
      'companions': DeckZone.commander,
      'mainboard': DeckZone.mainboard,
      'sideboard': DeckZone.sideboard,
      'maybeboard': DeckZone.maybeboard,
      'considering': DeckZone.maybeboard,
    };

    // Coleta os nomes das cartas presentes para interpretar authorTags nos dois formatos possíveis.
    final cardNamesLower = <String>{};
    for (final boardName in boardMapping.keys) {
      final board = boards[boardName] as Map?;
      final cards = board?['cards'] as Map?;
      if (cards == null) continue;
      for (final item in cards.values) {
        if (item is! Map) continue;
        final cardMap = item['card'] as Map?;
        final cardName = (cardMap?['name'] as String? ?? '').trim();
        if (cardName.isNotEmpty) cardNamesLower.add(cardName.toLowerCase());
      }
    }

    final tagsByCardLower = <String, List<String>>{};
    final authorTags = decoded['authorTags'];
    if (authorTags is Map) {
      for (final entry in authorTags.entries) {
        final key = entry.key.toString().trim();
        if (key.isEmpty || entry.value is! List) continue;
        final values = (entry.value as List)
            .whereType<String>()
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList();
        if (values.isEmpty) continue;
        final keyLower = key.toLowerCase();
        if (cardNamesLower.contains(keyLower)) {
          (tagsByCardLower[keyLower] ??= []).addAll(values);
        } else if (values.any((v) => cardNamesLower.contains(v.toLowerCase()))) {
          for (final cardName in values) {
            (tagsByCardLower[cardName.toLowerCase()] ??= []).add(key);
          }
        }
      }
    }

    final entries = <ParsedDeckEntry>[];
    for (final entry in boardMapping.entries) {
      final board = boards[entry.key] as Map?;
      final cards = board?['cards'] as Map?;
      if (cards == null) continue;
      for (final item in cards.values) {
        if (item is! Map) continue;
        final qty = (item['quantity'] as num?)?.toInt() ?? 1;
        final cardMap = item['card'] as Map?;
        if (cardMap == null) continue;
        final cardName = (cardMap['name'] as String? ?? '').trim();
        if (cardName.isEmpty) continue;
        final setCode = (cardMap['set'] as String?)?.toLowerCase();
        final collectorNumber =
            (cardMap['cn'] ?? cardMap['collector_number'])?.toString();
        final scryfallId = (cardMap['scryfall_id'] as String?)?.toLowerCase();

        final itemTags = <String>{
          ...?tagsByCardLower[cardName.toLowerCase()],
          for (final field in const ['tags', 'categories'])
            if (item[field] is List)
              ...(item[field] as List)
                  .whereType<String>()
                  .map((s) => s.trim())
                  .where((s) => s.isNotEmpty),
        }.toList(growable: false);

        entries.add(
          ParsedDeckEntry(
            quantity: qty < 1 ? 1 : qty,
            name: cardName,
            setCode: setCode,
            collectorNumber: collectorNumber,
            scryfallId: scryfallId,
            zone: entry.value,
            category: itemTags.isEmpty ? null : itemTags.first,
            categories: itemTags,
          ),
        );
      }
    }

    if (format == null && entries.any((e) => e.zone == DeckZone.commander)) {
      format = DeckFormat.commander;
    }

    return ImportedDeckPayload(
      name: name,
      format: format,
      description: description,
      tags: deckTags,
      customCategories: _extractCustomCategories(entries),
      entries: entries,
      source: 'Moxfield',
    );
  }

  static List<ParsedDeckEntry> parseLigaMagicHtml(String html) =>
      parseLigaMagicDeckHtml(html).entries;

  /// Extrai cartas e título/formato do HTML público da LigaMagic.
  static ImportedDeckPayload parseLigaMagicDeckHtml(String html) {
    final lines = <String>[];
    final rowRegex = RegExp(
      r'class="pdeck-qty"[^>]*>\s*(\d+)\s*<.*?class="pdeck-name"[^>]*>(.*?)</a>',
      dotAll: true,
      caseSensitive: false,
    );
    for (final m in rowRegex.allMatches(html)) {
      final qty = m.group(1) ?? '1';
      final rawName = (m.group(2) ?? '')
          .replaceAll(RegExp(r'<[^>]+>'), '')
          .trim();
      if (rawName.isNotEmpty) {
        lines.add('$qty $rawName');
      }
    }

    String? deckName;
    final ogTitle = RegExp(
      r'<meta[^>]+property="og:title"[^>]+content="([^"]+)"',
      caseSensitive: false,
    ).firstMatch(html);
    final h1Title = RegExp(
      r'<h1[^>]*>(.*?)</h1>',
      dotAll: true,
      caseSensitive: false,
    ).firstMatch(html);
    final htmlTitle = RegExp(
      r'<title[^>]*>(.*?)</title>',
      dotAll: true,
      caseSensitive: false,
    ).firstMatch(html);
    final rawTitle =
        (ogTitle?.group(1) ?? h1Title?.group(1) ?? htmlTitle?.group(1) ?? '')
            .replaceAll(RegExp(r'<[^>]+>'), '')
            .replaceAll(RegExp(r'\s*[-|]\s*LigaMagic.*$', caseSensitive: false), '')
            .trim();
    if (rawTitle.isNotEmpty) {
      deckName = rawTitle;
    }

    if (lines.isEmpty) {
      return ImportedDeckPayload(
        name: deckName,
        entries: const [],
        source: 'LigaMagic',
      );
    }

    final entries = DeckListCodec.parse(lines.join('\n'));
    return ImportedDeckPayload(
      name: deckName,
      entries: entries,
      customCategories: _extractCustomCategories(entries),
      source: 'LigaMagic',
    );
  }

  /// Analisa texto ou CSV de decklist extraindo também metadados de cabeçalho quando presentes.
  static ImportedDeckPayload parseTextInput(
    String raw, {
    String? source,
    String? fallbackName,
  }) {
    String? name;
    DeckFormat? format;
    String description = '';
    final tags = <String>{};

    for (final rawLine in raw.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      final isComment = line.startsWith('//') || line.startsWith('#');
      final clean = isComment
          ? line.replaceFirst(RegExp(r'^[/#]+\s*'), '').trim()
          : line;
      final lower = clean.toLowerCase();

      if (lower.startsWith('name:') ||
          lower.startsWith('nome:') ||
          lower.startsWith('deck:') ||
          lower.startsWith('deck name:')) {
        final value = clean.substring(clean.indexOf(':') + 1).trim();
        if (value.isNotEmpty && name == null) name = value;
        continue;
      }
      if (lower.startsWith('format:') || lower.startsWith('formato:')) {
        final value = clean.substring(clean.indexOf(':') + 1).trim();
        format ??= DeckFormat.tryParse(value);
        continue;
      }
      if (lower.startsWith('tags:')) {
        final value = clean.substring(clean.indexOf(':') + 1).trim();
        for (final part in value.split(',')) {
          final tag = part.trim();
          if (tag.isNotEmpty) tags.add(tag);
        }
        continue;
      }
      if (lower.startsWith('description:') ||
          lower.startsWith('descrição:') ||
          lower.startsWith('notas:')) {
        final value = clean.substring(clean.indexOf(':') + 1).trim();
        if (value.isNotEmpty && description.isEmpty) description = value;
        continue;
      }

      if (isComment) {
        final titleFormat = RegExp(r'^(.+?)\s*\(([^)]+)\)$').firstMatch(clean);
        if (titleFormat != null) {
          final parsedFormat = DeckFormat.tryParse(titleFormat.group(2));
          if (parsedFormat != null) {
            name ??= titleFormat.group(1)!.trim();
            format ??= parsedFormat;
          }
        }
      }
    }

    final entries = DeckListCodec.parse(raw);
    if (format == null && entries.any((e) => e.zone == DeckZone.commander)) {
      format = DeckFormat.commander;
    }

    return ImportedDeckPayload(
      name: (name != null && name.isNotEmpty) ? name : fallbackName,
      format: format,
      description: description,
      tags: tags.toList(growable: false),
      customCategories: _extractCustomCategories(entries),
      entries: entries,
      source: source,
    );
  }

  static DeckFormat? _parseArchidektFormat(Object? rawFormat) {
    if (rawFormat is int) {
      return switch (rawFormat) {
        1 || 9 || 18 => DeckFormat.standard,
        2 || 24 => DeckFormat.modern,
        3 || 11 || 12 || 14 || 17 || 23 => DeckFormat.commander,
        4 || 22 => DeckFormat.legacy,
        5 => DeckFormat.vintage,
        6 => DeckFormat.pauper,
        7 || 8 || 10 || 21 => DeckFormat.casual,
        13 || 20 || 25 => DeckFormat.brawl,
        15 || 16 || 19 => DeckFormat.pioneer,
        _ => null,
      };
    }
    if (rawFormat is String) {
      return DeckFormat.tryParse(rawFormat);
    }
    if (rawFormat is Map) {
      final name = rawFormat['name'] ?? rawFormat['label'];
      if (name is String) return DeckFormat.tryParse(name);
    }
    return null;
  }

  static List<String> _extractTagsList(Object? raw) {
    if (raw is! List) return const [];
    final suggestedByLower = {
      for (final tag in Deck.suggestedTags) tag.toLowerCase(): tag,
    };
    final result = <String>{};
    for (final item in raw) {
      String? rawTag;
      if (item is String) {
        rawTag = item;
      } else if (item is Map) {
        rawTag = (item['displayName'] ?? item['name']) as String?;
      }
      final trimmed = rawTag?.trim() ?? '';
      if (trimmed.isEmpty) continue;
      result.add(suggestedByLower[trimmed.toLowerCase()] ?? trimmed);
    }
    return result.toList(growable: false);
  }

  static List<String> _extractCustomCategories(
    Iterable<ParsedDeckEntry> entries, [
    Iterable<String> extra = const [],
  ]) {
    final defaultLower = {
      for (final c in DeckCategorizer.defaultCategories) c.toLowerCase(),
    };
    final seenLower = <String>{};
    final custom = <String>[];

    void consider(String raw) {
      final clean = raw.trim();
      if (clean.isEmpty) return;
      final lower = clean.toLowerCase();
      if (defaultLower.contains(lower) || _zoneOnlyCategories.contains(lower)) {
        return;
      }
      if (seenLower.add(lower)) {
        custom.add(clean);
      }
    }

    for (final cat in extra) {
      consider(cat);
    }
    for (final entry in entries) {
      if (entry.category != null) consider(entry.category!);
      for (final cat in entry.categories) {
        consider(cat);
      }
    }
    return custom;
  }

  static String _cleanDescription(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return '';
    // Ignora blobs JSON de editor rico (Slate/Quill) que não são texto legível.
    if (trimmed.startsWith('[{') || trimmed.startsWith('{"ops"')) {
      return '';
    }
    return trimmed
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'</p>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
  }

  static String? _slugToTitle(String? slug) {
    final clean = (slug ?? '').trim();
    if (clean.isEmpty) return null;
    final words = clean
        .split(RegExp(r'[-_]+'))
        .map((w) => w.trim())
        .where((w) => w.isNotEmpty)
        .map((w) => w.length == 1
            ? w.toUpperCase()
            : '${w[0].toUpperCase()}${w.substring(1)}')
        .toList();
    if (words.isEmpty) return null;
    return words.join(' ');
  }
}
