import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint, kIsWeb, visibleForTesting;
import 'package:http/http.dart' as http;

import 'deck_url_importer.dart';

class EdhrecException implements Exception {
  const EdhrecException(
    this.message, {
    this.statusCode,
    this.isEmptyResult = false,
  });

  final String message;
  final int? statusCode;
  final bool isEmptyResult;

  @override
  String toString() => message;
}

enum EdhrecBudgetFilter {
  any('Geral'),
  budget('Econômico'),
  expensive('Caro');

  const EdhrecBudgetFilter(this.label);
  final String label;
}

class EdhrecThemeTag {
  const EdhrecThemeTag({
    required this.slug,
    required this.label,
    required this.count,
  });

  final String slug;
  final String label;
  final int count;
}

class EdhrecCardRecommendation {
  const EdhrecCardRecommendation({
    required this.name,
    required this.sanitizedSlug,
    this.scryfallId,
    this.synergy,
    this.numDecks,
    this.potentialDecks,
    required this.sectionHeader,
    required this.sectionTag,
  });

  static final _uuidRegex = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  final String name;
  final String sanitizedSlug;
  final String? scryfallId;
  final double? synergy;
  final int? numDecks;
  final int? potentialDecks;
  final String sectionHeader;
  final String sectionTag;

  double? get inclusionPercent =>
      numDecks != null && potentialDecks != null && potentialDecks! > 0
      ? numDecks! / potentialDecks!
      : null;

  String? get thumbnailUri {
    final id = scryfallId?.trim().toLowerCase();
    if (id == null || !_uuidRegex.hasMatch(id)) return null;
    return 'https://cards.scryfall.io/small/front/${id[0]}/${id[1]}/$id.jpg';
  }
}

class EdhrecCardSection {
  const EdhrecCardSection({
    required this.header,
    required this.tag,
    required this.cards,
  });

  final String header;
  final String tag;
  final List<EdhrecCardRecommendation> cards;
}

class EdhrecPageResult {
  const EdhrecPageResult({
    required this.header,
    required this.queriedSlug,
    required this.isCardPage,
    required this.themes,
    required this.sections,
  });

  final String header;
  final String queriedSlug;
  final bool isCardPage;
  final List<EdhrecThemeTag> themes;
  final List<EdhrecCardSection> sections;
}

/// Serviço para buscar e interpretar recomendações de cartas no EDHREC.
class EdhrecService {
  const EdhrecService({
    this.client,
    this.proxyBaseUrl,
    this.authToken,
    @visibleForTesting this.useWebProxy,
  });

  final http.Client? client;
  final String? proxyBaseUrl;
  final String? authToken;
  final bool? useWebProxy;

  static const _sectionHeaderPtBr = <String, String>{
    'new cards': 'Cartas Novas',
    'high synergy cards': 'Alta Sinergia',
    'top cards': 'Principais Cartas',
    'game changers': 'Cartas Decisivas',
    'creatures': 'Criaturas',
    'instants': 'Mágicas Instantâneas',
    'sorceries': 'Feitiços',
    'utility artifacts': 'Artefatos Utilitários',
    'mana artifacts': 'Pedras de Mana',
    'artifacts': 'Artefatos',
    'enchantments': 'Encantamentos',
    'planeswalkers': 'Planeswalkers',
    'battles': 'Batalhas',
    'utility lands': 'Terrenos Utilitários',
    'lands': 'Terrenos',
    'tokens': 'Fichas',
    'top commanders': 'Principais Comandantes',
  };

  /// Traduz cabeçalhos padrão de seção do EDHREC para português,
  /// preservando o texto original caso apareça uma seção nova.
  static String translateSectionHeader(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return 'Recomendações';
    return _sectionHeaderPtBr[trimmed.toLowerCase()] ?? trimmed;
  }

  static const _requestTimeout = Duration(seconds: 15);
  static const _directHeaders = <String, String>{
    'User-Agent': 'MTGVault/1.0',
    'Accept': 'application/json',
  };
  static const _webProxyHeaders = <String, String>{
    'Accept': 'application/json',
  };

  /// Converte nome de carta/comandante para o formato de slug do EDHREC.
  static String toSlug(String cardName) {
    final frontFace = cardName.split(' // ').first.trim().toLowerCase();
    if (frontFace.isEmpty) return '';
    final folded = frontFace
        .replaceAll(RegExp(r'[áàâãä]'), 'a')
        .replaceAll(RegExp(r'[éèêë]'), 'e')
        .replaceAll(RegExp(r'[íìîï]'), 'i')
        .replaceAll(RegExp(r'[óòôõö]'), 'o')
        .replaceAll(RegExp(r'[úùûü]'), 'u')
        .replaceAll('ç', 'c')
        .replaceAll('ñ', 'n');
    final withoutApostrophes = folded.replaceAll(RegExp(r"['’`]"), '');
    return withoutApostrophes
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
  }

  /// Gera slug de comandante único ou dupla de parceiros ordenada alfabeticamente.
  static String commanderSlug(List<String> commanderNames) {
    final slugs =
        commanderNames.map(toSlug).where((s) => s.isNotEmpty).toSet().toList()
          ..sort();
    return slugs.join('-');
  }

  static Uri buildCommanderJsonUri(
    String slug, {
    String? themeSlug,
    EdhrecBudgetFilter budget = EdhrecBudgetFilter.any,
  }) {
    final cleanSlug = slug.trim().replaceAll(RegExp(r'^/+|/+$'), '');
    final cleanTheme =
        themeSlug?.trim().replaceAll(RegExp(r'^/+|/+$'), '') ?? '';
    if (cleanTheme.isNotEmpty) {
      return Uri.parse(
        'https://json.edhrec.com/pages/commanders/$cleanSlug/$cleanTheme.json',
      );
    }
    return switch (budget) {
      EdhrecBudgetFilter.budget => Uri.parse(
        'https://json.edhrec.com/pages/commanders/$cleanSlug/budget.json',
      ),
      EdhrecBudgetFilter.expensive => Uri.parse(
        'https://json.edhrec.com/pages/commanders/$cleanSlug/expensive.json',
      ),
      EdhrecBudgetFilter.any => Uri.parse(
        'https://json.edhrec.com/pages/commanders/$cleanSlug.json',
      ),
    };
  }

  static Uri buildCardJsonUri(String slug) {
    final cleanSlug = slug.trim().replaceAll(RegExp(r'^/+|/+$'), '');
    return Uri.parse('https://json.edhrec.com/pages/cards/$cleanSlug.json');
  }

  static String? _normalizeProxyBaseUrl(String? raw) {
    final trimmed = (raw ?? '').trim().replaceAll(RegExp(r'/+$'), '');
    if (trimmed.isEmpty) return null;
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      return 'http://$trimmed';
    }
    return trimmed;
  }

  static Uri buildProxyUri(Uri targetUri, {String? proxyBaseUrl}) {
    final base =
        _normalizeProxyBaseUrl(proxyBaseUrl) ??
        DeckUrlImporter.defaultWebProxyBaseUrl;
    return Uri.parse(
      '$base/proxy/deck?url=${Uri.encodeComponent(targetUri.toString())}',
    );
  }

  /// Busca recomendações de um comandante (ou dupla de parceiros) no EDHREC.
  Future<EdhrecPageResult> fetchCommanderRecommendations(
    List<String> commanderNames, {
    String? themeSlug,
    EdhrecBudgetFilter budget = EdhrecBudgetFilter.any,
    String? proxyBaseUrl,
    String? authToken,
    @visibleForTesting bool? useWebProxy,
    http.Client? client,
  }) async {
    final orderedSlugs = <String>[];
    final seen = <String>{};
    for (final name in commanderNames) {
      final slug = toSlug(name);
      if (slug.isNotEmpty && seen.add(slug)) {
        orderedSlugs.add(slug);
      }
    }
    if (orderedSlugs.isEmpty) {
      throw const EdhrecException(
        'Informe ao menos um comandante para buscar recomendações no EDHREC.',
      );
    }

    final combinedSlug = commanderSlug(commanderNames);
    try {
      final primaryUri = buildCommanderJsonUri(
        combinedSlug,
        themeSlug: themeSlug,
        budget: budget,
      );
      return await _fetchAndParse(
        primaryUri,
        queriedSlug: combinedSlug,
        isCardPage: false,
        proxyBaseUrl: proxyBaseUrl,
        authToken: authToken,
        useWebProxy: useWebProxy,
        client: client,
      );
    } on EdhrecException catch (err) {
      final canFallbackToPrimary =
          orderedSlugs.length >= 2 &&
          orderedSlugs.first != combinedSlug &&
          (err.statusCode == 404 || err.isEmptyResult);
      if (!canFallbackToPrimary) rethrow;

      final fallbackSlug = orderedSlugs.first;
      final fallbackUri = buildCommanderJsonUri(
        fallbackSlug,
        themeSlug: themeSlug,
        budget: budget,
      );
      return _fetchAndParse(
        fallbackUri,
        queriedSlug: fallbackSlug,
        isCardPage: false,
        proxyBaseUrl: proxyBaseUrl,
        authToken: authToken,
        useWebProxy: useWebProxy,
        client: client,
      );
    }
  }

  /// Busca recomendações para uma carta específica via `pages/cards/<slug>.json`.
  Future<EdhrecPageResult> fetchCardRecommendations(
    String cardName, {
    String? proxyBaseUrl,
    String? authToken,
    @visibleForTesting bool? useWebProxy,
    http.Client? client,
  }) async {
    final slug = toSlug(cardName);
    if (slug.isEmpty) {
      throw const EdhrecException(
        'Informe o nome de uma carta para buscar recomendações no EDHREC.',
      );
    }
    final uri = buildCardJsonUri(slug);
    return _fetchAndParse(
      uri,
      queriedSlug: slug,
      isCardPage: true,
      proxyBaseUrl: proxyBaseUrl,
      authToken: authToken,
      useWebProxy: useWebProxy,
      client: client,
    );
  }

  Future<EdhrecPageResult> _fetchAndParse(
    Uri targetUri, {
    required String queriedSlug,
    required bool isCardPage,
    String? proxyBaseUrl,
    String? authToken,
    bool? useWebProxy,
    http.Client? client,
  }) async {
    final effectiveClient = client ?? this.client;
    final httpClient = effectiveClient ?? http.Client();
    final ownsClient = effectiveClient == null;
    try {
      final enableProxy = useWebProxy ?? this.useWebProxy ?? kIsWeb;
      final effectiveProxyBase = proxyBaseUrl ?? this.proxyBaseUrl;
      final requestUri = enableProxy
          ? buildProxyUri(targetUri, proxyBaseUrl: effectiveProxyBase)
          : targetUri;
      final effectiveAuthToken = (authToken ?? this.authToken)?.trim();
      final headers = enableProxy
          ? <String, String>{
              ..._webProxyHeaders,
              if (effectiveAuthToken != null && effectiveAuthToken.isNotEmpty)
                'Authorization': 'Bearer $effectiveAuthToken',
            }
          : _directHeaders;

      late http.Response response;
      try {
        response = await httpClient
            .get(requestUri, headers: headers)
            .timeout(_requestTimeout);
      } on TimeoutException {
        throw const EdhrecException('Tempo esgotado ao consultar o EDHREC.');
      } on http.ClientException catch (err) {
        throw EdhrecException(
          'Não foi possível conectar ao EDHREC (${err.message}).',
        );
      } catch (err) {
        throw EdhrecException('Erro ao consultar o EDHREC ($err).');
      }

      if (response.statusCode == 404) {
        throw EdhrecException(
          isCardPage
              ? 'Carta não encontrada no EDHREC (404).'
              : 'Comandante não encontrado no EDHREC (404).',
          statusCode: 404,
        );
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw EdhrecException(
          'EDHREC retornou erro HTTP ${response.statusCode}.',
          statusCode: response.statusCode,
        );
      }

      final bodyText = utf8.decode(response.bodyBytes, allowMalformed: true);
      final parsed = parsePageJson(
        bodyText,
        queriedSlug: queriedSlug,
        isCardPage: isCardPage,
      );
      if (parsed.sections.isEmpty) {
        throw const EdhrecException(
          'Nenhuma recomendação encontrada no EDHREC para esta consulta.',
          isEmptyResult: true,
        );
      }
      return parsed;
    } finally {
      if (ownsClient) {
        httpClient.close();
      }
    }
  }

  /// Interpreta o JSON de página do EDHREC (`cardlists` e `tag_counts`/`taglinks`).
  static EdhrecPageResult parsePageJson(
    String rawJson, {
    required String queriedSlug,
    bool isCardPage = false,
  }) {
    late final Object? decoded;
    try {
      decoded = jsonDecode(rawJson);
    } catch (_) {
      throw const EdhrecException('Resposta JSON inválida recebida do EDHREC.');
    }
    if (decoded is! Map) {
      throw const EdhrecException('Formato de resposta inválido do EDHREC.');
    }
    final root = Map<String, dynamic>.from(decoded);
    final container = root['container'] is Map
        ? Map<String, dynamic>.from(root['container'] as Map)
        : null;
    final jsonDict = container?['json_dict'] is Map
        ? Map<String, dynamic>.from(container!['json_dict'] as Map)
        : null;
    final panels = root['panels'] is Map
        ? Map<String, dynamic>.from(root['panels'] as Map)
        : (jsonDict?['panels'] is Map
              ? Map<String, dynamic>.from(jsonDict!['panels'] as Map)
              : null);
    final cardInfo = jsonDict?['card'] is Map
        ? Map<String, dynamic>.from(jsonDict!['card'] as Map)
        : null;

    final header = _firstNonEmptyString([
      root['header'],
      jsonDict?['header'],
      container?['title'],
      cardInfo?['name'],
    ]);

    final themes = _parseThemes([
      panels?['tag_counts'],
      root['tag_counts'],
      jsonDict?['tag_counts'],
      panels?['taglinks'],
      root['taglinks'],
      jsonDict?['taglinks'],
    ]);

    final rawCardLists =
        jsonDict?['cardlists'] ??
        container?['cardlists'] ??
        root['cardlists'];
    final sections = _parseSections(rawCardLists);
    if (sections.isEmpty) {
      debugPrint(
        '[EDHREC] Resposta sem seções para "$queriedSlug" '
        '(isCardPage=$isCardPage). Chaves raiz: ${root.keys.join(', ')}',
      );
    }

    return EdhrecPageResult(
      header: header,
      queriedSlug: queriedSlug,
      isCardPage: isCardPage,
      themes: themes,
      sections: sections,
    );
  }

  static String _firstNonEmptyString(List<Object?> candidates) {
    for (final candidate in candidates) {
      if (candidate is String) {
        final trimmed = candidate.trim();
        if (trimmed.isNotEmpty) return trimmed;
      }
    }
    return '';
  }

  static List<EdhrecThemeTag> _parseThemes(List<Object?> sources) {
    final bySlug = <String, EdhrecThemeTag>{};

    void upsert(String slug, String label, int count) {
      final cleanSlug = _normalizeThemeSlug(slug);
      final cleanLabel = label.trim();
      if (cleanSlug.isEmpty || cleanLabel.isEmpty) return;
      final existing = bySlug[cleanSlug];
      if (existing == null || count > existing.count) {
        bySlug[cleanSlug] = EdhrecThemeTag(
          slug: cleanSlug,
          label: cleanLabel,
          count: count,
        );
      }
    }

    for (final source in sources) {
      if (source is List) {
        for (final item in source) {
          if (item is! Map) continue;
          final rawLabel = _firstNonEmptyString([
            item['label'],
            item['value'],
            item['name'],
            item['title'],
            item['slug'],
          ]);
          var rawSlug = _firstNonEmptyString([
            item['slug'],
            item['tag'],
            item['href'],
            item['url'],
          ]);
          if (rawSlug.isEmpty && rawLabel.isNotEmpty) {
            rawSlug = toSlug(rawLabel);
          }
          final count = _parseInt(item['count']) ?? 0;
          upsert(rawSlug, rawLabel, count);
        }
      } else if (source is Map) {
        for (final entry in source.entries) {
          final key = entry.key.toString().trim();
          if (entry.value is num) {
            upsert(toSlug(key), key, (entry.value as num).toInt());
          } else if (entry.value is Map) {
            final item = Map<String, dynamic>.from(entry.value as Map);
            final rawLabel = _firstNonEmptyString([
              item['label'],
              item['value'],
              item['name'],
              item['title'],
              key,
            ]);
            final rawSlug = _firstNonEmptyString([
              item['slug'],
              item['tag'],
              toSlug(key),
            ]);
            final count = _parseInt(item['count']) ?? 0;
            upsert(rawSlug, rawLabel, count);
          }
        }
      }
    }

    final result = bySlug.values.toList()
      ..sort((a, b) => b.count.compareTo(a.count));
    return List<EdhrecThemeTag>.unmodifiable(result);
  }

  static String _normalizeThemeSlug(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.contains('/')) {
      final withoutQuery = trimmed.split('?').first.split('#').first;
      final segments = withoutQuery
          .split('/')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      if (segments.isEmpty) return '';
      return segments.last.replaceAll(RegExp(r'\.json$'), '').trim();
    }
    return trimmed;
  }

  static List<EdhrecCardSection> _parseSections(Object? rawCardLists) {
    if (rawCardLists is! List) return const [];
    final sections = <EdhrecCardSection>[];
    for (final rawSection in rawCardLists) {
      if (rawSection is! Map) continue;
      final header = _firstNonEmptyString([
        rawSection['header'],
        rawSection['title'],
        rawSection['tag'],
      ]);
      final tag = (rawSection['tag']?.toString() ?? '').trim();
      final effectiveHeader = translateSectionHeader(header);
      final rawViews = rawSection['cardviews'] ?? rawSection['cards'];
      if (rawViews is! List) continue;

      final cards = <EdhrecCardRecommendation>[];
      for (final rawCard in rawViews) {
        if (rawCard is! Map) continue;
        final name = (rawCard['name']?.toString() ?? '').trim();
        if (name.isEmpty) continue;
        final rawSlug = _firstNonEmptyString([
          rawCard['sanitized'],
          rawCard['sanitized_wo'],
        ]);
        final sanitizedSlug = rawSlug.isNotEmpty ? rawSlug : toSlug(name);
        final rawId = _firstNonEmptyString([
          rawCard['id'],
          rawCard['scryfall_id'],
          rawCard['scryfallId'],
        ]);
        final synergy = _parseDouble(rawCard['synergy']);
        final numDecks =
            _parseInt(rawCard['num_decks']) ??
            (rawCard['inclusion'] is num
                ? (rawCard['inclusion'] as num).toInt()
                : null);
        final potentialDecks = _parseInt(rawCard['potential_decks']);
        cards.add(
          EdhrecCardRecommendation(
            name: name,
            sanitizedSlug: sanitizedSlug,
            scryfallId: rawId.isNotEmpty ? rawId : null,
            synergy: synergy,
            numDecks: numDecks,
            potentialDecks: potentialDecks,
            sectionHeader: effectiveHeader,
            sectionTag: tag,
          ),
        );
      }

      if (cards.isNotEmpty) {
        sections.add(
          EdhrecCardSection(
            header: effectiveHeader,
            tag: tag,
            cards: List<EdhrecCardRecommendation>.unmodifiable(cards),
          ),
        );
      }
    }
    return List<EdhrecCardSection>.unmodifiable(sections);
  }

  static int? _parseInt(Object? raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    if (raw is String) return int.tryParse(raw.trim());
    return null;
  }

  static double? _parseDouble(Object? raw) {
    if (raw is double) return raw;
    if (raw is num) return raw.toDouble();
    if (raw is String) return double.tryParse(raw.trim());
    return null;
  }
}
