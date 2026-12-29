import 'dart:convert';

import '../domain/card_print.dart';
import '../domain/collection_card.dart';
import '../domain/deck.dart';
import '../domain/deck_categorizer.dart';
import '../domain/deck_url_importer.dart';
import '../recognition/evidence.dart';
import 'collection_store.dart';
import 'local_catalog.dart';
import 'scryfall_client.dart';
import 'sync_client.dart';

/// Resultado consolidado da criação/importação de cartas em um deck.
class DeckImportResult {
  const DeckImportResult({
    required this.deck,
    required this.importedEntries,
    required this.totalEntries,
    required this.notFoundNames,
    this.source,
  });

  final Deck deck;
  final int importedEntries;
  final int totalEntries;
  final List<String> notFoundNames;
  final String? source;

  String summaryMessage() {
    if (notFoundNames.isEmpty) {
      return '$importedEntries registros importados.';
    }
    final preview = notFoundNames.take(3).join(', ');
    final suffix = notFoundNames.length > 3 ? '...' : '';
    return '$importedEntries importados. Não encontrados: $preview$suffix';
  }
}

/// Serviço compartilhado para resolver cartas via Scryfall/LocalCatalog e
/// persistir decks importados com metadados, zonas e categorias.
abstract final class DeckImportService {
  static final _uuidRegex = RegExp(r'^[0-9a-fA-F-]{36}$');
  static const _zoneOnlyCategories = {
    'sideboard',
    'maybeboard',
    'considering',
    'considerando',
    'mainboard',
    'deck',
    'deck principal',
  };

  static CardFinish defaultFinishForPrint(CardPrint print) {
    if (print.finishes.isEmpty || print.finishes.contains('nonfoil')) {
      return CardFinish.nonfoil;
    }
    if (print.finishes.contains('foil')) return CardFinish.foil;
    if (print.finishes.contains('etched')) return CardFinish.etched;
    return CardFinish.nonfoil;
  }

  /// Resolve a URL base do proxy de importação na Web usando a sessão de
  /// sincronização ativa ou o servidor padrão quando não houver sessão.
  static Future<String> resolveProxyBaseUrl(CollectionStore store) async {
    try {
      final session = await SyncClient(store: store).loadSession();
      final serverUrl = session?.serverUrl.trim() ?? '';
      if (serverUrl.isNotEmpty) {
        return serverUrl;
      }
    } catch (_) {}
    return DeckUrlImporter.defaultWebProxyBaseUrl;
  }

  /// Cria um novo deck a partir de [payload] (permitindo overrides opcionais de
  /// nome, formato e descrição) e importa todas as cartas resolvidas.
  static Future<DeckImportResult> createAndImportDeck({
    required CollectionStore store,
    required ScryfallClient api,
    required ImportedDeckPayload payload,
    LocalCatalog? catalog,
    String? nameOverride,
    DeckFormat? formatOverride,
    String? descriptionOverride,
    List<String> extraTags = const [],
    void Function(int completed, int total)? onProgress,
    bool loadCatalogOnFallback = true,
  }) async {
    if (payload.entries.isEmpty) {
      throw const DeckUrlImportException(
        'Nenhuma carta encontrada para importar.',
      );
    }

    final rawName = (nameOverride?.trim().isNotEmpty == true)
        ? nameOverride!.trim()
        : (payload.suggestedName ?? 'Deck importado');
    final deckName = rawName.length > 80
        ? rawName.substring(0, 80).trim()
        : rawName;
    final deckFormat =
        formatOverride ?? payload.suggestedFormat ?? DeckFormat.commander;
    final deckDesc = (descriptionOverride?.trim().isNotEmpty == true)
        ? descriptionOverride!.trim()
        : payload.description;
    final tags = {...payload.tags, ...extraTags}.toList(growable: false);

    final createdDeck = await store.createDeck(
      name: deckName,
      format: deckFormat,
      description: deckDesc,
      tags: tags,
      customCategories: payload.customCategories,
    );

    final result = await importEntriesIntoDeck(
      store: store,
      api: api,
      deck: createdDeck,
      entries: payload.entries,
      catalog: catalog,
      onProgress: onProgress,
      loadCatalogOnFallback: loadCatalogOnFallback,
      source: payload.source,
    );

    if (result.importedEntries == 0) {
      await store.deleteDeck(createdDeck.id!);
      throw const DeckUrlImportException(
        'Nenhuma carta pôde ser resolvida no Scryfall ou no catálogo local.',
      );
    }

    return result;
  }

  /// Resolve e adiciona uma lista de [ParsedDeckEntry] a um [deck] existente.
  static Future<DeckImportResult> importEntriesIntoDeck({
    required CollectionStore store,
    required ScryfallClient api,
    required Deck deck,
    required List<ParsedDeckEntry> entries,
    LocalCatalog? catalog,
    DeckZone? overrideZone,
    void Function(int completed, int total)? onProgress,
    bool loadCatalogOnFallback = true,
    String? source,
  }) async {
    var activeCatalog = catalog;
    var attemptedCatalogLoad = catalog != null;
    final batchCache = <String, CardPrint?>{};
    var imported = 0;
    final notFound = <String>[];

    Future<LocalCatalog?> ensureCatalog() async {
      if (activeCatalog != null) return activeCatalog;
      if (!loadCatalogOnFallback || attemptedCatalogLoad) return null;
      attemptedCatalogLoad = true;
      try {
        final loaded = LocalCatalog(store);
        await loaded.load();
        if (loaded.ready) activeCatalog = loaded;
      } catch (_) {}
      return activeCatalog;
    }

    for (var i = 0; i < entries.length; i++) {
      final entry = entries[i];
      onProgress?.call(i + 1, entries.length);
      try {
        final card = await resolveEntryCard(
          entry,
          api: api,
          catalog: activeCatalog,
          ensureCatalog: ensureCatalog,
          batchCache: batchCache,
        );
        if (card == null) {
          notFound.add(entry.name);
          continue;
        }

        final targetZone = overrideZone ?? entry.zone;
        final autoCats = DeckCategorizer.categorize(
          typeLine: card.typeLine,
          oracleText: card.oracleText,
          zone: targetZone,
        );
        final rawImportedCats = entry.categories.isNotEmpty
            ? entry.categories
            : [if (entry.category != null) entry.category!];
        final importedCats = rawImportedCats
            .map((c) => c.trim())
            .where(
              (c) =>
                  c.isNotEmpty &&
                  !_zoneOnlyCategories.contains(c.toLowerCase()),
            )
            .toList(growable: false);

        final primary = targetZone == DeckZone.commander
            ? 'Commander'
            : (importedCats.isNotEmpty ? importedCats.first : autoCats.first);
        final allCats = {
          primary,
          ...importedCats,
          ...autoCats,
        }.toList(growable: false);

        await store.addCardToDeck(
          DeckCard(
            deckId: deck.id!,
            scryfallId: card.id,
            name: card.displayName,
            setCode: card.setCode,
            collectorNumber: card.collectorNumber,
            language: card.language.isNotEmpty ? card.language : 'en',
            finish: defaultFinishForPrint(card),
            zone: targetZone,
            quantity: entry.quantity,
            primaryCategory: primary,
            categories: allCats,
            imageUri: card.imageUri,
            cardJson: jsonEncode(card.raw),
          ),
        );
        imported += 1;
      } catch (_) {
        notFound.add(entry.name);
      }
    }

    final refreshed = await store.findDeck(deck.id!) ?? deck;
    return DeckImportResult(
      deck: refreshed,
      importedEntries: imported,
      totalEntries: entries.length,
      notFoundNames: notFound,
      source: source,
    );
  }

  /// Resolve um [ParsedDeckEntry] tentando Scryfall (ID/edição/nome) e depois [LocalCatalog].
  static Future<CardPrint?> resolveEntryCard(
    ParsedDeckEntry entry, {
    required ScryfallClient api,
    LocalCatalog? catalog,
    Future<LocalCatalog?> Function()? ensureCatalog,
    Map<String, CardPrint?>? batchCache,
  }) async {
    final cacheKey =
        '${entry.scryfallId ?? ''}|${entry.name.toLowerCase()}|${entry.setCode ?? ''}|${entry.collectorNumber ?? ''}';
    if (batchCache != null && batchCache.containsKey(cacheKey)) {
      return batchCache[cacheKey];
    }

    CardPrint? card;
    final cleanName = entry.name.trim().replaceAll('"', '').replaceAll('\\', '');

    // 1. Por Scryfall ID (UUID no Scryfall API ou catálogo local)
    final scryfallId = entry.scryfallId?.trim();
    if (scryfallId != null && scryfallId.isNotEmpty) {
      if (_uuidRegex.hasMatch(scryfallId)) {
        try {
          card = (await api.cardById(scryfallId)).value;
        } catch (_) {}
      }
      if (card == null && catalog != null && catalog.ready) {
        card = _findInCatalogById(catalog, scryfallId);
      }
    }

    // 2. Por nome + setCode (+ collectorNumber se disponível)
    if (card == null &&
        cleanName.isNotEmpty &&
        entry.setCode != null &&
        entry.setCode!.trim().isNotEmpty) {
      final setClean = entry.setCode!.trim().toLowerCase();
      try {
        final result = await api.searchPrints('!"$cleanName" set:$setClean');
        card = _pickByCollectorNumber(result.value, entry.collectorNumber);
      } catch (_) {}
    }

    // 3. Por nome exato / aproximado no Scryfall
    if (card == null && cleanName.isNotEmpty) {
      try {
        final exact = await api.searchPrints('!"$cleanName"');
        card = exact.value.firstOrNull;
      } catch (_) {}
      if (card == null) {
        try {
          final quoted = await api.searchPrints('"$cleanName"');
          card = quoted.value.firstOrNull;
        } catch (_) {}
      }
      if (card == null) {
        try {
          card = (await api.fuzzyName(cleanName)).value;
        } catch (_) {}
      }
    }

    // 4. Fallback offline no LocalCatalog
    if (card == null) {
      final fallbackCatalog =
          (catalog != null && catalog.ready) ? catalog : await ensureCatalog?.call();
      if (fallbackCatalog != null && fallbackCatalog.ready) {
        card = _findInCatalog(fallbackCatalog, entry);
      }
    }

    if (batchCache != null) {
      batchCache[cacheKey] = card;
    }
    return card;
  }

  static CardPrint? _pickByCollectorNumber(
    List<CardPrint> prints,
    String? collectorNumber,
  ) {
    if (prints.isEmpty) return null;
    final wanted = canonicalNumber(collectorNumber ?? '');
    if (wanted.isEmpty) return prints.first;
    for (final p in prints) {
      if (canonicalNumber(p.collectorNumber) == wanted) return p;
    }
    return prints.first;
  }

  static CardPrint? _findInCatalogById(LocalCatalog catalog, String id) {
    final direct = catalog.cards[id] ?? catalog.cards[id.toLowerCase()];
    if (direct != null) return direct;
    final lower = id.toLowerCase();
    for (final c in catalog.cards.values) {
      if (c.id.toLowerCase() == lower) return c;
    }
    return null;
  }

  static CardPrint? _findInCatalog(
    LocalCatalog catalog,
    ParsedDeckEntry entry,
  ) {
    if (entry.scryfallId != null) {
      final byId = _findInCatalogById(catalog, entry.scryfallId!);
      if (byId != null) return byId;
    }
    final wantedName = canonicalName(entry.name);
    final wantedSet = entry.setCode?.trim().toLowerCase();
    final wantedNum = canonicalNumber(entry.collectorNumber ?? '');

    if (wantedSet != null && wantedSet.isNotEmpty) {
      final setMatches = <CardPrint>[
        for (final c in catalog.cards.values)
          if (c.setCode.toLowerCase() == wantedSet &&
              c.recognitionNames.any((n) => canonicalName(n) == wantedName))
            c,
      ];
      final picked = _pickByCollectorNumber(setMatches, wantedNum);
      if (picked != null) return picked;
    }

    final identityPrints = catalog.identity(entry.name);
    if (identityPrints.isNotEmpty) {
      return _pickByCollectorNumber(identityPrints, wantedNum);
    }

    for (final c in catalog.cards.values) {
      if (c.recognitionNames.any((n) => canonicalName(n) == wantedName)) {
        return c;
      }
    }
    return null;
  }
}
