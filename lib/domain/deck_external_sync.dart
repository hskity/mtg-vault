import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:http/http.dart' as http;

import '../data/api_cache.dart';
import '../data/collection_store.dart';
import '../data/deck_import_service.dart';
import '../data/local_catalog.dart';
import '../data/scryfall_client.dart';
import 'deck.dart';
import 'deck_categorizer.dart';
import 'deck_history_event.dart';
import 'deck_url_importer.dart';

/// Modos de sincronização suportados por um vínculo externo de deck.
abstract final class DeckSyncMode {
  static const String pull = 'pull';
  static const String push = 'push';
  static const String twoWay = 'two_way';

  static String normalize(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case push:
        return push;
      case twoWay:
        return twoWay;
      default:
        return pull;
    }
  }
}

/// Vincula um deck local à sua URL externa de origem e registra a última sincronização.
class DeckSourceLink {
  const DeckSourceLink({
    required this.url,
    required this.source,
    this.lastSyncedAt,
    this.remoteDeckId,
    this.remoteUpdatedAt,
    this.lastSyncedHash,
    this.syncMode = DeckSyncMode.pull,
  });

  final String url;
  final String source;
  final DateTime? lastSyncedAt;
  final String? remoteDeckId;
  final DateTime? remoteUpdatedAt;
  final String? lastSyncedHash;
  final String syncMode;

  DeckSourceLink copyWith({
    String? url,
    String? source,
    DateTime? lastSyncedAt,
    bool clearLastSyncedAt = false,
    String? remoteDeckId,
    bool clearRemoteDeckId = false,
    DateTime? remoteUpdatedAt,
    bool clearRemoteUpdatedAt = false,
    String? lastSyncedHash,
    bool clearLastSyncedHash = false,
    String? syncMode,
  }) => DeckSourceLink(
    url: url ?? this.url,
    source: source ?? this.source,
    lastSyncedAt: clearLastSyncedAt
        ? null
        : (lastSyncedAt ?? this.lastSyncedAt),
    remoteDeckId: clearRemoteDeckId
        ? null
        : (remoteDeckId ?? this.remoteDeckId),
    remoteUpdatedAt: clearRemoteUpdatedAt
        ? null
        : (remoteUpdatedAt ?? this.remoteUpdatedAt),
    lastSyncedHash: clearLastSyncedHash
        ? null
        : (lastSyncedHash ?? this.lastSyncedHash),
    syncMode: syncMode != null ? DeckSyncMode.normalize(syncMode) : this.syncMode,
  );

  Map<String, dynamic> toJson() => {
    'url': url,
    'source': source,
    if (lastSyncedAt != null)
      'lastSyncedAt': lastSyncedAt!.toUtc().toIso8601String(),
    if (remoteDeckId != null && remoteDeckId!.trim().isNotEmpty)
      'remoteDeckId': remoteDeckId!.trim(),
    if (remoteUpdatedAt != null)
      'remoteUpdatedAt': remoteUpdatedAt!.toUtc().toIso8601String(),
    if (lastSyncedHash != null && lastSyncedHash!.trim().isNotEmpty)
      'lastSyncedHash': lastSyncedHash!.trim(),
    'syncMode': DeckSyncMode.normalize(syncMode),
  };

  static DateTime? _parseOptionalUtcDate(Object? raw) {
    if (raw is String && raw.trim().isNotEmpty) {
      return DateTime.tryParse(raw.trim())?.toUtc();
    }
    if (raw is int) {
      return DateTime.fromMillisecondsSinceEpoch(raw, isUtc: true);
    }
    return null;
  }

  factory DeckSourceLink.fromJson(Map<String, dynamic> json) {
    final rawUrl = (json['url'] as String? ?? '').trim();
    final rawSource = (json['source'] as String? ?? '').trim();
    final rawRemoteDeckId = (json['remoteDeckId'] as String?)?.trim();
    final rawLastSyncedHash = (json['lastSyncedHash'] as String?)?.trim();
    return DeckSourceLink(
      url: rawUrl,
      source: rawSource,
      lastSyncedAt: _parseOptionalUtcDate(json['lastSyncedAt']),
      remoteDeckId:
          (rawRemoteDeckId == null || rawRemoteDeckId.isEmpty)
              ? null
              : rawRemoteDeckId,
      remoteUpdatedAt: _parseOptionalUtcDate(json['remoteUpdatedAt']),
      lastSyncedHash:
          (rawLastSyncedHash == null || rawLastSyncedHash.isEmpty)
              ? null
              : rawLastSyncedHash,
      syncMode: DeckSyncMode.normalize(json['syncMode'] as String?),
    );
  }
}

/// Item individual de diferença detectada entre o deck local e a lista externa.
class DeckSyncDiffItem {
  const DeckSyncDiffItem({
    required this.name,
    required this.zone,
    required this.oldQty,
    required this.newQty,
    this.incomingEntry,
  });

  final String name;
  final DeckZone zone;
  final int oldQty;
  final int newQty;
  final ParsedDeckEntry? incomingEntry;
}

/// Resolução sugerida para uma carta em um diff de 3 vias (base / local / remoto).
enum ThreeWayChangeResolution {
  unchanged,
  takeLocal,
  takeRemote,
  conflict,
}

/// Item individual de diferença em 3 vias comparando base, local e remoto.
class ThreeWayCardDiffItem {
  const ThreeWayCardDiffItem({
    required this.name,
    required this.zone,
    required this.baseQty,
    required this.localQty,
    required this.remoteQty,
    required this.resolution,
    this.localEntry,
    this.remoteEntry,
  });

  final String name;
  final DeckZone zone;
  final int baseQty;
  final int localQty;
  final int remoteQty;
  final ThreeWayChangeResolution resolution;
  final ParsedDeckEntry? localEntry;
  final ParsedDeckEntry? remoteEntry;

  bool get isConflict => resolution == ThreeWayChangeResolution.conflict;
}

/// Resultado consolidado de um diff de 3 vias entre base, deck local e deck remoto.
class ThreeWayDeckDiff {
  const ThreeWayDeckDiff({
    required this.items,
    required this.conflicts,
    required this.localOnlyChanges,
    required this.remoteOnlyChanges,
    required this.unchangedCount,
  });

  final List<ThreeWayCardDiffItem> items;
  final List<ThreeWayCardDiffItem> conflicts;
  final List<ThreeWayCardDiffItem> localOnlyChanges;
  final List<ThreeWayCardDiffItem> remoteOnlyChanges;
  final int unchangedCount;

  bool get hasConflicts => conflicts.isNotEmpty;
  bool get hasChanges =>
      conflicts.isNotEmpty ||
      localOnlyChanges.isNotEmpty ||
      remoteOnlyChanges.isNotEmpty;
}

/// Resumo das diferenças calculadas entre um deck local e uma lista externa.
class DeckSyncDiff {
  const DeckSyncDiff({
    required this.added,
    required this.removed,
    required this.changed,
    required this.unchangedCount,
  });

  final List<DeckSyncDiffItem> added;
  final List<DeckSyncDiffItem> removed;
  final List<DeckSyncDiffItem> changed;
  final int unchangedCount;

  bool get hasChanges =>
      added.isNotEmpty || removed.isNotEmpty || changed.isNotEmpty;

  String summaryLabel() {
    if (!hasChanges) {
      return unchangedCount == 0
          ? 'Nenhuma alteração.'
          : 'Sem alterações ($unchangedCount ${unchangedCount == 1 ? 'carta mantida' : 'cartas mantidas'}).';
    }
    final parts = <String>[
      if (added.isNotEmpty)
        '+${added.length} ${added.length == 1 ? 'adicionada' : 'adicionadas'}',
      if (changed.isNotEmpty)
        '${changed.length} ${changed.length == 1 ? 'alterada' : 'alteradas'}',
      if (removed.isNotEmpty)
        '-${removed.length} ${removed.length == 1 ? 'removida' : 'removidas'}',
    ];
    return parts.join(' · ');
  }
}

/// Resultado consolidado da aplicação de um diff externo em um deck local.
class DeckExternalSyncResult {
  const DeckExternalSyncResult({
    required this.deck,
    required this.diff,
    required this.removedCount,
    required this.updatedCount,
    required this.addedCount,
    required this.notFoundNames,
    this.sourceLink,
  });

  final Deck deck;
  final DeckSyncDiff diff;
  final int removedCount;
  final int updatedCount;
  final int addedCount;
  final List<String> notFoundNames;
  final DeckSourceLink? sourceLink;

  bool get hasChanges => diff.hasChanges;

  String summaryMessage() {
    if (!diff.hasChanges) {
      return 'Deck já está sincronizado com a fonte externa.';
    }
    final parts = <String>[
      if (addedCount > 0)
        '+$addedCount ${addedCount == 1 ? 'adicionada' : 'adicionadas'}',
      if (updatedCount > 0)
        '$updatedCount ${updatedCount == 1 ? 'atualizada' : 'atualizadas'}',
      if (removedCount > 0)
        '-$removedCount ${removedCount == 1 ? 'removida' : 'removidas'}',
    ];
    if (notFoundNames.isNotEmpty) {
      final preview = notFoundNames.take(3).join(', ');
      final suffix = notFoundNames.length > 3 ? '...' : '';
      parts.add('não encontradas: $preview$suffix');
    }
    return parts.isEmpty ? diff.summaryLabel() : '${parts.join(' · ')}.';
  }
}

/// Plataformas externas suportadas para exportação formatada de listas de deck.
enum DeckExportPlatform {
  archidekt('Archidekt', 'Edição, número de colecionador e categoria ([Ramp])'),
  moxfield('Moxfield', 'Seções COMMANDER: e SIDEBOARD: com edição'),
  arena('MTG Arena', 'Blocos Deck e Sideboard (sem maybeboard)'),
  mtggoldfish(
    'MTGGoldfish',
    'Lista simples com Sideboard separado por linha em branco',
  ),
  ligamagic('LigaMagic', 'Lista limpa pronta para deck/preço na LigaMagic');

  const DeckExportPlatform(this.label, this.hint);

  final String label;
  final String hint;
}

/// Resumo de um deck público retornado pela busca de perfil do Archidekt.
class ExternalProfileDeckSummary {
  const ExternalProfileDeckSummary({
    required this.id,
    required this.name,
    required this.url,
    required this.format,
    required this.cardCount,
    this.featuredImage,
    this.updatedAt,
  });

  final String id;
  final String name;
  final String url;
  final DeckFormat format;
  final int cardCount;
  final String? featuredImage;
  final DateTime? updatedAt;
}

typedef _NormalizedDeckKey = ({String name, DeckZone zone});

class _CurrentBucket {
  _CurrentBucket(this.displayName);

  final String displayName;
  int totalQty = 0;
  final List<DeckCard> cards = [];
}

class _IncomingBucket {
  _IncomingBucket(this.firstEntry);

  final ParsedDeckEntry firstEntry;
  int totalQty = 0;
  String? scryfallId;
  String? setCode;
  String? collectorNumber;
  final Set<String> categories = {};

  void add(ParsedDeckEntry entry) {
    totalQty += entry.quantity;
    scryfallId ??= _nonEmptyOrNull(entry.scryfallId);
    setCode ??= _nonEmptyOrNull(entry.setCode);
    collectorNumber ??= _nonEmptyOrNull(entry.collectorNumber);
    if (entry.category != null && entry.category!.trim().isNotEmpty) {
      categories.add(entry.category!.trim());
    }
    for (final cat in entry.categories) {
      final clean = cat.trim();
      if (clean.isNotEmpty) categories.add(clean);
    }
  }

  ParsedDeckEntry toMergedEntry() {
    final mergedCategories = categories.toList(growable: false);
    return ParsedDeckEntry(
      quantity: totalQty,
      name: firstEntry.name.trim(),
      setCode: setCode,
      collectorNumber: collectorNumber,
      scryfallId: scryfallId,
      zone: firstEntry.zone,
      category: mergedCategories.isNotEmpty
          ? mergedCategories.first
          : firstEntry.category,
      categories: mergedCategories,
    );
  }
}

String? _nonEmptyOrNull(String? value) {
  final trimmed = value?.trim();
  return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
}

/// Serviço para sincronização externa de decks, cálculo de diff, exportação
/// multi-plataforma e importação de perfis públicos do Archidekt.
abstract final class DeckExternalSync {
  static const _requestTimeout = Duration(seconds: 15);
  static const _directHeaders = <String, String>{
    'Accept': 'application/json, text/plain, */*',
    'User-Agent': 'MTGVault/1.0 (Flutter)',
  };
  static const _webProxyHeaders = <String, String>{
    'Accept': 'application/json',
  };

  static String sourceLinkCacheKey(int deckId) =>
      'mtg-local:deck:$deckId:source_url';

  /// Carrega o vínculo de origem salvo no cache persistente para [deckId].
  static Future<DeckSourceLink?> loadSourceLink(
    CollectionStore store,
    int deckId,
  ) async {
    final entry = await store.readCache(sourceLinkCacheKey(deckId));
    if (entry == null || entry.body.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(entry.body);
      if (decoded is! Map) return null;
      final link = DeckSourceLink.fromJson(Map<String, dynamic>.from(decoded));
      if (link.url.isEmpty) return null;
      return link;
    } catch (_) {
      return null;
    }
  }

  /// Salva ou atualiza o vínculo de origem externa para [deckId] no cache local.
  static Future<void> saveSourceLink(
    CollectionStore store,
    int deckId,
    DeckSourceLink link,
  ) async {
    final cleanUrl = link.url.trim();
    if (cleanUrl.isEmpty) {
      await clearSourceLink(store, deckId);
      return;
    }
    final cleanSource = link.source.trim().isNotEmpty
        ? link.source.trim()
        : inferSourceFromUrl(cleanUrl);
    final normalized = link.copyWith(
      url: cleanUrl,
      source: cleanSource,
    );
    await store.writeCache(
      sourceLinkCacheKey(deckId),
      CacheEntry(jsonEncode(normalized.toJson()), DateTime.utc(2099)),
    );
  }

  /// Remove o vínculo de origem externa salvo para [deckId].
  static Future<void> clearSourceLink(
    CollectionStore store,
    int deckId,
  ) async {
    await store.writeCache(
      sourceLinkCacheKey(deckId),
      CacheEntry('', DateTime.utc(2099)),
    );
  }

  /// Infere o nome amigável da plataforma externa a partir de uma URL.
  static String inferSourceFromUrl(String rawUrl) {
    final lower = rawUrl.trim().toLowerCase();
    if (lower.contains('archidekt.com')) return 'Archidekt';
    if (lower.contains('moxfield.com')) return 'Moxfield';
    if (lower.contains('mtggoldfish.com')) return 'MTGGoldfish';
    if (lower.contains('tappedout.net')) return 'TappedOut';
    if (lower.contains('deckstats.net')) return 'Deckstats';
    if (lower.contains('ligamagic.com')) return 'LigaMagic';
    return 'URL';
  }

  /// Compara cartas atuais do deck com entradas externas agrupadas por `(nome normalizado, zona)`.
  static DeckSyncDiff computeDiff(
    List<DeckCard> currentCards,
    List<ParsedDeckEntry> incomingEntries,
  ) {
    final currentMap = <_NormalizedDeckKey, _CurrentBucket>{};
    for (final card in currentCards) {
      final cleanName = card.name.trim();
      if (cleanName.isEmpty || card.quantity <= 0) continue;
      final key = (name: cleanName.toLowerCase(), zone: card.zone);
      final bucket = currentMap.putIfAbsent(
        key,
        () => _CurrentBucket(cleanName),
      );
      bucket.totalQty += card.quantity;
      bucket.cards.add(card);
    }

    final incomingMap = <_NormalizedDeckKey, _IncomingBucket>{};
    for (final entry in incomingEntries) {
      final cleanName = entry.name.trim();
      if (cleanName.isEmpty || entry.quantity <= 0) continue;
      final key = (name: cleanName.toLowerCase(), zone: entry.zone);
      final bucket = incomingMap.putIfAbsent(
        key,
        () => _IncomingBucket(entry),
      );
      bucket.add(entry);
    }

    final added = <DeckSyncDiffItem>[];
    final removed = <DeckSyncDiffItem>[];
    final changed = <DeckSyncDiffItem>[];
    var unchangedCount = 0;

    for (final entry in incomingMap.entries) {
      final key = entry.key;
      final mergedIncoming = entry.value.toMergedEntry();
      final existing = currentMap[key];
      if (existing == null) {
        added.add(
          DeckSyncDiffItem(
            name: mergedIncoming.name,
            zone: key.zone,
            oldQty: 0,
            newQty: mergedIncoming.quantity,
            incomingEntry: mergedIncoming,
          ),
        );
      } else if (existing.totalQty == mergedIncoming.quantity) {
        unchangedCount += 1;
      } else {
        changed.add(
          DeckSyncDiffItem(
            name: existing.displayName,
            zone: key.zone,
            oldQty: existing.totalQty,
            newQty: mergedIncoming.quantity,
            incomingEntry: mergedIncoming,
          ),
        );
      }
    }

    for (final entry in currentMap.entries) {
      if (incomingMap.containsKey(entry.key)) continue;
      removed.add(
        DeckSyncDiffItem(
          name: entry.value.displayName,
          zone: entry.key.zone,
          oldQty: entry.value.totalQty,
          newQty: 0,
          incomingEntry: null,
        ),
      );
    }

    int compareItems(DeckSyncDiffItem a, DeckSyncDiffItem b) {
      final zoneDiff = a.zone.index.compareTo(b.zone.index);
      if (zoneDiff != 0) return zoneDiff;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    }

    added.sort(compareItems);
    removed.sort(compareItems);
    changed.sort(compareItems);

    return DeckSyncDiff(
      added: List<DeckSyncDiffItem>.unmodifiable(added),
      removed: List<DeckSyncDiffItem>.unmodifiable(removed),
      changed: List<DeckSyncDiffItem>.unmodifiable(changed),
      unchangedCount: unchangedCount,
    );
  }

  static Map<_NormalizedDeckKey, _IncomingBucket> _groupEntriesByKey(
    List<ParsedDeckEntry> entries,
  ) {
    final map = <_NormalizedDeckKey, _IncomingBucket>{};
    for (final entry in entries) {
      final cleanName = entry.name.trim();
      if (cleanName.isEmpty || entry.quantity <= 0) continue;
      final key = (name: cleanName.toLowerCase(), zone: entry.zone);
      final bucket = map.putIfAbsent(key, () => _IncomingBucket(entry));
      bucket.add(entry);
    }
    return map;
  }

  /// Calcula diff de 3 vias entre [baseEntries], [localCards] e [remoteEntries],
  /// sinalizando conflitos por carta quando ambos os lados divergiram da base.
  static ThreeWayDeckDiff computeThreeWayDiff({
    required List<ParsedDeckEntry> baseEntries,
    required List<DeckCard> localCards,
    required List<ParsedDeckEntry> remoteEntries,
  }) {
    final baseMap = _groupEntriesByKey(baseEntries);
    final remoteMap = _groupEntriesByKey(remoteEntries);
    final localMap = <_NormalizedDeckKey, _CurrentBucket>{};
    for (final card in localCards) {
      final cleanName = card.name.trim();
      if (cleanName.isEmpty || card.quantity <= 0) continue;
      final key = (name: cleanName.toLowerCase(), zone: card.zone);
      final bucket = localMap.putIfAbsent(
        key,
        () => _CurrentBucket(cleanName),
      );
      bucket.totalQty += card.quantity;
      bucket.cards.add(card);
    }

    final allKeys = <_NormalizedDeckKey>{
      ...baseMap.keys,
      ...localMap.keys,
      ...remoteMap.keys,
    };

    final items = <ThreeWayCardDiffItem>[];
    final conflicts = <ThreeWayCardDiffItem>[];
    final localOnly = <ThreeWayCardDiffItem>[];
    final remoteOnly = <ThreeWayCardDiffItem>[];
    var unchangedCount = 0;

    for (final key in allKeys) {
      final baseBucket = baseMap[key];
      final localBucket = localMap[key];
      final remoteBucket = remoteMap[key];

      final baseQty = baseBucket?.totalQty ?? 0;
      final localQty = localBucket?.totalQty ?? 0;
      final remoteQty = remoteBucket?.totalQty ?? 0;

      final localEntry = localBucket == null
          ? null
          : ParsedDeckEntry(
              quantity: localBucket.totalQty,
              name: localBucket.displayName,
              setCode: localBucket.cards.first.setCode,
              collectorNumber: localBucket.cards.first.collectorNumber,
              scryfallId: localBucket.cards.first.scryfallId,
              zone: key.zone,
              category: localBucket.cards.first.categories.isNotEmpty
                  ? localBucket.cards.first.categories.first
                  : null,
              categories: localBucket.cards.first.categories,
            );
      final remoteEntry = remoteBucket?.toMergedEntry();
      final displayName =
          localBucket?.displayName ??
          remoteEntry?.name ??
          baseBucket?.firstEntry.name.trim() ??
          key.name;

      final ThreeWayChangeResolution resolution;
      if (localQty == remoteQty) {
        resolution = ThreeWayChangeResolution.unchanged;
      } else if (localQty == baseQty) {
        resolution = ThreeWayChangeResolution.takeRemote;
      } else if (remoteQty == baseQty) {
        resolution = ThreeWayChangeResolution.takeLocal;
      } else {
        resolution = ThreeWayChangeResolution.conflict;
      }

      final item = ThreeWayCardDiffItem(
        name: displayName,
        zone: key.zone,
        baseQty: baseQty,
        localQty: localQty,
        remoteQty: remoteQty,
        resolution: resolution,
        localEntry: localEntry,
        remoteEntry: remoteEntry,
      );
      items.add(item);

      switch (resolution) {
        case ThreeWayChangeResolution.unchanged:
          unchangedCount += 1;
        case ThreeWayChangeResolution.takeLocal:
          localOnly.add(item);
        case ThreeWayChangeResolution.takeRemote:
          remoteOnly.add(item);
        case ThreeWayChangeResolution.conflict:
          conflicts.add(item);
      }
    }

    int compareItems(ThreeWayCardDiffItem a, ThreeWayCardDiffItem b) {
      final zoneDiff = a.zone.index.compareTo(b.zone.index);
      if (zoneDiff != 0) return zoneDiff;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    }

    items.sort(compareItems);
    conflicts.sort(compareItems);
    localOnly.sort(compareItems);
    remoteOnly.sort(compareItems);

    return ThreeWayDeckDiff(
      items: List<ThreeWayCardDiffItem>.unmodifiable(items),
      conflicts: List<ThreeWayCardDiffItem>.unmodifiable(conflicts),
      localOnlyChanges: List<ThreeWayCardDiffItem>.unmodifiable(localOnly),
      remoteOnlyChanges: List<ThreeWayCardDiffItem>.unmodifiable(remoteOnly),
      unchangedCount: unchangedCount,
    );
  }

  /// Aplica o diff entre [currentCards] e [incomingEntries] no [deck] local,
  /// removendo excluídas, atualizando quantidades alteradas e importando novas cartas.
  static Future<DeckExternalSyncResult> applyExternalSync({
    required CollectionStore store,
    required ScryfallClient api,
    required Deck deck,
    List<DeckCard>? currentCards,
    required List<ParsedDeckEntry> incomingEntries,
    LocalCatalog? catalog,
    DeckSourceLink? sourceLink,
    String? sourceUrl,
    String? sourceName,
    void Function(int completed, int total)? onProgress,
    bool loadCatalogOnFallback = true,
  }) async {
    final deckId = deck.id;
    if (deckId == null) {
      throw ArgumentError('Deck sem ID não pode ser sincronizado.');
    }

    final baseCards = currentCards ?? await store.deckCards(deckId);
    final diff = computeDiff(baseCards, incomingEntries);

    final cardsByKey = <_NormalizedDeckKey, List<DeckCard>>{};
    for (final card in baseCards) {
      final cleanName = card.name.trim();
      if (cleanName.isEmpty) continue;
      final key = (name: cleanName.toLowerCase(), zone: card.zone);
      (cardsByKey[key] ??= []).add(card);
    }

    var removedCount = 0;
    for (final item in diff.removed) {
      final key = (name: item.name.trim().toLowerCase(), zone: item.zone);
      final matching = cardsByKey[key] ?? const <DeckCard>[];
      for (final card in matching) {
        if (card.id != null) {
          await store.removeDeckCard(card.id!);
        }
      }
      if (matching.isNotEmpty) {
        removedCount += 1;
      }
    }

    var updatedCount = 0;
    for (final item in diff.changed) {
      final key = (name: item.name.trim().toLowerCase(), zone: item.zone);
      final matching = cardsByKey[key] ?? const <DeckCard>[];
      if (matching.isEmpty) continue;
      final primary = matching.first;
      if (primary.id != null) {
        await store.updateDeckCard(primary.copyWith(quantity: item.newQty));
      }
      for (final duplicate in matching.skip(1)) {
        if (duplicate.id != null) {
          await store.removeDeckCard(duplicate.id!);
        }
      }
      updatedCount += 1;
    }

    var addedCount = 0;
    var notFoundNames = const <String>[];
    final entriesToAdd = <ParsedDeckEntry>[
      for (final item in diff.added)
        if (item.incomingEntry != null) item.incomingEntry!,
    ];

    final existingLink = sourceLink ?? await loadSourceLink(store, deckId);
    final effectiveSourceName =
        _nonEmptyOrNull(sourceName) ?? _nonEmptyOrNull(existingLink?.source);

    if (entriesToAdd.isNotEmpty) {
      final importResult = await DeckImportService.importEntriesIntoDeck(
        store: store,
        api: api,
        deck: deck,
        entries: entriesToAdd,
        catalog: catalog,
        onProgress: onProgress,
        loadCatalogOnFallback: loadCatalogOnFallback,
        source: effectiveSourceName,
      );
      addedCount = importResult.importedEntries;
      notFoundNames = importResult.notFoundNames;
    }

    DeckSourceLink? persistedLink;
    final effectiveUrl =
        _nonEmptyOrNull(sourceUrl) ?? _nonEmptyOrNull(existingLink?.url);
    if (effectiveUrl != null) {
      persistedLink = DeckSourceLink(
        url: effectiveUrl,
        source: effectiveSourceName ?? inferSourceFromUrl(effectiveUrl),
        lastSyncedAt: DateTime.now().toUtc(),
      );
      await saveSourceLink(store, deckId, persistedLink);
    }

    final refreshedDeck = await store.findDeck(deckId) ?? deck;
    if (diff.hasChanges) {
      final rawSource =
          (persistedLink?.source ?? effectiveSourceName ?? '').trim().toLowerCase();
      final eventSource = rawSource.contains('archidekt')
          ? DeckHistorySource.archidekt
          : (rawSource.isNotEmpty ? rawSource : DeckHistorySource.archidekt);
      await DeckHistoryStore.append(
        store,
        DeckHistoryEvent.create(
          deck: refreshedDeck,
          source: eventSource,
          op: DeckHistoryOp.externalSync,
          summary: diff.summaryLabel(),
          diff: {
            'added': [
              for (final item in diff.added)
                {'name': item.name, 'zone': item.zone.name, 'qty': item.newQty},
            ],
            'removed': [
              for (final item in diff.removed)
                {'name': item.name, 'zone': item.zone.name, 'qty': item.oldQty},
            ],
            'changed': [
              for (final item in diff.changed)
                {
                  'name': item.name,
                  'zone': item.zone.name,
                  'old_qty': item.oldQty,
                  'new_qty': item.newQty,
                },
            ],
            if (notFoundNames.isNotEmpty) 'not_found': notFoundNames,
          },
        ),
      );
    }
    return DeckExternalSyncResult(
      deck: refreshedDeck,
      diff: diff,
      removedCount: removedCount,
      updatedCount: updatedCount,
      addedCount: addedCount,
      notFoundNames: notFoundNames,
      sourceLink: persistedLink,
    );
  }

  /// Exporta as cartas do deck no formato nativo esperado por cada plataforma.
  static String exportDeck(
    List<DeckCard> cards,
    DeckExportPlatform platform,
  ) {
    final commanders = cards
        .where((c) => c.zone == DeckZone.commander)
        .toList(growable: false);
    final mainboard = cards
        .where((c) => c.zone == DeckZone.mainboard)
        .toList(growable: false);
    final sideboard = cards
        .where((c) => c.zone == DeckZone.sideboard)
        .toList(growable: false);
    final maybeboard = cards
        .where((c) => c.zone == DeckZone.maybeboard)
        .toList(growable: false);

    return switch (platform) {
      DeckExportPlatform.archidekt => _exportArchidekt(
        commanders: commanders,
        mainboard: mainboard,
        sideboard: sideboard,
        maybeboard: maybeboard,
      ),
      DeckExportPlatform.moxfield => _exportMoxfield(
        commanders: commanders,
        mainboard: mainboard,
        sideboard: sideboard,
      ),
      DeckExportPlatform.arena => _exportArena(
        commanders: commanders,
        mainboard: mainboard,
        sideboard: sideboard,
      ),
      DeckExportPlatform.mtggoldfish => _exportMtggoldfish(
        commanders: commanders,
        mainboard: mainboard,
        sideboard: sideboard,
      ),
      DeckExportPlatform.ligamagic => _exportLigaMagic(
        commanders: commanders,
        mainboard: mainboard,
        sideboard: sideboard,
      ),
    };
  }

  static String _exportArchidekt({
    required List<DeckCard> commanders,
    required List<DeckCard> mainboard,
    required List<DeckCard> sideboard,
    required List<DeckCard> maybeboard,
  }) {
    String formatLine(DeckCard card) {
      final setPart = card.setCode.isNotEmpty
          ? ' (${card.setCode.toLowerCase()})'
          : '';
      final numPart =
          (card.setCode.isNotEmpty && card.collectorNumber.isNotEmpty)
          ? ' ${card.collectorNumber}'
          : '';
      final category = card.primaryCategory.trim();
      final catPart = category.isNotEmpty ? ' [$category]' : '';
      return '${card.quantity}x ${card.name}$setPart$numPart$catPart';
    }

    final sections = <String>[];
    final primary = [...commanders, ...mainboard];
    if (primary.isNotEmpty) {
      sections.add(primary.map(formatLine).join('\n'));
    }
    if (sideboard.isNotEmpty) {
      sections.add('Sideboard\n${sideboard.map(formatLine).join('\n')}');
    }
    if (maybeboard.isNotEmpty) {
      sections.add('Maybeboard\n${maybeboard.map(formatLine).join('\n')}');
    }
    return sections.join('\n\n');
  }

  static String _exportMoxfield({
    required List<DeckCard> commanders,
    required List<DeckCard> mainboard,
    required List<DeckCard> sideboard,
  }) {
    String formatLine(DeckCard card) {
      final setPart = card.setCode.isNotEmpty
          ? ' (${card.setCode.toUpperCase()})'
          : '';
      final numPart =
          (card.setCode.isNotEmpty && card.collectorNumber.isNotEmpty)
          ? ' ${card.collectorNumber}'
          : '';
      return '${card.quantity} ${card.name}$setPart$numPart';
    }

    final sections = <String>[];
    if (mainboard.isNotEmpty) {
      sections.add(mainboard.map(formatLine).join('\n'));
    }
    if (sideboard.isNotEmpty) {
      sections.add('SIDEBOARD:\n${sideboard.map(formatLine).join('\n')}');
    }
    if (commanders.isNotEmpty) {
      sections.add('COMMANDER:\n${commanders.map(formatLine).join('\n')}');
    }
    return sections.join('\n\n');
  }

  static String _exportArena({
    required List<DeckCard> commanders,
    required List<DeckCard> mainboard,
    required List<DeckCard> sideboard,
  }) {
    String formatLine(DeckCard card) => '${card.quantity} ${card.name}';

    final sections = <String>[];
    if (commanders.isNotEmpty) {
      sections.add('Commander\n${commanders.map(formatLine).join('\n')}');
    }
    if (mainboard.isNotEmpty) {
      sections.add('Deck\n${mainboard.map(formatLine).join('\n')}');
    }
    if (sideboard.isNotEmpty) {
      sections.add('Sideboard\n${sideboard.map(formatLine).join('\n')}');
    }
    return sections.join('\n\n');
  }

  static String _exportMtggoldfish({
    required List<DeckCard> commanders,
    required List<DeckCard> mainboard,
    required List<DeckCard> sideboard,
  }) {
    String formatLine(DeckCard card) => '${card.quantity} ${card.name}';

    final sections = <String>[];
    final primary = [...commanders, ...mainboard];
    if (primary.isNotEmpty) {
      sections.add(primary.map(formatLine).join('\n'));
    }
    if (sideboard.isNotEmpty) {
      sections.add('Sideboard\n${sideboard.map(formatLine).join('\n')}');
    }
    return sections.join('\n\n');
  }

  static String _exportLigaMagic({
    required List<DeckCard> commanders,
    required List<DeckCard> mainboard,
    required List<DeckCard> sideboard,
  }) {
    String formatLine(DeckCard card) => '${card.quantity} ${card.name}';

    final sections = <String>[];
    final primary = [...commanders, ...mainboard];
    if (primary.isNotEmpty) {
      sections.add(primary.map(formatLine).join('\n'));
    }
    if (sideboard.isNotEmpty) {
      sections.add('// Sideboard\n${sideboard.map(formatLine).join('\n')}');
    }
    return sections.join('\n\n');
  }

  /// Monta a URI pública da API v3 do Archidekt para os decks de um usuário.
  static Uri buildArchidektUserDecksUri(
    String username, {
    int pageSize = 30,
  }) {
    final encodedUser = Uri.encodeQueryComponent(username.trim());
    return Uri.parse(
      'https://archidekt.com/api/decks/v3/?ownerUsername=$encodedUser&pageSize=$pageSize',
    );
  }

  /// Monta a URI do proxy Web seguindo o padrão de [DeckUrlImporter].
  static Uri buildProxyUri(Uri targetUri, {String? proxyBaseUrl}) {
    final rawBase = (proxyBaseUrl ?? '').trim().replaceAll(RegExp(r'/+$'), '');
    final base = rawBase.isEmpty
        ? DeckUrlImporter.defaultWebProxyBaseUrl
        : ((!rawBase.startsWith('http://') && !rawBase.startsWith('https://'))
              ? 'http://$rawBase'
              : rawBase);
    return Uri.parse(
      '$base/proxy/deck?url=${Uri.encodeComponent(targetUri.toString())}',
    );
  }

  /// Consulta decks públicos de um usuário no Archidekt (via proxy na Web quando habilitado).
  static Future<List<ExternalProfileDeckSummary>> fetchArchidektUserDecks(
    String username, {
    http.Client? client,
    String? proxyBaseUrl,
    String? authToken,
    @visibleForTesting bool? useWebProxy,
    int pageSize = 100,
  }) async {
    final cleanUser = username.trim();
    if (cleanUser.isEmpty) {
      throw const DeckUrlImportException(
        'Informe o nome de usuário do Archidekt.',
      );
    }

    final targetUri = buildArchidektUserDecksUri(
      cleanUser,
      pageSize: pageSize,
    );
    final enableProxy = useWebProxy ?? kIsWeb;
    final requestUri = enableProxy
        ? buildProxyUri(targetUri, proxyBaseUrl: proxyBaseUrl)
        : targetUri;
    final cleanToken = authToken?.trim() ?? '';
    final headers = enableProxy
        ? <String, String>{
            ..._webProxyHeaders,
            if (cleanToken.isNotEmpty) 'Authorization': 'Bearer $cleanToken',
          }
        : _directHeaders;

    final httpClient = client ?? http.Client();
    try {
      late final http.Response response;
      try {
        response = await httpClient
            .get(requestUri, headers: headers)
            .timeout(_requestTimeout);
      } on TimeoutException {
        throw const DeckUrlImportException(
          'Tempo esgotado ao consultar o perfil do Archidekt.',
        );
      } on http.ClientException catch (err) {
        throw DeckUrlImportException(
          'Não foi possível conectar ao Archidekt (${err.message}).',
        );
      }

      if (response.statusCode == 404) {
        throw const DeckUrlImportException(
          'Usuário não encontrado no Archidekt (404).',
        );
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw DeckUrlImportException(
          'Não foi possível consultar o perfil do Archidekt (${response.statusCode}).',
        );
      }

      final bodyText = utf8.decode(response.bodyBytes, allowMalformed: true);
      return parseArchidektUserDecksJson(bodyText);
    } finally {
      if (client == null) {
        httpClient.close();
      }
    }
  }

  /// Interpreta o JSON paginado de `/api/decks/v3/?ownerUsername=...` do Archidekt.
  static List<ExternalProfileDeckSummary> parseArchidektUserDecksJson(
    String rawJson,
  ) {
    final Object? decoded;
    try {
      decoded = jsonDecode(rawJson);
    } catch (_) {
      throw const DeckUrlImportException(
        'Resposta inválida recebida do Archidekt.',
      );
    }
    if (decoded is! Map) {
      throw const DeckUrlImportException(
        'Formato inesperado recebido do Archidekt.',
      );
    }

    final results = decoded['results'];
    if (results is! List) return const [];

    final summaries = <ExternalProfileDeckSummary>[];
    for (final rawItem in results) {
      if (rawItem is! Map) continue;
      final id = (rawItem['id']?.toString() ?? '').trim();
      if (id.isEmpty) continue;
      final rawName = (rawItem['name'] as String? ?? '').trim();
      final name = rawName.isNotEmpty ? rawName : 'Deck #$id';
      final rawSize =
          (rawItem['size'] as num?)?.toInt() ??
          int.tryParse(rawItem['size']?.toString() ?? '') ??
          0;
      final cardCount = rawSize < 0 ? 0 : rawSize;
      final format =
          _parseArchidektFormat(rawItem['deckFormat'] ?? rawItem['format']) ??
          DeckFormat.casual;
      final rawFeatured = (rawItem['featured'] as String? ?? '').trim();
      final rawUpdatedAt = (rawItem['updatedAt'] as String? ?? '').trim();
      final updatedAt = rawUpdatedAt.isEmpty
          ? null
          : DateTime.tryParse(rawUpdatedAt)?.toUtc();

      summaries.add(
        ExternalProfileDeckSummary(
          id: id,
          name: name,
          url: 'https://archidekt.com/decks/$id',
          format: format,
          cardCount: cardCount,
          featuredImage: rawFeatured.isEmpty ? null : rawFeatured,
          updatedAt: updatedAt,
        ),
      );
    }
    return List<ExternalProfileDeckSummary>.unmodifiable(summaries);
  }

  static DeckFormat? _parseArchidektFormat(Object? rawFormat) {
    final asInt = rawFormat is int
        ? rawFormat
        : (rawFormat is num
              ? rawFormat.toInt()
              : (rawFormat is String ? int.tryParse(rawFormat.trim()) : null));
    if (asInt != null) {
      return switch (asInt) {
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
}
