import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../../core/app_theme.dart';
import '../../core/external_url.dart';
import '../../data/api_cache.dart';
import '../../data/collection_store.dart';
import '../../data/deck_import_service.dart';
import '../../data/local_catalog.dart';
import '../../data/official_images.dart';
import '../../data/scryfall_client.dart';
import '../../data/sync_client.dart';
import '../../data/trade_client.dart';
import '../../domain/card_print.dart';
import '../../domain/collection_card.dart';
import '../../domain/deck.dart';
import '../../domain/deck_categorizer.dart';
import '../../domain/deck_external_sync.dart';
import '../../domain/deck_history_event.dart';
import '../../domain/deck_url_importer.dart';
import '../../domain/edhrec_service.dart';
import '../../domain/external_card_resolver.dart';
import '../../domain/price_service.dart';
import '../../domain/trade_models.dart';
import '../cards/search_screen.dart';
import '../scanner/scanner_screen.dart';
import '../shared/card_widgets.dart';
import 'deck_playtest_sheet.dart';
import 'deck_stats_view.dart';
import 'edhrec_recommendations_tab.dart';
import 'external_drop_zone.dart';
import 'photo_list_scanner_screen.dart';

enum _DeckGroupBy {
  category('Categoria'),
  type('Tipo'),
  cmc('Custo (CMC)'),
  color('Cor'),
  tag('Marcador');

  const _DeckGroupBy(this.label);
  final String label;
}

const _deckSupportedLanguages = [
  'en',
  'pt',
  'es',
  'ja',
  'fr',
  'de',
  'it',
  'ko',
  'ru',
  'zhs',
  'zht',
];

String _deckFinishLabel(CardFinish finish) => switch (finish) {
  CardFinish.nonfoil => 'Comum',
  CardFinish.foil => 'Foil',
  CardFinish.etched => 'Etched foil',
};

String _formatPrintSummary({
  required String setCode,
  required String collectorNumber,
  required String language,
  required CardFinish finish,
}) {
  final setUpper = setCode.trim().toUpperCase();
  final numTrim = collectorNumber.trim();
  final printPart = switch ((setUpper.isNotEmpty, numTrim.isNotEmpty)) {
    (true, true) => '$setUpper #$numTrim',
    (true, false) => setUpper,
    (false, true) => '#$numTrim',
    (false, false) => 'Impressão padrão',
  };
  final langCode = (language.trim().isEmpty ? 'en' : language.trim())
      .toUpperCase();
  return '$printPart • $langCode • ${_deckFinishLabel(finish)}';
}

List<CardFinish> _availableFinishesForNames(
  List<String> names, {
  CardFinish? ensureIncluded,
}) {
  final filtered = names.isEmpty
      ? List<CardFinish>.from(CardFinish.values)
      : [
          for (final finish in CardFinish.values)
            if (names.contains(finish.name)) finish,
        ];
  final base = filtered.isEmpty
      ? List<CardFinish>.from(CardFinish.values)
      : filtered;
  if (ensureIncluded != null && !base.contains(ensureIncluded)) {
    base.add(ensureIncluded);
  }
  return base;
}

CardFinish _coerceFinishForPrint(CardFinish preferred, CardPrint print) {
  final allowed = _availableFinishesForNames(print.finishes);
  if (allowed.contains(preferred)) return preferred;
  if (allowed.contains(CardFinish.nonfoil)) return CardFinish.nonfoil;
  return allowed.first;
}

CardFinish _defaultFinishForPrint(CardPrint print) {
  if (print.finishes.isEmpty || print.finishes.contains('nonfoil')) {
    return CardFinish.nonfoil;
  }
  if (print.finishes.contains('foil')) return CardFinish.foil;
  if (print.finishes.contains('etched')) return CardFinish.etched;
  return CardFinish.nonfoil;
}

class DeckBuilderScreen extends StatefulWidget {
  const DeckBuilderScreen({
    super.key,
    required this.store,
    required this.api,
    required this.initialDeck,
    this.catalog,
    this.initialNotice,
    this.edhrecService,
    this.httpClient,
    this.initialFxRate,
    this.proxyBaseUrl,
  });

  final CollectionStore store;
  final ScryfallClient api;
  final Deck initialDeck;
  final LocalCatalog? catalog;
  final String? initialNotice;
  final EdhrecService? edhrecService;
  final http.Client? httpClient;
  final FxRateSnapshot? initialFxRate;
  final String? proxyBaseUrl;

  @override
  State<DeckBuilderScreen> createState() => _DeckBuilderScreenState();
}

class _DeckBuilderScreenState extends State<DeckBuilderScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 5, vsync: this);
  late Deck _deck = widget.initialDeck;
  late String? _pendingInitialNotice = widget.initialNotice;
  List<DeckCard> _cards = [];
  Map<String, int> _ownedByName = {};
  _DeckGroupBy _groupBy = _DeckGroupBy.category;
  bool _multiCategory = false;
  final TextEditingController _queryController = TextEditingController();
  String _query = '';
  bool _loading = true;
  int _activeCount = 0;
  int _sideboardCount = 0;
  int _maybeboardCount = 0;
  Set<String> _excludedCategories = {};
  final Set<String> _collapsed = {};
  final Map<String, List<_CardGroup>> _zoneGroupsCache = {};
  DeckCard? _inspectedCard;
  bool _inspectorBusy = false;
  FxRateSnapshot? _fxRate;
  double _brlMultiplier = 1.0;
  DisplayCurrency _currency = DisplayCurrency.usd;
  bool _onlyMissing = false;
  bool _visualGridMode = false;
  LigaMagicDeckQuote? _ligaMagicQuote;
  DeckSourceLink? _sourceLink;
  bool _autoLiveSyncAttempted = false;
  Timer? _archidektAutoPushTimer;

  double get _usdToBrl => _fxRate?.usdToBrl ?? PriceService.defaultUsdToBrl;

  List<({DeckCard card, int missing})> get _missingActiveCards {
    final remainingOwned = Map<String, int>.from(_ownedByName);
    final result = <({DeckCard card, int missing})>[];
    for (final card in _cards.where(
      (c) => c.zone == DeckZone.commander || c.zone == DeckZone.mainboard,
    )) {
      final key = card.name.toLowerCase();
      final avail = remainingOwned[key] ?? 0;
      final used = avail >= card.quantity ? card.quantity : avail;
      remainingOwned[key] = avail - used;
      final missing = card.quantity - used;
      if (missing > 0) {
        result.add((card: card, missing: missing));
      }
    }
    return result;
  }

  String? _cardPriceLabel(DeckCard card) {
    final unitUsd = card.unitPriceUsd;
    if (unitUsd == null) return null;
    return PriceService.formatCardPriceSummary(
      unitUsd,
      usdToBrl: _usdToBrl,
      multiplier: _brlMultiplier,
      currency: _currency,
    );
  }

  static String _formatDateBr(DateTime dt) {
    final local = dt.toLocal();
    final dd = local.day.toString().padLeft(2, '0');
    final mm = local.month.toString().padLeft(2, '0');
    final yyyy = local.year.toString();
    return '$dd/$mm/$yyyy';
  }

  String _sourceLinkSubtitle() {
    final link = _sourceLink;
    if (link == null) {
      return 'Vincular Archidekt, Moxfield, MTGGoldfish…';
    }
    if (link.lastSyncedAt != null) {
      return '${link.source} · sincronizado em ${_formatDateBr(link.lastSyncedAt!)}';
    }
    return '${link.source} · ${link.url}';
  }

  Future<void> _openLigaMagicCard(String cardName) async {
    final opened = await openExternalUrl(
      PriceService.ligaMagicCardSearchUrl(cardName),
    );
    if (!opened && mounted) {
      showError(
        context,
        'Não foi possível abrir a LigaMagic no navegador.',
      );
    }
  }

  static String _excludedCacheKey(int deckId) =>
      'mtg-local:deck:$deckId:excluded_categories';

  static ({String primary, List<String> categories}) _resolveCategoriesForZone({
    required DeckCard card,
    required DeckZone nextZone,
    required String currentPrimary,
    required Iterable<String> currentCategories,
  }) {
    final secondary = currentCategories.toSet();
    var primary = currentPrimary;
    if (nextZone == DeckZone.commander) {
      primary = 'Commander';
      secondary.add('Commander');
    } else if (DeckCategorizer.isCommanderCategory(primary)) {
      secondary.removeWhere(DeckCategorizer.isCommanderCategory);
      if (secondary.isNotEmpty) {
        primary = secondary.first;
      } else {
        final fallback = DeckCategorizer.categorize(
          typeLine: card.typeLine,
          oracleText: card.oracleText,
          zone: nextZone,
        );
        primary = fallback.first;
        secondary.addAll(fallback);
      }
    }
    return (
      primary: primary,
      categories: [primary, ...secondary.where((c) => c != primary)],
    );
  }

  static Set<String> _decodeExcludedCategories(String? raw) {
    if (raw == null || raw.trim().isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<String>()
            .map((e) => e.trim().toLowerCase())
            .where((e) => e.isNotEmpty)
            .toSet();
      }
    } catch (_) {}
    return {};
  }

  @override
  void initState() {
    super.initState();
    _fxRate = widget.initialFxRate;
    _load();
    if (widget.initialFxRate == null) {
      unawaited(_loadFxRate());
    }
  }

  Future<void> _loadFxRate() async {
    try {
      final rate = await PriceService.loadUsdToBrlRate(
        widget.store,
        client: widget.httpClient,
      );
      if (!mounted) return;
      setState(() => _fxRate = rate);
    } catch (_) {}
  }

  @override
  void dispose() {
    _archidektAutoPushTimer?.cancel();
    _tabs.dispose();
    _queryController.dispose();
    super.dispose();
  }

  Future<void> _load({bool showSpinner = true}) async {
    if (showSpinner) {
      setState(() => _loading = true);
    }
    try {
      final freshDeck = await widget.store.findDeck(_deck.id!);
      final cards = await widget.store.deckCards(_deck.id!);
      final owned = await widget.store.collectionQuantitiesByName();
      CacheEntry? excludedEntry;
      try {
        excludedEntry = await widget.store.readCache(
          _excludedCacheKey(_deck.id!),
        );
      } catch (_) {}
      var brlMultiplier = _brlMultiplier;
      try {
        brlMultiplier = await PriceService.loadBrlMultiplier(widget.store);
      } catch (_) {}
      var currency = _currency;
      try {
        currency = await PriceService.loadDisplayCurrency(widget.store);
      } catch (_) {}
      LigaMagicDeckQuote? quote = _ligaMagicQuote;
      try {
        if (_deck.id != null) {
          quote = await PriceService.loadLigaMagicQuote(
            widget.store,
            _deck.id!,
          );
        }
      } catch (_) {}
      DeckSourceLink? sourceLink = _sourceLink;
      try {
        if (_deck.id != null) {
          sourceLink = await DeckExternalSync.loadSourceLink(
            widget.store,
            _deck.id!,
          );
        }
      } catch (_) {}
      if (!mounted) return;
      OfficialImages.prefetch(cards.map((c) => c.thumbnailUri));
      DeckCard? syncedInspected;
      final prevInspected = _inspectedCard;
      if (prevInspected != null) {
        if (prevInspected.id != null) {
          syncedInspected = cards
              .where((c) => c.id == prevInspected.id)
              .firstOrNull;
        }
        syncedInspected ??= cards
            .where(
              (c) =>
                  c.scryfallId == prevInspected.scryfallId &&
                  c.zone == prevInspected.zone,
            )
            .firstOrNull;
        syncedInspected ??= cards
            .where((c) => c.scryfallId == prevInspected.scryfallId)
            .firstOrNull;
      }
      setState(() {
        if (freshDeck != null) _deck = freshDeck;
        _cards = cards;
        _ownedByName = owned;
        _excludedCategories = _decodeExcludedCategories(excludedEntry?.body);
        _brlMultiplier = brlMultiplier;
        _currency = currency;
        _ligaMagicQuote = quote;
        _sourceLink = sourceLink;
        _inspectedCard = syncedInspected;
        _applyCardCounts(cards);
        _zoneGroupsCache.clear();
        _loading = false;
      });
      if (!_autoLiveSyncAttempted &&
          sourceLink != null &&
          sourceLink.url.trim().isNotEmpty &&
          _deck.id != null) {
        _autoLiveSyncAttempted = true;
        unawaited(_runAutoLiveSync(sourceLink));
      }
      final notice = _pendingInitialNotice;
      if (notice != null && notice.trim().isNotEmpty) {
        _pendingInitialNotice = null;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(notice)),
            );
          }
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() => _loading = false);
        showError(context, error);
      }
    }
  }

  Future<void> _runAutoLiveSync(DeckSourceLink link) async {
    final url = link.url.trim();
    final deckId = _deck.id;
    if (url.isEmpty || deckId == null) return;
    try {
      final proxyBaseUrl =
          widget.proxyBaseUrl ??
          (kIsWeb
              ? await DeckImportService.resolveProxyBaseUrl(widget.store)
              : null);
      final payload = await DeckUrlImporter.fetchDeckFromUrl(
        url,
        client: widget.httpClient,
        proxyBaseUrl: proxyBaseUrl,
      );
      if (!mounted || payload.entries.isEmpty) return;

      final activeUrl = _sourceLink?.url.trim();
      if (activeUrl == null || activeUrl != url) return;

      final currentCards = _cards;
      final diff = DeckExternalSync.computeDiff(currentCards, payload.entries);
      final sourceName =
          payload.source ??
          (link.source.trim().isNotEmpty
              ? link.source.trim()
              : DeckExternalSync.inferSourceFromUrl(url));

      if (!diff.hasChanges) {
        final updatedLink = link.copyWith(
          url: url,
          source: sourceName,
          lastSyncedAt: DateTime.now().toUtc(),
        );
        await DeckExternalSync.saveSourceLink(
          widget.store,
          deckId,
          updatedLink,
        );
        if (!mounted) return;
        setState(() => _sourceLink = updatedLink);
        return;
      }

      final result = await DeckExternalSync.applyExternalSync(
        store: widget.store,
        api: widget.api,
        deck: _deck,
        currentCards: currentCards,
        incomingEntries: payload.entries,
        catalog: widget.catalog,
        sourceUrl: url,
        sourceName: sourceName,
      );
      if (!mounted) return;
      if (result.sourceLink != null) {
        _sourceLink = result.sourceLink;
      }
      await _load(showSpinner: false);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              'Sincronizado ao vivo com $sourceName: ${result.summaryMessage()}',
            ),
          ),
        );
    } catch (_) {
      // Offline-first: falha silenciosa quando offline ou em erro/timeout de rede.
    }
  }

  Future<void> _recordDeckEvent({
    required String op,
    required String summary,
    Map<String, dynamic> diff = const <String, dynamic>{},
    Deck? deckOverride,
  }) async {
    try {
      await DeckHistoryStore.append(
        widget.store,
        DeckHistoryEvent.create(
          deck: deckOverride ?? _deck,
          source: DeckHistorySource.local,
          op: op,
          summary: summary,
          diff: diff,
        ),
      );
    } catch (_) {
      // Não bloqueia a edição do deck se o log falhar.
    }
    if (op != DeckHistoryOp.externalSync) {
      _scheduleArchidektAutoPush();
    }
  }

  static String? _extractArchidektDeckId(DeckSourceLink link) {
    final explicit = link.remoteDeckId?.trim();
    if (explicit != null && explicit.isNotEmpty) return explicit;
    final match = RegExp(r'archidekt\.com/decks/(\d+)').firstMatch(link.url);
    return match?.group(1);
  }

  void _scheduleArchidektAutoPush() {
    final link = _sourceLink;
    if (link == null) return;
    if (link.syncMode != DeckSyncMode.push &&
        link.syncMode != DeckSyncMode.twoWay) {
      return;
    }
    if (link.source.trim().toLowerCase() != 'archidekt' &&
        !link.url.toLowerCase().contains('archidekt.com')) {
      return;
    }
    _archidektAutoPushTimer?.cancel();
    _archidektAutoPushTimer = Timer(
      const Duration(seconds: 2),
      () => unawaited(_runArchidektAutoPush()),
    );
  }

  Future<void> _runArchidektAutoPush() async {
    if (!mounted) return;
    final link = _sourceLink;
    final deckId = _deck.id;
    if (link == null || deckId == null) return;
    if (link.syncMode != DeckSyncMode.push &&
        link.syncMode != DeckSyncMode.twoWay) {
      return;
    }
    final remoteDeckId = _extractArchidektDeckId(link);
    if (remoteDeckId == null || remoteDeckId.isEmpty) return;

    try {
      final syncClient = SyncClient(
        store: widget.store,
        client: widget.httpClient,
      );
      final session = await syncClient.loadSession();
      if (session == null || !mounted) return;

      final payload = <String, dynamic>{
        'name': _deck.name,
        'format': _deck.format.label,
        'cards': [
          for (final card in _cards)
            {
              'name': card.name,
              'quantity': card.quantity,
              'zone': card.zone.name,
              if (card.scryfallId.isNotEmpty) 'scryfall_id': card.scryfallId,
              if (card.setCode.isNotEmpty) 'set_code': card.setCode,
              if (card.collectorNumber.isNotEmpty)
                'collector_number': card.collectorNumber,
              if (card.categories.isNotEmpty) 'categories': card.categories,
            },
        ],
      };

      await syncClient.pushArchidektDeck(
        session,
        remoteDeckId: remoteDeckId,
        payload: payload,
      );
      if (!mounted) return;

      final now = DateTime.now().toUtc();
      final updatedLink = link.copyWith(
        remoteDeckId: remoteDeckId,
        lastSyncedAt: now,
        remoteUpdatedAt: now,
      );
      await DeckExternalSync.saveSourceLink(widget.store, deckId, updatedLink);
      if (mounted) {
        setState(() => _sourceLink = updatedLink);
      }
      await DeckHistoryStore.append(
        widget.store,
        DeckHistoryEvent.create(
          deck: _deck,
          source: DeckHistorySource.archidekt,
          op: DeckHistoryOp.externalSync,
          summary: 'Deck enviado automaticamente para o Archidekt ($remoteDeckId)',
          diff: {
            'remote_deck_id': remoteDeckId,
            'card_count': _cards.length,
          },
        ),
      );
    } catch (_) {
      // Offline-first: falha silenciosa quando offline ou sem sessão/conexão.
    }
  }

  List<String> get _allCategories {
    final all = {
      ...DeckCategorizer.defaultCategories,
      ..._deck.customCategories,
      for (final card in _cards) ...card.categories,
    }.toList();
    all.sort(
      (a, b) => DeckCategorizer.compareCategories(
        a,
        b,
        customOrder: _deck.customCategories,
      ),
    );
    return all;
  }

  Future<void> _addFromScryfall(DeckZone defaultZone) async {
    final picked = await Navigator.push<CardPrint>(
      context,
      MaterialPageRoute(
        builder: (_) => SearchScreen(
          store: widget.store,
          api: widget.api,
          selectOnly: true,
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final cats = DeckCategorizer.categorize(
      typeLine: picked.typeLine,
      oracleText: picked.oracleText,
      zone: defaultZone,
    );
    await widget.store.addCardToDeck(
      DeckCard(
        deckId: _deck.id!,
        scryfallId: picked.id,
        name: picked.displayName,
        setCode: picked.setCode,
        collectorNumber: picked.collectorNumber,
        language: picked.language.isNotEmpty ? picked.language : 'en',
        finish: _defaultFinishForPrint(picked),
        zone: defaultZone,
        primaryCategory: cats.first,
        categories: cats,
        imageUri: picked.imageUri,
        cardJson: jsonEncode(picked.raw),
      ),
    );
    await _recordDeckEvent(
      op: DeckHistoryOp.addCard,
      summary: '+1 ${picked.displayName}',
      diff: {
        'card': picked.displayName,
        'zone': defaultZone.name,
        'qty': 1,
      },
    );
    await _load();
  }

  Future<void> _addFromCollection(DeckZone defaultZone) async {
    final collectionCards = await widget.store.list();
    if (!mounted) return;
    if (collectionCards.isEmpty) {
      showError(context, 'Sua coleção ainda está vazia.');
      return;
    }
    var search = '';
    final chosen = await showModalBottomSheet<CollectionCard>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          final lowerSearch = search.trim().toLowerCase();
          final filtered = lowerSearch.isEmpty
              ? collectionCards
              : collectionCards
                    .where((c) => c.name.toLowerCase().contains(lowerSearch))
                    .toList();
          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.8,
              ),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: TextField(
                      decoration: const InputDecoration(
                        labelText: 'Buscar na minha coleção',
                        prefixIcon: Icon(Icons.search),
                      ),
                      onChanged: (v) => update(() => search = v),
                    ),
                  ),
                  Expanded(
                    child: ListView.builder(
                      itemCount: filtered.length,
                      itemBuilder: (context, i) {
                        final card = filtered[i];
                        return ListTile(
                          leading: CardPicture(card.thumbnailUri, width: 38),
                          title: Text(card.name),
                          subtitle: Text(
                            '${card.setCode.toUpperCase()} · ${card.quantity}× na coleção',
                          ),
                          onTap: () => Navigator.pop(context, card),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (chosen == null || !mounted) return;
    final oracleText =
        chosen.metadata['oracle_text'] as String? ??
        (chosen.metadata['card_faces'] as List? ?? [])
            .map((f) => f['oracle_text'] as String? ?? '')
            .join('\n');
    final cats = DeckCategorizer.categorize(
      typeLine: chosen.typeLine,
      oracleText: oracleText,
      zone: defaultZone,
    );
    await widget.store.addCardToDeck(
      DeckCard(
        deckId: _deck.id!,
        scryfallId: chosen.scryfallId,
        name: chosen.name,
        setCode: chosen.setCode,
        collectorNumber: chosen.collectorNumber,
        language: chosen.language,
        finish: chosen.finish,
        zone: defaultZone,
        primaryCategory: cats.first,
        categories: cats,
        imageUri: chosen.imageUri,
        cardJson: chosen.cardJson,
      ),
    );
    await _recordDeckEvent(
      op: DeckHistoryOp.addCard,
      summary: '+1 ${chosen.name}',
      diff: {
        'card': chosen.name,
        'zone': defaultZone.name,
        'qty': 1,
      },
    );
    await _load();
  }

  DeckZone get _currentTabZone => switch (_tabs.index) {
    1 => DeckZone.sideboard,
    2 => DeckZone.maybeboard,
    _ => DeckZone.mainboard,
  };

  Future<List<DeckCard>> _quickAddCard(
    CardPrint picked,
    DeckZone targetZone,
  ) async {
    final cats = DeckCategorizer.categorize(
      typeLine: picked.typeLine,
      oracleText: picked.oracleText,
      zone: targetZone,
    );
    await widget.store.addCardToDeck(
      DeckCard(
        deckId: _deck.id!,
        scryfallId: picked.id,
        name: picked.displayName,
        setCode: picked.setCode,
        collectorNumber: picked.collectorNumber,
        language: picked.language.isNotEmpty ? picked.language : 'en',
        finish: _defaultFinishForPrint(picked),
        zone: targetZone,
        primaryCategory: cats.first,
        categories: cats,
        imageUri: picked.imageUri,
        cardJson: jsonEncode(picked.raw),
      ),
    );
    await _recordDeckEvent(
      op: DeckHistoryOp.addCard,
      summary: '+1 ${picked.displayName}',
      diff: {
        'card': picked.displayName,
        'zone': targetZone.name,
        'qty': 1,
      },
    );
    await _load(showSpinner: false);
    return _cards;
  }

  Future<void> _openQuickAddSheet(DeckZone targetZone) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _QuickAddSheet(
        key: const Key('deck-quick-add-sheet'),
        targetZone: targetZone,
        initialDeckCards: _cards,
        api: widget.api,
        store: widget.store,
        catalog: widget.catalog,
        usdToBrl: _usdToBrl,
        brlMultiplier: _brlMultiplier,
        currency: _currency,
        onAddCard: (card) => _quickAddCard(card, targetZone),
      ),
    );
  }

  Future<void> _showAddMenu() async {
    final currentZone = _currentTabZone;
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              key: const Key('deck-add-menu-quick-add'),
              leading: const Icon(
                Icons.playlist_add_rounded,
                color: AppTheme.accent,
              ),
              title: const Text('Adição rápida contínua (Quick Add)'),
              subtitle: Text(
                'Busque e adicione várias cartas seguidas sem sair da tela (${currentZone.label})',
              ),
              onTap: () => Navigator.pop(context, 'quick_add'),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.search),
              title: const Text('Buscar carta no Scryfall'),
              subtitle: Text('Adicionar em ${currentZone.label}'),
              onTap: () => Navigator.pop(context, 'scryfall'),
            ),
            ListTile(
              leading: const Icon(Icons.collections_bookmark_outlined),
              title: const Text('Escolher da Minha Coleção'),
              subtitle: Text('Adicionar em ${currentZone.label}'),
              onTap: () => Navigator.pop(context, 'collection'),
            ),
            ListTile(
              leading: const Icon(Icons.link),
              title: const Text('Colar link (EDHREC / Scryfall / LigaMagic)'),
              subtitle: Text('Reconhece e adiciona em ${currentZone.label}'),
              onTap: () => Navigator.pop(context, 'paste_link'),
            ),
            if (!kIsWeb)
              ListTile(
                leading: const Icon(Icons.bolt_rounded),
                title: const Text('Escanear cartas físicas (Scanner)'),
                subtitle: Text('Reconhecer pela câmera e adicionar em ${currentZone.label}'),
                onTap: () => Navigator.pop(context, 'scan_cards'),
              ),
            ListTile(
              leading: const Icon(Icons.document_scanner_outlined),
              title: const Text('Escanear lista por foto (OCR)'),
              subtitle: Text('Fotografar lista impressa para ${currentZone.label}'),
              onTap: () => Navigator.pop(context, 'photo_list'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'quick_add') {
      await _openQuickAddSheet(currentZone);
    } else if (action == 'scryfall') {
      await _addFromScryfall(currentZone);
    } else if (action == 'collection') {
      await _addFromCollection(currentZone);
    } else if (action == 'paste_link') {
      final clip = await Clipboard.getData(Clipboard.kTextPlain);
      if (clip?.text != null && clip!.text!.trim().isNotEmpty) {
        await _handleExternalPayload(clip.text!, zone: currentZone);
      } else if (mounted) {
        showError(context, 'Área de transferência vazia.');
      }
    } else if (action == 'scan_cards') {
      await Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => ScannerScreen(
            store: widget.store,
            api: widget.api,
            quick: true,
            targetDeckId: _deck.id,
            targetDeckName: _deck.name,
            targetDeckZone: currentZone,
          ),
        ),
      );
      if (mounted) await _load();
    } else if (action == 'photo_list') {
      final entries = await Navigator.push<List<ParsedDeckEntry>>(
        context,
        MaterialPageRoute(builder: (_) => const PhotoListScannerScreen()),
      );
      if (entries != null && entries.isNotEmpty && mounted) {
        await _importParsedEntries(entries, overrideZone: currentZone);
      }
    }
  }

  Future<void> _importParsedEntries(
    List<ParsedDeckEntry> entries, {
    DeckZone? overrideZone,
  }) async {
    setState(() => _loading = true);
    try {
      final result = await DeckImportService.importEntriesIntoDeck(
        store: widget.store,
        api: widget.api,
        deck: _deck,
        entries: entries,
        catalog: widget.catalog,
        overrideZone: overrideZone,
      );
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(result.summaryMessage())));
      }
    } catch (error) {
      await _load();
      if (mounted) showError(context, error);
    }
  }

  Future<void> _handleExternalPayload(
    String payload, {
    DeckZone? zone,
  }) async {
    final ref = ExternalCardResolver.parse(payload);
    if (ref == null) {
      if (mounted) {
        showError(
          context,
          'Link ou texto não reconhecido. Use links do Scryfall, EDHREC ou LigaMagic.',
        );
      }
      return;
    }
    final targetZone =
        zone ??
        switch (_tabs.index) {
          1 => DeckZone.sideboard,
          2 => DeckZone.maybeboard,
          _ => DeckZone.mainboard,
        };
    try {
      CardPrint? card;
      if (ref.scryfallId != null) {
        card = (await widget.api.cardById(ref.scryfallId!)).value;
      }
      if (card == null) {
        final primaryRes = await widget.api.searchPrints(ref.scryfallQuery);
        card = primaryRes.value.firstOrNull;
        if (card == null && ref.fallbackName != null) {
          final fallbackRes = await widget.api.searchPrints(
            '!"${ref.fallbackName}"',
          );
          card = fallbackRes.value.firstOrNull;
        }
      }
      if (card == null) {
        if (mounted) {
          showError(context, 'Carta não encontrada no Scryfall.');
        }
        return;
      }
      final cats = DeckCategorizer.categorize(
        typeLine: card.typeLine,
        oracleText: card.oracleText,
        zone: targetZone,
      );
      await widget.store.addCardToDeck(
        DeckCard(
          deckId: _deck.id!,
          scryfallId: card.id,
          name: card.displayName,
          setCode: card.setCode,
          collectorNumber: card.collectorNumber,
          language: card.language.isNotEmpty ? card.language : 'en',
          finish: _defaultFinishForPrint(card),
          zone: targetZone,
          primaryCategory: cats.first,
          categories: cats,
          imageUri: card.imageUri,
          cardJson: jsonEncode(card.raw),
        ),
      );
      await _recordDeckEvent(
        op: DeckHistoryOp.addCard,
        summary: '+1 ${card.displayName}',
        diff: {
          'card': card.displayName,
          'zone': targetZone.name,
          'qty': 1,
        },
      );
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${card.displayName} adicionada via ${ref.source} (${cats.first}).',
            ),
          ),
        );
      }
    } catch (error) {
      if (mounted) showError(context, error);
    }
  }

  Future<void> _editCard(DeckCard initial) async {
    var card = initial;
    var zone = card.zone;
    var primary = card.primaryCategory;
    final secondary = card.categories.toSet();
    var colorTag = card.colorTag;
    var language = card.language;
    var finish = card.finish;
    final noteController = TextEditingController(text: card.note);
    var busy = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          final categories = _allCategories;
          final rawFinishes = card.metadata['finishes'];
          final finishNames = rawFinishes is List
              ? rawFinishes.whereType<String>().toList()
              : const <String>[];
          final availableFinishes = _availableFinishesForNames(
            finishNames,
            ensureIncluded: finish,
          );
          final languageOptions = [
            ..._deckSupportedLanguages,
            if (!_deckSupportedLanguages.contains(language)) language,
          ];

          Future<void> addCustomCategory() async {
            final created = await showDialog<String>(
              context: context,
              builder: (_) => const _CategoryNameDialog(
                title: 'Nova categoria',
                labelText: 'Ex: Blink, Sacrifício, Tokens',
                confirmLabel: 'Criar',
              ),
            );
            if (created != null && created.isNotEmpty) {
              final updatedDeck = await widget.store.createDeckCategory(
                _deck.id!,
                created,
              );
              _deck = updatedDeck;
              update(() {
                primary = created;
                secondary.add(created);
              });
            }
          }

          Future<void> chooseExactPrint() async {
            if (busy) return;
            final picked = await Navigator.push<_PickedDeckPrint>(
              context,
              MaterialPageRoute(
                builder: (_) => _DeckPrintPickerScreen(
                  api: widget.api,
                  store: widget.store,
                  card: card,
                  initialLanguage: language,
                  initialFinish: finish,
                ),
              ),
            );
            if (picked == null || !context.mounted) return;
            update(() => busy = true);
            try {
              final persisted = await widget.store.updateDeckCardPrint(
                card.id!,
                print: picked.print,
                language: picked.language,
                finish: picked.finish,
              );
              if (!context.mounted) return;
              if (_inspectedCard != null && _isSameDeckCard(_inspectedCard!, card)) {
                _inspectedCard = persisted;
              }
              update(() {
                card = persisted;
                language = persisted.language;
                finish = persisted.finish;
                busy = false;
              });
            } catch (error) {
              if (!context.mounted) return;
              update(() => busy = false);
              showError(context, error);
            }
          }

          Future<void> saveAndClose() async {
            if (busy) return;
            update(() => busy = true);
            try {
              final updated = card.copyWith(
                zone: zone,
                primaryCategory: primary,
                categories: [primary, ...secondary.where((c) => c != primary)],
                colorTag: colorTag,
                language: language,
                finish: finish,
                note: noteController.text.trim(),
              );
              await widget.store.updateDeckCard(updated);
              if (zone != card.zone) {
                await _recordDeckEvent(
                  op: DeckHistoryOp.changeZone,
                  summary: '${card.name}: ${card.zone.name} -> ${zone.name}',
                  diff: {
                    'card': card.name,
                    'from_zone': card.zone.name,
                    'to_zone': zone.name,
                    'qty': card.quantity,
                  },
                );
              }
              if (context.mounted) Navigator.pop(context);
            } catch (error) {
              if (context.mounted) {
                update(() => busy = false);
                showError(context, error);
              }
            }
          }

          return SafeArea(
            child: Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.viewInsetsOf(context).bottom,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * 0.85,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ZoomableCardPicture(
                          name: card.name,
                          thumbnailUri: card.imageUri ?? card.thumbnailUri,
                          imageUri: card.imageUri ?? card.thumbnailUri,
                          backImageUri: extractBackImageUri(card.cardJson),
                          subtitle:
                              '${card.setCode.toUpperCase()} · #${card.collectorNumber}',
                          priceLabel: _cardPriceLabel(card),
                          width: 92,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                card.name,
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              if (card.typeLine.isNotEmpty)
                                Text(
                                  card.typeLine,
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(color: AppTheme.muted),
                                ),
                              const SizedBox(height: 4),
                              Text(
                                _formatPrintSummary(
                                  setCode: card.setCode,
                                  collectorNumber: card.collectorNumber,
                                  language: language,
                                  finish: finish,
                                ),
                                style: Theme.of(context).textTheme.labelMedium
                                    ?.copyWith(
                                      color: AppTheme.accent,
                                      fontWeight: FontWeight.w600,
                                    ),
                              ),
                              const SizedBox(height: 6),
                              Row(
                                children: [
                                  IconButton(
                                    onPressed: busy
                                        ? null
                                        : () async {
                                            final next = card.quantity - 1;
                                            await widget.store
                                                .setDeckCardQuantity(
                                                  card.id!,
                                                  next,
                                                );
                                            if (next == 0 && context.mounted) {
                                              Navigator.pop(context);
                                              return;
                                            }
                                            update(
                                              () => card = card.copyWith(
                                                quantity: next,
                                              ),
                                            );
                                          },
                                    icon: const Icon(Icons.remove_circle_outline),
                                  ),
                                  Text('${card.quantity}×'),
                                  IconButton(
                                    onPressed: busy
                                        ? null
                                        : () async {
                                            final next = card.quantity + 1;
                                            await widget.store
                                                .setDeckCardQuantity(
                                                  card.id!,
                                                  next,
                                                );
                                            update(
                                              () => card = card.copyWith(
                                                quantity: next,
                                              ),
                                            );
                                          },
                                    icon: const Icon(Icons.add_circle_outline),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          PriceService.formatCardPriceSummary(
                            card.unitPriceUsd,
                            usdToBrl: _usdToBrl,
                            multiplier: _brlMultiplier,
                            currency: _currency,
                          ),
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: card.unitPriceUsd != null
                                ? AppTheme.accent
                                : AppTheme.muted,
                            fontWeight: card.unitPriceUsd != null
                                ? FontWeight.w600
                                : FontWeight.normal,
                          ),
                        ),
                        OutlinedButton.icon(
                          key: const Key('edit-card-open-ligamagic'),
                          onPressed: () => _openLigaMagicCard(card.name),
                          style: OutlinedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          icon: const Icon(Icons.open_in_new, size: 16),
                          label: const Text('Ver na LigaMagic'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: busy ? null : chooseExactPrint,
                      icon: const Icon(Icons.style_outlined, size: 18),
                      label: const Text('Escolher impressão exata'),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      key: ValueKey('edit_card_lang_$language'),
                      initialValue: language,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Idioma',
                        isDense: true,
                      ),
                      items: [
                        for (final code in languageOptions)
                          DropdownMenuItem(
                            value: code,
                            child: Text(languageLabel(code)),
                          ),
                      ],
                      onChanged: busy
                          ? null
                          : (v) {
                              if (v != null) update(() => language = v);
                            },
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Acabamento',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final option in availableFinishes)
                          ChoiceChip(
                            label: Text(_deckFinishLabel(option)),
                            selected: finish == option,
                            onSelected: busy
                                ? null
                                : (_) => update(() => finish = option),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Zona',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final option in const [
                          (DeckZone.mainboard, 'Deck'),
                          (DeckZone.sideboard, 'Sideboard (não conta)'),
                          (DeckZone.maybeboard, 'Maybeboard (não conta)'),
                          (DeckZone.commander, 'Comandante'),
                        ])
                          ChoiceChip(
                            key: ValueKey('edit_card_zone_${option.$1.name}'),
                            label: Text(option.$2),
                            selected: zone == option.$1,
                            onSelected: busy
                                ? null
                                : (_) => update(() {
                                      final nextZone = option.$1;
                                      zone = nextZone;
                                      final resolved = _resolveCategoriesForZone(
                                        card: card,
                                        nextZone: nextZone,
                                        currentPrimary: primary,
                                        currentCategories: secondary,
                                      );
                                      primary = resolved.primary;
                                      secondary
                                        ..clear()
                                        ..addAll(resolved.categories);
                                    }),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      zone == DeckZone.commander || zone == DeckZone.mainboard
                          ? 'Conta na lista principal (${_deck.format.targetSize} cartas)'
                          : 'Fora da contagem principal (${zone.label})',
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(color: AppTheme.muted),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            key: ValueKey(
                              'edit_card_primary_${primary}_${categories.length}',
                            ),
                            initialValue: categories.contains(primary)
                                ? primary
                                : categories.first,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Categoria principal (Archidekt)',
                            ),
                            items: categories
                                .map(
                                  (c) => DropdownMenuItem(
                                    value: c,
                                    child: Text(c),
                                  ),
                                )
                                .toList(),
                            onChanged: (v) => update(() {
                              primary = v!;
                              secondary.add(primary);
                            }),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Nova categoria customizada',
                          onPressed: addCustomCategory,
                          icon: const Icon(Icons.create_new_folder_outlined),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Categorias secundárias (visão múltipla)',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final cat in categories)
                          FilterChip(
                            label: Text(cat),
                            selected: cat == primary || secondary.contains(cat),
                            onSelected: cat == primary
                                ? null
                                : (selected) => update(() {
                                    if (selected) {
                                      secondary.add(cat);
                                    } else {
                                      secondary.remove(cat);
                                    }
                                  }),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Marcador visual (Color Tag)',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final tag in DeckCardTag.values)
                          ChoiceChip(
                            avatar: tag == DeckCardTag.none
                                ? null
                                : CircleAvatar(
                                    backgroundColor: Color(tag.colorValue),
                                    radius: 6,
                                  ),
                            label: Text(tag.label),
                            selected: colorTag == tag,
                            onSelected: (_) => update(() => colorTag = tag),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: noteController,
                      decoration: const InputDecoration(
                        labelText: 'Nota pessoal (opcional)',
                      ),
                    ),
                          ],
                        ),
                      ),
                    ),
                    Container(
                      decoration: BoxDecoration(
                        border: Border(
                          top: BorderSide(
                            color: Colors.white.withValues(alpha: 0.08),
                          ),
                        ),
                      ),
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                      child: Row(
                        children: [
                          TextButton.icon(
                            onPressed: busy
                                ? null
                                : () async {
                                    await widget.store.removeDeckCard(card.id!);
                                    await _recordDeckEvent(
                                      op: DeckHistoryOp.removeCard,
                                      summary: '-${card.quantity} ${card.name}',
                                      diff: {
                                        'card': card.name,
                                        'zone': card.zone.name,
                                        'qty': card.quantity,
                                      },
                                    );
                                    if (context.mounted) Navigator.pop(context);
                                  },
                            icon: const Icon(Icons.delete_outline),
                            label: const Text('Remover'),
                          ),
                          const Spacer(),
                          FilledButton(
                            onPressed: busy ? null : saveAndClose,
                            child: const Text('Salvar'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    noteController.dispose();
    if (mounted) await _load();
  }

  Future<void> _editDeckMeta() async {
    final name = TextEditingController(text: _deck.name);
    final desc = TextEditingController(text: _deck.description);
    var format = _deck.format;
    final tags = _deck.tags.toSet();

    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('Configurações do Deck'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: name,
                  decoration: const InputDecoration(labelText: 'Nome do deck'),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<DeckFormat>(
                  initialValue: format,
                  decoration: const InputDecoration(labelText: 'Formato'),
                  items: DeckFormat.values
                      .map(
                        (f) => DropdownMenuItem(value: f, child: Text(f.label)),
                      )
                      .toList(),
                  onChanged: (v) => update(() => format = v!),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: desc,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Descrição / Estratégia',
                  ),
                ),
                const SizedBox(height: 12),
                const Text('Tags do deck'),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final t in Deck.suggestedTags)
                      FilterChip(
                        label: Text(t),
                        selected: tags.contains(t),
                        onSelected: (selected) => update(() {
                          if (selected) {
                            tags.add(t);
                          } else {
                            tags.remove(t);
                          }
                        }),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                OutlinedButton.icon(
                  onPressed: () async {
                    await _manageCategories();
                  },
                  icon: const Icon(Icons.category_outlined),
                  label: const Text('Gerenciar categorias'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () {
                if (name.text.trim().isEmpty) return;
                Navigator.pop(context, true);
              },
              child: const Text('Salvar'),
            ),
          ],
        ),
      ),
    );
    if (saved == true) {
      final latest = await widget.store.findDeck(_deck.id!) ?? _deck;
      final next = latest.copyWith(
        name: name.text.trim(),
        format: format,
        description: desc.text.trim(),
        tags: tags.toList(),
      );
      await widget.store.updateDeck(next);
      if (latest.name.trim() != next.name.trim()) {
        await _recordDeckEvent(
          deckOverride: next,
          op: DeckHistoryOp.rename,
          summary: '${latest.name.trim()} -> ${next.name.trim()}',
          diff: {
            'old_name': latest.name.trim(),
            'new_name': next.name.trim(),
          },
        );
      }
      await _load();
    }
    name.dispose();
    desc.dispose();
  }

  Future<void> _manageCategories() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => _CategoryManagerSheet(
        store: widget.store,
        initialDeck: _deck,
        initialCards: _cards,
        initialExcludedCategories: _excludedCategories,
        onChanged: _load,
      ),
    );
  }

  Future<void> _sendMissingToWant() async {
    final missingList = _missingActiveCards;
    if (missingList.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Você já possui todas as cartas deste deck na coleção!'),
          ),
        );
      return;
    }
    final tradeClient = TradeClient(
      store: widget.store,
      client: widget.httpClient,
    );
    final session = await SyncClient(
      store: widget.store,
      client: widget.httpClient,
    ).loadSession();
    final binder = await tradeClient.loadLocalBinder();
    final nextWant = List<TradeItem>.from(binder.want);
    var addedOrUpdated = 0;
    for (final entry in missingList) {
      final idx = nextWant.indexWhere(
        (w) => w.name.toLowerCase() == entry.card.name.toLowerCase(),
      );
      if (idx >= 0) {
        if (entry.missing > nextWant[idx].quantity) {
          nextWant[idx] = nextWant[idx].copyWith(quantity: entry.missing);
          addedOrUpdated++;
        }
      } else {
        nextWant.add(
          TradeItem(
            id: 'want-deck-${_deck.id ?? 0}-${entry.card.scryfallId}-${nextWant.length}',
            scryfallId: entry.card.scryfallId,
            name: entry.card.name,
            setCode: entry.card.setCode,
            collectorNumber: entry.card.collectorNumber,
            language: entry.card.language,
            finish: entry.card.finish,
            quantity: entry.missing,
            unitPriceUsd: entry.card.unitPriceUsd,
            imageUri: entry.card.thumbnailUri ?? entry.card.imageUri,
            note: 'Deck: ${_deck.name}',
          ),
        );
        addedOrUpdated++;
      }
    }
    if (addedOrUpdated > 0) {
      try {
        await tradeClient.saveMyBinder(
          binder.copyWith(want: nextWant),
          session: session,
        );
      } catch (_) {}
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            addedOrUpdated > 0
                ? '$addedOrUpdated cartas faltantes enviadas para o seu Want!'
                : 'As cartas faltantes já estão no seu Want.',
          ),
        ),
      );
  }

  Future<void> _importOrExport() async {
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.85,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  key: const Key('deck-sync-external-action'),
                  leading: const Icon(Icons.sync),
                  title: const Text('Sincronizar com URL externa'),
                  subtitle: Text(_sourceLinkSubtitle()),
                  onTap: () => Navigator.pop(context, 'sync_external'),
                ),
                ListTile(
                  leading: const Icon(Icons.paste),
                  title: const Text('Importar lista (Texto ou CSV)'),
                  subtitle: const Text(
                    'LigaMagic, ManaBox, Archidekt, Moxfield e MTGA',
                  ),
                  onTap: () => Navigator.pop(context, 'import'),
                ),
                ListTile(
                  leading: const Icon(Icons.link),
                  title: const Text('Importar por link (URL)'),
                  subtitle: const Text(
                    'Archidekt, Moxfield, MTGGoldfish, TappedOut, Deckstats e LigaMagic',
                  ),
                  onTap: () => Navigator.pop(context, 'import_url'),
                ),
                ListTile(
                  key: const Key('deck-export-platform-action'),
                  leading: const Icon(Icons.ios_share),
                  title: const Text('Exportar para plataforma'),
                  subtitle: const Text(
                    'Archidekt, Moxfield, MTG Arena, MTGGoldfish e LigaMagic',
                  ),
                  onTap: () => Navigator.pop(context, 'export_platform'),
                ),
                ListTile(
                  key: const Key('deck-sheet-send-missing-want'),
                  leading: const Icon(Icons.swap_horiz_rounded),
                  title: const Text('Enviar faltantes para o Want (Trocas)'),
                  subtitle: const Text(
                    'Adiciona cartas que você ainda não tem na coleção à sua lista Want',
                  ),
                  onTap: () => Navigator.pop(context, 'send_missing_want'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'send_missing_want') {
      await _sendMissingToWant();
      return;
    }
    if (action == 'sync_external') {
      await _openExternalSyncDialog();
      return;
    }
    if (action == 'export_platform') {
      await _openPlatformExportDialog();
      return;
    }
    if (action == 'import_url') {
      final urlController = TextEditingController();
      final url = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Importar deck por link'),
          content: TextField(
            controller: urlController,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'URL do deck',
              hintText: 'https://moxfield.com/decks/... ou archidekt.com/decks/...',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, urlController.text.trim()),
              child: const Text('Importar'),
            ),
          ],
        ),
      );
      urlController.dispose();
      if (url == null || url.isEmpty || !mounted) return;
      try {
        setState(() => _loading = true);
        final proxyBaseUrl =
            widget.proxyBaseUrl ??
            (kIsWeb
                ? await DeckImportService.resolveProxyBaseUrl(widget.store)
                : null);
        final payload = await DeckUrlImporter.fetchDeckFromUrl(
          url,
          client: widget.httpClient,
          proxyBaseUrl: proxyBaseUrl,
        );
        if (payload.entries.isEmpty) {
          if (mounted) {
            setState(() => _loading = false);
            showError(context, 'Nenhuma carta encontrada neste link.');
          }
          return;
        }
        if (_deck.id != null) {
          await DeckExternalSync.saveSourceLink(
            widget.store,
            _deck.id!,
            DeckSourceLink(
              url: url,
              source:
                  payload.source ?? DeckExternalSync.inferSourceFromUrl(url),
              lastSyncedAt: DateTime.now().toUtc(),
            ),
          );
        }
        await _importParsedEntries(payload.entries);
      } catch (error) {
        if (mounted) {
          setState(() => _loading = false);
          showError(context, error);
        }
      }
      return;
    }

    final controller = TextEditingController();
    final submitted = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Importar decklist'),
        content: SizedBox(
          width: 420,
          child: TextField(
            controller: controller,
            maxLines: 10,
            decoration: const InputDecoration(
              hintText:
                  'Cole texto ou CSV do LigaMagic, ManaBox, Archidekt ou Moxfield.\n\nExemplo:\n// Commander\n1 Atraxa, Praetors\' Voice\n1 Sol Ring (CMM) 410 [Ramp]\n1 [M11] Lightning Bolt',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Importar'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (submitted == null || submitted.trim().isEmpty || !mounted) return;

    if (DeckUrlImporter.looksLikeUrl(submitted)) {
      try {
        setState(() => _loading = true);
        final proxyBaseUrl =
            widget.proxyBaseUrl ??
            (kIsWeb
                ? await DeckImportService.resolveProxyBaseUrl(widget.store)
                : null);
        final payload = await DeckUrlImporter.fetchDeckFromUrl(
          submitted.trim(),
          client: widget.httpClient,
          proxyBaseUrl: proxyBaseUrl,
        );
        if (payload.entries.isEmpty) {
          if (mounted) {
            setState(() => _loading = false);
            showError(context, 'Nenhuma carta encontrada neste link.');
          }
          return;
        }
        await _importParsedEntries(payload.entries);
      } catch (error) {
        if (mounted) {
          setState(() => _loading = false);
          showError(context, error);
        }
      }
      return;
    }

    final entries = DeckListCodec.parse(submitted);
    if (entries.isEmpty) {
      showError(context, 'Nenhuma carta válida encontrada no texto.');
      return;
    }

    await _importParsedEntries(entries);
  }

  Future<void> _openExternalSyncDialog() async {
    final result = await showDialog<_ExternalSyncDialogOutcome>(
      context: context,
      builder: (_) => _ExternalSyncDialog(
        store: widget.store,
        api: widget.api,
        deck: _deck,
        currentCards: _cards,
        initialLink: _sourceLink,
        catalog: widget.catalog,
        httpClient: widget.httpClient,
        proxyBaseUrl: widget.proxyBaseUrl,
      ),
    );
    if (!mounted || result == null) return;
    if (result.unlinked) {
      setState(() => _sourceLink = null);
      await _load(showSpinner: false);
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(content: Text('Vínculo com URL externa removido.')),
          );
      }
      return;
    }
    if (result.syncResult != null) {
      setState(
        () => _sourceLink = result.updatedLink ?? result.syncResult!.sourceLink,
      );
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(content: Text(result.syncResult!.summaryMessage())),
          );
      }
    } else if (result.updatedLink != null) {
      setState(() => _sourceLink = result.updatedLink);
    }
  }

  Future<void> _openPlatformExportDialog() async {
    final copiedLabel = await showDialog<String>(
      context: context,
      builder: (_) => _PlatformExportDialog(cards: _cards),
    );
    if (!mounted || copiedLabel == null) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            'Lista ($copiedLabel) copiada para a área de transferência.',
          ),
        ),
      );
  }

  void _setGroupBy(_DeckGroupBy next) {
    if (_groupBy == next) return;
    setState(() {
      _groupBy = next;
      _zoneGroupsCache.clear();
    });
  }

  void _setMultiCategory(bool next) {
    if (_multiCategory == next) return;
    setState(() {
      _multiCategory = next;
      _zoneGroupsCache.clear();
    });
  }

  void _applyCardCounts(List<DeckCard> cards) {
    _activeCount = cards
        .where(
          (c) => c.zone == DeckZone.commander || c.zone == DeckZone.mainboard,
        )
        .fold<int>(0, (s, c) => s + c.quantity);
    _sideboardCount = cards
        .where((c) => c.zone == DeckZone.sideboard)
        .fold<int>(0, (s, c) => s + c.quantity);
    _maybeboardCount = cards
        .where((c) => c.zone == DeckZone.maybeboard)
        .fold<int>(0, (s, c) => s + c.quantity);
  }

  void _setQuery(String next) {
    if (_query == next) return;
    setState(() {
      _query = next;
      _zoneGroupsCache.clear();
    });
  }

  void _clearQuery() {
    _queryController.clear();
    _setQuery('');
  }

  List<_CardGroup> _groupsForZones(List<DeckZone> zones) {
    final key = zones.map((z) => z.index).join(',');
    final cached = _zoneGroupsCache[key];
    if (cached != null) return cached;

    final isNonCountingZone = !zones.any(
      (z) => z == DeckZone.commander || z == DeckZone.mainboard,
    );
    final lowerQuery = _query.trim().toLowerCase();
    final zoneCards = <DeckCard>[];
    for (final card in _cards) {
      if (!zones.contains(card.zone)) continue;
      if (lowerQuery.isNotEmpty &&
          !card.name.toLowerCase().contains(lowerQuery)) {
        continue;
      }
      if (_onlyMissing &&
          !isNonCountingZone &&
          (_ownedByName[card.name.toLowerCase()] ?? 0) >= card.quantity) {
        continue;
      }
      zoneCards.add(card);
    }
    final computed = _groupCards(zoneCards);
    _zoneGroupsCache[key] = computed;
    return computed;
  }

  @override
  Widget build(BuildContext context) {
    final activeCount = _activeCount;
    final excludedParts = <String>[
      if (_sideboardCount > 0) '+$_sideboardCount Side',
      if (_maybeboardCount > 0) '+$_maybeboardCount Maybe',
    ];
    final countSubtitle = excludedParts.isEmpty
        ? '${_deck.format.label} · $activeCount/${_deck.format.targetSize}'
        : '${_deck.format.label} · $activeCount/${_deck.format.targetSize} (${excludedParts.join(' · ')})';

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_deck.name, overflow: TextOverflow.ellipsis),
            Text(
              countSubtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: AppTheme.muted),
            ),
          ],
        ),
        actions: [
          ListenableBuilder(
            listenable: _tabs,
            builder: (context, _) {
              if (_tabs.index >= 3 || MediaQuery.sizeOf(context).width < 980) {
                return const SizedBox.shrink();
              }
              return Padding(
                padding: const EdgeInsets.only(right: 6),
                child: FilledButton.tonalIcon(
                  onPressed: _loading ? null : _showAddMenu,
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Adicionar carta'),
                ),
              );
            },
          ),
          IconButton(
            tooltip: 'Simular mão inicial',
            onPressed: _loading ? null : () => showDeckPlaytestSheet(context, _cards),
            icon: const Icon(Icons.casino_outlined),
          ),
          IconButton(
            tooltip: 'Importar / Exportar',
            onPressed: _loading ? null : _importOrExport,
            icon: const Icon(Icons.import_export),
          ),
          PopupMenuButton<String>(
            tooltip: 'Opções do deck',
            enabled: !_loading,
            onSelected: (action) {
              if (action == 'categories') {
                _manageCategories();
              } else if (action == 'edit') {
                _editDeckMeta();
              } else if (action == 'sync_external') {
                _openExternalSyncDialog();
              } else if (action == 'export_platform') {
                _openPlatformExportDialog();
              }
            },
            itemBuilder: (context) => [
              PopupMenuItem(
                key: const Key('deck-sync-external-action'),
                value: 'sync_external',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.sync),
                  title: const Text(
                    'Sincronizar com URL externa',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: _sourceLink == null
                      ? null
                      : Text(
                          _sourceLinkSubtitle(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                ),
              ),
              const PopupMenuItem(
                key: const Key('deck-export-platform-action'),
                value: 'export_platform',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.ios_share),
                  title: Text(
                    'Exportar para plataforma',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const PopupMenuItem(
                value: 'categories',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.category_outlined),
                  title: Text('Gerenciar categorias'),
                ),
              ),
              const PopupMenuItem(
                value: 'edit',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.edit_outlined),
                  title: Text('Editar deck'),
                ),
              ),
            ],
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: const [
            Tab(text: 'Deck'),
            Tab(text: 'Sideboard'),
            Tab(text: 'Maybeboard'),
            Tab(text: 'EDHREC'),
            Tab(text: 'Estatísticas'),
          ],
        ),
      ),
      floatingActionButton: ListenableBuilder(
        listenable: _tabs,
        builder: (context, _) =>
            _tabs.index >= 3 || MediaQuery.sizeOf(context).width >= 980
            ? const SizedBox.shrink()
            : FloatingActionButton.extended(
                onPressed: _loading ? null : _showAddMenu,
                icon: const Icon(Icons.add),
                label: const Text('Adicionar carta'),
              ),
      ),
      body: ExternalDropZone(
        onDropPayload: _handleExternalPayload,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : TabBarView(
                controller: _tabs,
                children: [
                  _buildZoneView(const [DeckZone.commander, DeckZone.mainboard]),
                  _buildZoneView(const [DeckZone.sideboard]),
                  _buildZoneView(const [DeckZone.maybeboard]),
                  EdhrecRecommendationsTab(
                    deck: _deck,
                    cards: _cards,
                    ownedByName: _ownedByName,
                    store: widget.store,
                    api: widget.api,
                    catalog: widget.catalog,
                    edhrecService: widget.edhrecService,
                    onCardAdded: () => _load(showSpinner: false),
                  ),
                  RepaintBoundary(
                    child: DeckStatsView(
                      deck: _deck,
                      cards: _cards,
                      ownedByName: _ownedByName,
                      store: widget.store,
                      fxRate: _fxRate,
                      brlMultiplier: _brlMultiplier,
                      currency: _currency,
                      ligaMagicQuote: _ligaMagicQuote,
                      httpClient: widget.httpClient,
                      onQuoteUpdated: (quote) {
                        if (!mounted) return;
                        setState(() => _ligaMagicQuote = quote);
                      },
                      onMultiplierUpdated: (multiplier) {
                        if (!mounted) return;
                        setState(() => _brlMultiplier = multiplier);
                      },
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  void _selectInspectedCard(DeckCard card) {
    if (_inspectedCard != null && _isSameDeckCard(_inspectedCard!, card)) {
      return;
    }
    setState(() => _inspectedCard = card);
  }

  DeckCard? _resolveInspectedCardForZone(
    List<DeckZone> zones,
    List<_CardGroup> groups,
  ) {
    if (groups.isEmpty) return null;
    final selected = _inspectedCard;
    if (selected != null && zones.contains(selected.zone)) {
      for (final card in _cards) {
        if (zones.contains(card.zone) && _isSameDeckCard(card, selected)) {
          return card;
        }
      }
    }
    for (final group in groups) {
      for (final item in group.items) {
        if (item.card.zone == DeckZone.commander) {
          return item.card;
        }
      }
    }
    return groups.first.items.first.card;
  }

  Future<void> _updateInspectedQuantity(DeckCard card, int delta) async {
    if (_inspectorBusy || card.id == null) return;
    final next = card.quantity + delta;
    if (next <= 0) {
      await _confirmAndRemoveCard(card);
      return;
    }
    setState(() => _inspectorBusy = true);
    try {
      await widget.store.updateDeckCard(card.copyWith(quantity: next));
      await _recordDeckEvent(
        op: DeckHistoryOp.setQty,
        summary: '${card.name}: ${card.quantity} -> $next',
        diff: {
          'card': card.name,
          'zone': card.zone.name,
          'old_qty': card.quantity,
          'new_qty': next,
        },
      );
      if (!mounted) return;
      await _load(showSpinner: false);
    } catch (error) {
      if (mounted) showError(context, error);
    } finally {
      if (mounted) setState(() => _inspectorBusy = false);
    }
  }

  Future<void> _moveCardToZone(DeckCard card, DeckZone nextZone) async {
    if (_inspectorBusy || card.id == null || card.zone == nextZone) return;
    setState(() => _inspectorBusy = true);
    try {
      final resolved = _resolveCategoriesForZone(
        card: card,
        nextZone: nextZone,
        currentPrimary: card.primaryCategory,
        currentCategories: card.categories,
      );
      await widget.store.updateDeckCard(
        card.copyWith(
          zone: nextZone,
          primaryCategory: resolved.primary,
          categories: resolved.categories,
        ),
      );
      await _recordDeckEvent(
        op: DeckHistoryOp.changeZone,
        summary: '${card.name}: ${card.zone.name} -> ${nextZone.name}',
        diff: {
          'card': card.name,
          'from_zone': card.zone.name,
          'to_zone': nextZone.name,
          'qty': card.quantity,
        },
      );
      if (!mounted) return;
      await _load(showSpinner: false);
      if (!mounted) return;
      final destLabel = switch (nextZone) {
        DeckZone.mainboard => 'Deck',
        DeckZone.sideboard => 'Sideboard',
        DeckZone.maybeboard => 'Maybeboard',
        DeckZone.commander => 'Comandante',
      };
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('${card.name} movida para $destLabel.')),
        );
    } catch (error) {
      if (mounted) showError(context, error);
    } finally {
      if (mounted) setState(() => _inspectorBusy = false);
    }
  }

  Future<void> _confirmAndRemoveCard(DeckCard card) async {
    if (_inspectorBusy || card.id == null) return;
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Remover carta?'),
        content: Text('Remover ${card.quantity}x ${card.name} do deck?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Remover'),
          ),
        ],
      ),
    );
    if (approved != true || !mounted) return;
    setState(() => _inspectorBusy = true);
    try {
      await widget.store.removeDeckCard(card.id!);
      await _recordDeckEvent(
        op: DeckHistoryOp.removeCard,
        summary: '-${card.quantity} ${card.name}',
        diff: {
          'card': card.name,
          'zone': card.zone.name,
          'qty': card.quantity,
        },
      );
      if (!mounted) return;
      if (_inspectedCard != null && _isSameDeckCard(_inspectedCard!, card)) {
        _inspectedCard = null;
      }
      await _load(showSpinner: false);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('${card.name} removida do deck.')),
        );
    } catch (error) {
      if (mounted) showError(context, error);
    } finally {
      if (mounted) setState(() => _inspectorBusy = false);
    }
  }

  Future<void> _chooseExactPrintFromInspector(DeckCard card) async {
    if (_inspectorBusy || card.id == null) return;
    final picked = await Navigator.push<_PickedDeckPrint>(
      context,
      MaterialPageRoute(
        builder: (_) => _DeckPrintPickerScreen(
          api: widget.api,
          store: widget.store,
          card: card,
          initialLanguage: card.language,
          initialFinish: card.finish,
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() => _inspectorBusy = true);
    try {
      final persisted = await widget.store.updateDeckCardPrint(
        card.id!,
        print: picked.print,
        language: picked.language,
        finish: picked.finish,
      );
      if (!mounted) return;
      _inspectedCard = persisted;
      await _load(showSpinner: false);
    } catch (error) {
      if (mounted) showError(context, error);
    } finally {
      if (mounted) setState(() => _inspectorBusy = false);
    }
  }

  Widget _buildZoneView(List<DeckZone> zones) {
    final groups = _groupsForZones(zones);
    final isNonCountingZone = zones.every(
      (z) => z == DeckZone.sideboard || z == DeckZone.maybeboard,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 980) {
          return _buildMobileZoneView(groups, isNonCountingZone);
        }
        return _buildDesktopZoneView(
          zones: zones,
          groups: groups,
          isNonCountingZone: isNonCountingZone,
          availableWidth: constraints.maxWidth,
        );
      },
    );
  }

  Widget _buildZoneControls(bool isNonCountingZone) {
    final missingEntries = isNonCountingZone
        ? const <({DeckCard card, int missing})>[]
        : _missingActiveCards;
    final missingTotal = missingEntries.fold<int>(0, (s, e) => s + e.missing);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (isNonCountingZone) ...[
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: AppTheme.surface.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.visibility_off_outlined,
                  size: 16,
                  color: AppTheme.muted,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Não conta no total de ${_deck.format.targetSize} cartas do deck.',
                    style: Theme.of(
                      context,
                    ).textTheme.bodySmall?.copyWith(color: AppTheme.muted),
                  ),
                ),
              ],
            ),
          ),
        ],
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<_DeckGroupBy>(
                initialValue: _groupBy,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Agrupar por',
                  isDense: true,
                ),
                items: _DeckGroupBy.values
                    .map(
                      (g) => DropdownMenuItem(value: g, child: Text(g.label)),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v != null) _setGroupBy(v);
                },
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: _queryController,
                decoration: InputDecoration(
                  labelText: 'Filtrar cartas',
                  prefixIcon: const Icon(Icons.search, size: 18),
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          key: const Key('deck-filter-clear-button'),
                          tooltip: 'Limpar filtro',
                          onPressed: _clearQuery,
                          icon: const Icon(Icons.close, size: 18),
                        )
                      : null,
                  isDense: true,
                ),
                onChanged: _setQuery,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ActionChip(
              key: const Key('deck-quick-add-button'),
              avatar: const Icon(Icons.playlist_add_rounded, size: 17),
              label: const Text('Quick Add'),
              onPressed: _loading
                  ? null
                  : () => _openQuickAddSheet(_currentTabZone),
            ),
            IconButton.filledTonal(
              key: const Key('deck-view-mode-toggle'),
              tooltip: 'Alternar Lista / Grade Visual',
              visualDensity: VisualDensity.compact,
              onPressed: () =>
                  setState(() => _visualGridMode = !_visualGridMode),
              icon: Icon(
                _visualGridMode
                    ? Icons.view_list_rounded
                    : Icons.grid_view_rounded,
                size: 20,
              ),
            ),
            if (!isNonCountingZone && (missingTotal > 0 || _onlyMissing)) ...[
              FilterChip(
                key: const Key('deck-filter-missing-chip'),
                selected: _onlyMissing,
                label: Text('Faltam na coleção ($missingTotal)'),
                onSelected: (val) => setState(() {
                  _onlyMissing = val;
                  _zoneGroupsCache.clear();
                }),
              ),
              if (missingTotal > 0)
                ActionChip(
                  key: const Key('deck-send-missing-to-want'),
                  avatar: const Icon(Icons.swap_horiz_rounded, size: 16),
                  label: const Text('Enviar faltantes ao Want'),
                  onPressed: _sendMissingToWant,
                ),
            ],
          ],
        ),
        if (_groupBy == _DeckGroupBy.category)
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text('Múltiplas categorias (Archidekt)'),
            subtitle: const Text(
              'Exibir cartas também nas categorias secundárias',
            ),
            value: _multiCategory,
            onChanged: _setMultiCategory,
          ),
      ],
    );
  }

  Widget _buildEmptyZoneState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: _query.trim().isNotEmpty
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Nenhuma carta encontrada para "${_query.trim()}".',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: _clearQuery,
                    icon: const Icon(Icons.close, size: 18),
                    label: const Text('Limpar filtro'),
                  ),
                ],
              )
            : const Text(
                'Nenhuma carta nesta zona. Toque em "Adicionar carta" ou importe uma lista.',
                textAlign: TextAlign.center,
              ),
      ),
    );
  }

  bool _isCommanderGroup(_CardGroup group) =>
      _groupBy == _DeckGroupBy.category &&
      DeckCategorizer.isCommanderCategory(group.title);

  Widget _buildGroupHeader(_CardGroup group, {bool desktopCard = false}) {
    final isCommanderGroup = _isCommanderGroup(group);
    final pillLabel = group.title.trim().toLowerCase() == 'comandante'
        ? 'Fixado'
        : 'Comandante';
    return InkWell(
      borderRadius: desktopCard ? BorderRadius.circular(12) : null,
      onTap: () => setState(() {
        if (_collapsed.contains(group.title)) {
          _collapsed.remove(group.title);
        } else {
          _collapsed.add(group.title);
        }
      }),
      child: Container(
        key: isCommanderGroup
            ? const Key('deck-commander-group-header')
            : null,
        margin: (!desktopCard && isCommanderGroup)
            ? const EdgeInsets.fromLTRB(12, 4, 12, 4)
            : EdgeInsets.zero,
        padding: EdgeInsets.symmetric(
          horizontal: desktopCard || isCommanderGroup ? 12 : 16,
          vertical: 10,
        ),
        decoration: isCommanderGroup
            ? BoxDecoration(
                color: AppTheme.accent.withValues(alpha: 0.14),
                borderRadius: desktopCard
                    ? BorderRadius.vertical(
                        top: const Radius.circular(12),
                        bottom: Radius.circular(
                          _collapsed.contains(group.title) ? 12 : 0,
                        ),
                      )
                    : BorderRadius.circular(12),
                border: desktopCard
                    ? null
                    : Border.all(
                        color: AppTheme.accent.withValues(alpha: 0.55),
                      ),
              )
            : BoxDecoration(
                color: AppTheme.surface.withValues(alpha: 0.7),
                borderRadius: desktopCard
                    ? BorderRadius.vertical(
                        top: const Radius.circular(12),
                        bottom: Radius.circular(
                          _collapsed.contains(group.title) ? 12 : 0,
                        ),
                      )
                    : null,
              ),
        child: Row(
          children: [
            Icon(
              _collapsed.contains(group.title)
                  ? Icons.expand_more
                  : Icons.expand_less,
              size: 20,
              color: AppTheme.accent,
            ),
            if (isCommanderGroup) ...[
              const SizedBox(width: 6),
              const Icon(
                Icons.shield_outlined,
                size: 18,
                color: AppTheme.accent,
              ),
            ],
            const SizedBox(width: 8),
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      group.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: AppTheme.accent,
                        fontWeight: isCommanderGroup ? FontWeight.w700 : null,
                      ),
                    ),
                  ),
                  if (isCommanderGroup) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.accent.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: AppTheme.accent.withValues(alpha: 0.45),
                        ),
                      ),
                      child: Text(
                        pillLabel,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: AppTheme.accent,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Text(
              '${group.totalCount}',
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: isCommanderGroup ? AppTheme.accent : null,
                fontWeight: isCommanderGroup ? FontWeight.w700 : null,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMobileZoneView(List<_CardGroup> groups, bool isNonCountingZone) {
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: _buildZoneControls(isNonCountingZone),
          ),
        ),
        if (groups.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: _buildEmptyZoneState(),
          )
        else
          for (final group in groups) ...[
            SliverToBoxAdapter(
              child: RepaintBoundary(child: _buildGroupHeader(group)),
            ),
            if (!_collapsed.contains(group.title))
              if (_visualGridMode)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  sliver: SliverGrid(
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 168,
                          mainAxisSpacing: 10,
                          crossAxisSpacing: 10,
                          childAspectRatio: 0.62,
                        ),
                    delegate: SliverChildBuilderDelegate((context, index) {
                      final item = group.items[index];
                      final owned =
                          _ownedByName[item.card.name.toLowerCase()] ?? 0;
                      return _VisualDeckCardTile(
                        key: ValueKey(
                          'visual_${group.title}_${item.card.id ?? item.card.scryfallId}_${item.isSecondary}',
                        ),
                        item: item,
                        owned: owned,
                        fillHeight: true,
                        onTap: () => _editCard(item.card),
                      );
                    }, childCount: group.items.length),
                  ),
                )
              else
                SliverList.builder(
                itemCount: group.items.length,
                itemBuilder: (context, index) {
                  final item = group.items[index];
                  final owned = _ownedByName[item.card.name.toLowerCase()] ?? 0;
                  final rowKeySuffix =
                      '${group.title}_${item.card.id ?? item.card.scryfallId}_${item.isSecondary}';
                  return RepaintBoundary(
                    key: ValueKey(rowKeySuffix),
                    child: Dismissible(
                      key: Key('deck-card-dismissible-$rowKeySuffix'),
                      direction: item.card.zone == DeckZone.maybeboard
                          ? DismissDirection.startToEnd
                          : DismissDirection.horizontal,
                      background: _buildSwipeBackground(
                        color: const Color(0xFF7F1D1D),
                        alignment: Alignment.centerLeft,
                        icon: Icons.delete_outline,
                        label: 'Remover',
                      ),
                      secondaryBackground:
                          item.card.zone == DeckZone.maybeboard
                          ? null
                          : _buildSwipeBackground(
                              color: const Color(0xFF78350F),
                              alignment: Alignment.centerRight,
                              icon: Icons.visibility_off_outlined,
                              label: 'Maybeboard',
                              iconFirst: false,
                            ),
                      confirmDismiss: (direction) =>
                          _confirmCardSwipe(item.card, direction),
                      onDismissed: (direction) =>
                          _handleCardDismissed(item.card, direction),
                      child: _DeckCardRow(
                        item: item,
                        owned: owned,
                        usdToBrl: _usdToBrl,
                        brlMultiplier: _brlMultiplier,
                        currency: _currency,
                        onTap: () => _editCard(item.card),
                      ),
                    ),
                  );
                },
              ),
          ],
        const SliverToBoxAdapter(child: SizedBox(height: 100)),
      ],
    );
  }

  Widget _buildDesktopZoneView({
    required List<DeckZone> zones,
    required List<_CardGroup> groups,
    required bool isNonCountingZone,
    required double availableWidth,
  }) {
    final inspected = _resolveInspectedCardForZone(zones, groups);
    final useTwoColumns = availableWidth >= 1220;
    final commanderGroups = [
      for (final g in groups)
        if (_isCommanderGroup(g)) g,
    ];
    final otherGroups = [
      for (final g in groups)
        if (!_isCommanderGroup(g)) g,
    ];

    final leftCol = <_CardGroup>[];
    final rightCol = <_CardGroup>[];
    if (useTwoColumns && otherGroups.length > 1) {
      var leftWeight = 0;
      var rightWeight = 0;
      for (final group in otherGroups) {
        final weight =
            2 + (_collapsed.contains(group.title) ? 0 : group.items.length);
        if (leftWeight <= rightWeight) {
          leftCol.add(group);
          leftWeight += weight;
        } else {
          rightCol.add(group);
          rightWeight += weight;
        }
      }
    }

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1480),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: CustomScrollView(
                  slivers: [
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: _buildZoneControls(isNonCountingZone),
                      ),
                    ),
                    if (groups.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: _buildEmptyZoneState(),
                      )
                    else ...[
                      if (commanderGroups.isNotEmpty)
                        SliverToBoxAdapter(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (final group in commanderGroups) ...[
                                _buildDesktopGroupCard(group, inspected),
                                const SizedBox(height: 12),
                              ],
                            ],
                          ),
                        ),
                      if (useTwoColumns && otherGroups.length > 1)
                        SliverToBoxAdapter(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    for (final group in leftCol) ...[
                                      _buildDesktopGroupCard(group, inspected),
                                      const SizedBox(height: 12),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    for (final group in rightCol) ...[
                                      _buildDesktopGroupCard(group, inspected),
                                      const SizedBox(height: 12),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ),
                        )
                      else
                        SliverToBoxAdapter(
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 900),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  for (final group in otherGroups) ...[
                                    _buildDesktopGroupCard(group, inspected),
                                    const SizedBox(height: 12),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                      const SliverToBoxAdapter(child: SizedBox(height: 84)),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 16),
              SizedBox(
                width: 340,
                child: _buildDesktopInspector(inspected),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDesktopGroupCard(_CardGroup group, DeckCard? inspected) {
    final isCommanderGroup = _isCommanderGroup(group);
    final isCollapsed = _collapsed.contains(group.title);
    return Material(
      color: AppTheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: isCommanderGroup
              ? AppTheme.accent.withValues(alpha: 0.55)
              : Colors.white.withValues(alpha: 0.08),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildGroupHeader(group, desktopCard: true),
          if (!isCollapsed)
            if (_visualGridMode)
              Padding(
                padding: const EdgeInsets.all(10),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final item in group.items)
                      SizedBox(
                        width: 144,
                        child: _VisualDeckCardTile(
                          key: ValueKey(
                            'desktop_visual_${group.title}_${item.card.id ?? item.card.scryfallId}_${item.isSecondary}',
                          ),
                          item: item,
                          owned:
                              _ownedByName[item.card.name.toLowerCase()] ?? 0,
                          selected:
                              inspected != null &&
                              _isSameDeckCard(item.card, inspected),
                          onTap: () => _selectInspectedCard(item.card),
                          onEdit: () => _editCard(item.card),
                        ),
                      ),
                  ],
                ),
              )
            else
              for (var i = 0; i < group.items.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: 1,
                    color: Colors.white.withValues(alpha: 0.06),
                  ),
                _DesktopDeckCardRow(
                  key: ValueKey(
                    'desktop_${group.title}_${group.items[i].card.id ?? group.items[i].card.scryfallId}_${group.items[i].isSecondary}',
                  ),
                  item: group.items[i],
                  owned: _ownedByName[group.items[i].card.name.toLowerCase()] ?? 0,
                  usdToBrl: _usdToBrl,
                  brlMultiplier: _brlMultiplier,
                  currency: _currency,
                  selected:
                      inspected != null &&
                      _isSameDeckCard(group.items[i].card, inspected),
                  onHover: () => _selectInspectedCard(group.items[i].card),
                  onTap: () => _selectInspectedCard(group.items[i].card),
                  onEdit: () => _editCard(group.items[i].card),
                ),
              ],
        ],
      ),
    );
  }

  Widget _buildDesktopInspector(DeckCard? inspected) {
    final text = Theme.of(context).textTheme;
    return Container(
      key: const Key('desktop-card-inspector'),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
      ),
      child: inspected == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.style_outlined,
                      size: 48,
                      color: AppTheme.muted,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Passe o mouse ou clique em uma carta para inspecionar',
                      textAlign: TextAlign.center,
                      style: text.bodyMedium?.copyWith(color: AppTheme.muted),
                    ),
                  ],
                ),
              ),
            )
          : SingleChildScrollView(
              padding: const EdgeInsets.all(10),
              child: Builder(
                builder: (context) {
                  final owned =
                      _ownedByName[inspected.name.toLowerCase()] ?? 0;
                  final hasEnough = owned >= inspected.quantity;
                  final setUpper = inspected.setCode.trim().toUpperCase();
                  final numTrim = inspected.collectorNumber.trim();
                  final setCollectorLabel = switch ((
                    setUpper.isNotEmpty,
                    numTrim.isNotEmpty,
                  )) {
                    (true, true) => '$setUpper #$numTrim',
                    (true, false) => setUpper,
                    (false, true) => '#$numTrim',
                    (false, false) => 'Impressão padrão',
                  };
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: ZoomableCardPicture(
                          name: inspected.name,
                          thumbnailUri:
                              inspected.imageUri ?? inspected.thumbnailUri,
                          imageUri:
                              inspected.imageUri ?? inspected.thumbnailUri,
                          backImageUri: extractBackImageUri(inspected.cardJson),
                          subtitle:
                              '${inspected.setCode.toUpperCase()} · #${inspected.collectorNumber}',
                          priceLabel: _cardPriceLabel(inspected),
                          width: 220,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        inspected.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: text.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (inspected.typeLine.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          inspected.typeLine,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodySmall?.copyWith(
                            color: AppTheme.muted,
                          ),
                        ),
                      ],
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 5,
                        runSpacing: 4,
                        children: [
                          _InspectorBadge(
                            label: setCollectorLabel,
                            color: AppTheme.accent,
                          ),
                          _InspectorBadge(
                            label: _deckFinishLabel(inspected.finish),
                          ),
                          _InspectorBadge(
                            label: languageLabel(inspected.language),
                          ),
                          _InspectorBadge(
                            label:
                                '${inspected.primaryCategory} · ${inspected.zone.label}',
                          ),
                          _InspectorBadge(
                            label: owned > 0
                                ? (hasEnough
                                      ? 'Na coleção ($owned)'
                                      : 'Parcial ($owned/${inspected.quantity})')
                                : 'Falta na coleção',
                            color: hasEnough
                                ? const Color(0xFF81C784)
                                : AppTheme.muted,
                          ),
                        ],
                      ),
                      if (inspected.note.trim().isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Nota: ${inspected.note.trim()}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodySmall?.copyWith(
                            color: AppTheme.muted,
                          ),
                        ),
                      ],
                      const SizedBox(height: 4),
                      Text(
                        PriceService.formatCardPriceSummary(
                          inspected.unitPriceUsd,
                          usdToBrl: _usdToBrl,
                          multiplier: _brlMultiplier,
                          currency: _currency,
                        ),
                        style: text.bodySmall?.copyWith(
                          color: inspected.unitPriceUsd != null
                              ? AppTheme.accent
                              : AppTheme.muted,
                          fontWeight: inspected.unitPriceUsd != null
                              ? FontWeight.w600
                              : FontWeight.normal,
                        ),
                      ),
                      if (inspected.unitPriceUsd != null &&
                          inspected.quantity > 1) ...[
                        const SizedBox(height: 2),
                        Text(
                          'Total (${inspected.quantity}×): ${PriceService.formatUsd(inspected.unitPriceUsd! * inspected.quantity)} · ≈ ${PriceService.formatBrl(PriceService.estimateBrl(inspected.unitPriceUsd! * inspected.quantity, usdToBrl: _usdToBrl, multiplier: _brlMultiplier))}',
                          style: text.labelSmall?.copyWith(
                            color: AppTheme.muted,
                          ),
                        ),
                      ],
                      const SizedBox(height: 4),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton.icon(
                          key: const Key('inspector-open-ligamagic'),
                          onPressed: _inspectorBusy
                              ? null
                              : () => _openLigaMagicCard(inspected.name),
                          style: OutlinedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            minimumSize: const Size(0, 30),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                          ),
                          icon: const Icon(Icons.open_in_new, size: 15),
                          label: const Text('Ver na LigaMagic'),
                        ),
                      ),
                      const Divider(height: 8),
                      Row(
                        children: [
                          Text('Quantidade', style: text.labelLarge),
                          const Spacer(),
                          IconButton(
                            key: const Key('inspector-qty-dec'),
                            tooltip: 'Diminuir quantidade',
                            style: IconButton.styleFrom(
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints(
                              minWidth: 32,
                              minHeight: 32,
                            ),
                            padding: EdgeInsets.zero,
                            onPressed: _inspectorBusy
                                ? null
                                : () => _updateInspectedQuantity(inspected, -1),
                            icon: const Icon(Icons.remove_circle_outline),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            child: Text(
                              '${inspected.quantity}×',
                              key: const Key('inspector-qty-value'),
                              style: text.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          IconButton(
                            key: const Key('inspector-qty-inc'),
                            tooltip: 'Aumentar quantidade',
                            style: IconButton.styleFrom(
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints(
                              minWidth: 32,
                              minHeight: 32,
                            ),
                            padding: EdgeInsets.zero,
                            onPressed: _inspectorBusy
                                ? null
                                : () => _updateInspectedQuantity(inspected, 1),
                            icon: const Icon(Icons.add_circle_outline),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text('Zona', style: text.labelLarge),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final option in const [
                            (DeckZone.mainboard, 'Deck'),
                            (DeckZone.sideboard, 'Sideboard'),
                            (DeckZone.maybeboard, 'Maybeboard'),
                            (DeckZone.commander, 'Comandante'),
                          ])
                            ChoiceChip(
                              key: Key('inspector-zone-${option.$1.name}'),
                              label: Text(option.$2),
                              labelPadding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                              selected: inspected.zone == option.$1,
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              onSelected: _inspectorBusy
                                  ? null
                                  : (_) => _moveCardToZone(
                                      inspected,
                                      option.$1,
                                    ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      OutlinedButton.icon(
                        onPressed: _inspectorBusy
                            ? null
                            : () => _chooseExactPrintFromInspector(inspected),
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          minimumSize: const Size.fromHeight(34),
                        ),
                        icon: const Icon(Icons.style_outlined, size: 17),
                        label: const Text('Trocar edição / print'),
                      ),
                      const SizedBox(height: 5),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.tonalIcon(
                              onPressed: _inspectorBusy
                                  ? null
                                  : () => _editCard(inspected),
                              style: FilledButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                minimumSize: const Size(0, 34),
                              ),
                              icon: const Icon(Icons.tune, size: 17),
                              label: const Text(
                                'Editar completo',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton.icon(
                            onPressed: _inspectorBusy
                                ? null
                                : () => _confirmAndRemoveCard(inspected),
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              minimumSize: const Size(0, 34),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                            ),
                            icon: const Icon(Icons.delete_outline, size: 17),
                            label: const Text('Remover'),
                          ),
                        ],
                      ),
                    ],
                  );
                },
              ),
            ),
    );
  }

  Widget _buildSwipeBackground({
    required Color color,
    required Alignment alignment,
    required IconData icon,
    required String label,
    bool iconFirst = true,
  }) {
    final iconWidget = Icon(icon, color: Colors.white);
    final labelWidget = Text(
      label,
      style: const TextStyle(
        color: Colors.white,
        fontWeight: FontWeight.w600,
      ),
    );
    return Container(
      color: color,
      alignment: alignment,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (iconFirst) iconWidget else labelWidget,
          const SizedBox(width: 8),
          if (iconFirst) labelWidget else iconWidget,
        ],
      ),
    );
  }

  Future<bool> _confirmCardSwipe(
    DeckCard card,
    DismissDirection direction,
  ) async {
    final isRemove = direction == DismissDirection.startToEnd;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(isRemove ? 'Remover carta?' : 'Mover para Maybeboard?'),
        content: Text(
          isRemove
              ? 'Remover ${card.quantity}x ${card.name} do deck?'
              : 'Mover ${card.quantity}x ${card.name} para o Maybeboard? Ela não contará na lista principal do deck.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(isRemove ? 'Remover' : 'Mover'),
          ),
        ],
      ),
    );
    return confirmed ?? false;
  }

  bool _isSameDeckCard(DeckCard a, DeckCard b) {
    if (a.id != null && b.id != null) return a.id == b.id;
    return identical(a, b) ||
        (a.deckId == b.deckId &&
            a.scryfallId == b.scryfallId &&
            a.zone == b.zone &&
            a.setCode == b.setCode &&
            a.collectorNumber == b.collectorNumber);
  }

  void _handleCardDismissed(DeckCard card, DismissDirection direction) {
    final isRemove = direction == DismissDirection.startToEnd;
    setState(() {
      if (isRemove) {
        _cards = _cards.where((c) => !_isSameDeckCard(c, card)).toList();
      } else {
        _cards = [
          for (final c in _cards)
            if (_isSameDeckCard(c, card))
              c.copyWith(zone: DeckZone.maybeboard)
            else
              c,
        ];
      }
      _applyCardCounts(_cards);
      _zoneGroupsCache.clear();
    });
    _persistSwipeAction(card, direction);
  }

  Future<void> _persistSwipeAction(
    DeckCard card,
    DismissDirection direction,
  ) async {
    final isRemove = direction == DismissDirection.startToEnd;
    final cardId = card.id;
    final message = isRemove
        ? '${card.name} removida do deck.'
        : '${card.name} movida para o Maybeboard.';
    if (cardId == null) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(message)));
      }
      return;
    }
    try {
      if (isRemove) {
        await widget.store.removeDeckCard(cardId);
        await _recordDeckEvent(
          op: DeckHistoryOp.removeCard,
          summary: '-${card.quantity} ${card.name}',
          diff: {
            'card': card.name,
            'zone': card.zone.name,
            'qty': card.quantity,
          },
        );
      } else {
        await widget.store.updateDeckCard(
          card.copyWith(zone: DeckZone.maybeboard),
        );
        await _recordDeckEvent(
          op: DeckHistoryOp.changeZone,
          summary: '${card.name}: ${card.zone.name} -> ${DeckZone.maybeboard.name}',
          diff: {
            'card': card.name,
            'from_zone': card.zone.name,
            'to_zone': DeckZone.maybeboard.name,
            'qty': card.quantity,
          },
        );
      }
      if (!mounted) return;
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    } catch (error) {
      if (!mounted) return;
      await _load();
      if (mounted) showError(context, error);
    }
  }

  List<_CardGroup> _groupCards(List<DeckCard> cards) {
    final buckets = <String, List<_GroupedCardItem>>{};

    for (final card in cards) {
      if (_groupBy == _DeckGroupBy.category) {
        if (_multiCategory) {
          for (final cat in card.categories) {
            buckets.putIfAbsent(cat, () => []).add(
              _GroupedCardItem(card, isSecondary: cat != card.primaryCategory),
            );
          }
        } else {
          buckets
              .putIfAbsent(card.primaryCategory, () => [])
              .add(_GroupedCardItem(card));
        }
        continue;
      }

      final key = switch (_groupBy) {
        _DeckGroupBy.category => card.primaryCategory,
        _DeckGroupBy.type => DeckCategorizer.primaryTypeGroup(card.typeLine),
        _DeckGroupBy.cmc =>
          card.isLand ? 'Terrenos' : 'CMC ${card.cmc.round().clamp(0, 7)}${card.cmc >= 7 ? '+' : ''}',
        _DeckGroupBy.color => _colorGroup(card),
        _DeckGroupBy.tag => card.colorTag.label,
      };
      buckets.putIfAbsent(key, () => []).add(_GroupedCardItem(card));
    }

    final keys = buckets.keys.toList()
      ..sort((a, b) {
        if (_groupBy == _DeckGroupBy.category) {
          return DeckCategorizer.compareCategories(
            a,
            b,
            customOrder: _deck.customCategories,
          );
        }
        return a.compareTo(b);
      });

    return [
      for (final key in keys)
        _CardGroup(
          title: key,
          items: buckets[key]!
            ..sort((a, b) => a.card.name.compareTo(b.card.name)),
        ),
    ];
  }

  String _colorGroup(DeckCard card) {
    if (card.isLand) return 'Terrenos';
    if (card.colors.isEmpty) return 'Incolor';
    if (card.colors.length > 1) return 'Multicolorido';
    return switch (card.colors.first) {
      'W' => 'Branco',
      'U' => 'Azul',
      'B' => 'Preto',
      'R' => 'Vermelho',
      'G' => 'Verde',
      _ => 'Incolor',
    };
  }
}

class _DeckCardSubtitle extends StatelessWidget {
  const _DeckCardSubtitle({required this.item, required this.owned});

  final _GroupedCardItem item;
  final int owned;

  @override
  Widget build(BuildContext context) {
    final card = item.card;
    final hasEnough = owned >= card.quantity;
    final showPrintBadge =
        card.finish != CardFinish.nonfoil || card.language != 'en';
    final printBadgeText = showPrintBadge
        ? _formatPrintSummary(
            setCode: card.setCode,
            collectorNumber: card.collectorNumber,
            language: card.language,
            finish: card.finish,
          )
        : '';
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          [
            if (card.manaCost.isNotEmpty) card.manaCost,
            card.primaryCategory,
            if (item.isSecondary) 'secundária',
            if (owned > 0)
              hasEnough
                  ? 'Na coleção ($owned)'
                  : 'Parcial ($owned/${card.quantity})'
            else
              'Falta na coleção',
          ].join(' · '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: hasEnough ? const Color(0xFF81C784) : AppTheme.muted,
          ),
        ),
        if (showPrintBadge) ...[
          const SizedBox(height: 3),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: AppTheme.surface,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: AppTheme.accent.withValues(alpha: 0.35),
              ),
            ),
            child: Text(
              printBadgeText,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: AppTheme.accent,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _DeckCardRow extends StatelessWidget {
  const _DeckCardRow({
    required this.item,
    required this.owned,
    required this.onTap,
    this.usdToBrl = PriceService.defaultUsdToBrl,
    this.brlMultiplier = 1.0,
    this.currency = DisplayCurrency.usd,
  });

  final _GroupedCardItem item;
  final int owned;
  final VoidCallback onTap;
  final double usdToBrl;
  final double brlMultiplier;
  final DisplayCurrency currency;

  @override
  Widget build(BuildContext context) {
    final card = item.card;
    final unitUsd = card.unitPriceUsd;
    final priceLabel = unitUsd == null
        ? null
        : PriceService.formatCardPriceSummary(
            unitUsd,
            usdToBrl: usdToBrl,
            multiplier: brlMultiplier,
            currency: currency,
          );
    return Opacity(
      opacity: item.isSecondary ? 0.62 : 1.0,
      child: ListTile(
        onTap: onTap,
        leading: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (card.colorTag != DeckCardTag.none)
              Container(
                width: 4,
                height: 44,
                margin: const EdgeInsets.only(right: 6),
                decoration: BoxDecoration(
                  color: Color(card.colorTag.colorValue),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ZoomableCardPicture(
              name: card.name,
              thumbnailUri: card.thumbnailUri,
              imageUri: card.imageUri ?? card.thumbnailUri,
              backImageUri: extractBackImageUri(card.cardJson),
              subtitle:
                  '${card.setCode.toUpperCase()} · #${card.collectorNumber}',
              priceLabel: priceLabel,
              width: 36,
            ),
          ],
        ),
        title: Text(
          card.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: _DeckCardSubtitle(item: item, owned: owned),
        trailing: Text(
          '${card.quantity}×',
          style: Theme.of(context).textTheme.titleSmall,
        ),
      ),
    );
  }
}

class _DesktopDeckCardRow extends StatelessWidget {
  const _DesktopDeckCardRow({
    super.key,
    required this.item,
    required this.owned,
    required this.selected,
    required this.onHover,
    required this.onTap,
    required this.onEdit,
    this.usdToBrl = PriceService.defaultUsdToBrl,
    this.brlMultiplier = 1.0,
    this.currency = DisplayCurrency.usd,
  });

  final _GroupedCardItem item;
  final int owned;
  final bool selected;
  final VoidCallback onHover;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final double usdToBrl;
  final double brlMultiplier;
  final DisplayCurrency currency;

  @override
  Widget build(BuildContext context) {
    final card = item.card;
    final unitUsd = card.unitPriceUsd;
    final priceLabel = unitUsd == null
        ? null
        : PriceService.formatCardPriceSummary(
            unitUsd,
            usdToBrl: usdToBrl,
            multiplier: brlMultiplier,
            currency: currency,
          );
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => onHover(),
      child: InkWell(
        onTap: onTap,
        hoverColor: Colors.white.withValues(alpha: 0.04),
        child: Container(
          color: selected ? AppTheme.accent.withValues(alpha: 0.12) : null,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: Opacity(
            opacity: item.isSecondary ? 0.62 : 1.0,
            child: Row(
              children: [
                if (card.colorTag != DeckCardTag.none)
                  Container(
                    width: 4,
                    height: 40,
                    margin: const EdgeInsets.only(right: 6),
                    decoration: BoxDecoration(
                      color: Color(card.colorTag.colorValue),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ZoomableCardPicture(
                  name: card.name,
                  thumbnailUri: card.thumbnailUri,
                  imageUri: card.imageUri ?? card.thumbnailUri,
                  backImageUri: extractBackImageUri(card.cardJson),
                  subtitle:
                      '${card.setCode.toUpperCase()} · #${card.collectorNumber}',
                  priceLabel: priceLabel,
                  width: 32,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        card.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: selected ? FontWeight.w700 : null,
                          color: selected ? AppTheme.accent : null,
                        ),
                      ),
                      const SizedBox(height: 1),
                      _DeckCardSubtitle(item: item, owned: owned),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${card.quantity}×',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: selected ? AppTheme.accent : null,
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: 'Editar ${card.name}',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(
                    minWidth: 30,
                    minHeight: 30,
                  ),
                  padding: EdgeInsets.zero,
                  iconSize: 16,
                  onPressed: onEdit,
                  icon: const Icon(Icons.edit_outlined, color: AppTheme.muted),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _InspectorBadge extends StatelessWidget {
  const _InspectorBadge({required this.label, this.color});

  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final effective = color ?? AppTheme.muted;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: effective.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: effective.withValues(alpha: 0.4)),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: color ?? AppTheme.foreground,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _PickedDeckPrint {
  const _PickedDeckPrint({
    required this.print,
    required this.language,
    required this.finish,
  });

  final CardPrint print;
  final String language;
  final CardFinish finish;
}

class _DeckPrintPickerScreen extends StatefulWidget {
  const _DeckPrintPickerScreen({
    required this.api,
    required this.store,
    required this.card,
    required this.initialLanguage,
    required this.initialFinish,
  });

  final ScryfallClient api;
  final CollectionStore store;
  final DeckCard card;
  final String initialLanguage;
  final CardFinish initialFinish;

  @override
  State<_DeckPrintPickerScreen> createState() => _DeckPrintPickerScreenState();
}

class _DeckPrintPickerScreenState extends State<_DeckPrintPickerScreen> {
  bool _loading = true;
  bool _stale = false;
  String? _error;
  List<CardPrint> _prints = [];
  CardPrint? _selectedPrint;
  late String _language = widget.initialLanguage;
  late CardFinish _finish = widget.initialFinish;
  String _filterQuery = '';
  String _languageFilter = '';

  String get _queryName {
    final oracleName = (widget.card.metadata['name'] as String?)?.trim();
    return oracleName != null && oracleName.isNotEmpty
        ? oracleName
        : widget.card.name;
  }

  @override
  void initState() {
    super.initState();
    _loadPrints();
  }

  CardPrint? _currentCardAsPrint() {
    final rawJson = widget.card.cardJson;
    if (rawJson == null || rawJson.isEmpty) return null;
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is Map) {
        return CardPrint(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
    return null;
  }

  Future<void> _loadPrints() async {
    setState(() {
      _loading = true;
      _error = null;
      _stale = false;
    });
    try {
      var result = await widget.api.printsOf(_queryName);
      var loaded = result.value;
      var stale = result.stale;
      if (loaded.isEmpty) {
        final oracleId = widget.card.metadata['oracle_id'] as String?;
        if (oracleId != null &&
            RegExp(r'^[a-fA-F0-9-]{36}$').hasMatch(oracleId)) {
          final byOracle = await widget.api.printsForOracle(oracleId);
          loaded = byOracle.value;
          stale = stale || byOracle.stale;
        }
      }
      if (!mounted) return;
      final fallbackCurrent = _currentCardAsPrint();
      final matched = loaded
          .where((p) => p.id.toLowerCase() == widget.card.scryfallId)
          .firstOrNull;
      final chosen =
          matched ?? (loaded.isNotEmpty ? loaded.first : fallbackCurrent);
      setState(() {
        _prints = loaded;
        _stale = stale;
        _selectedPrint = chosen;
        if (chosen != null &&
            chosen.id.toLowerCase() != widget.card.scryfallId) {
          if (chosen.language.isNotEmpty) {
            _language = chosen.language.toLowerCase();
          }
          _finish = _coerceFinishForPrint(_finish, chosen);
        }
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      final fallbackCurrent = _currentCardAsPrint();
      setState(() {
        _error = error.toString();
        _prints = fallbackCurrent == null ? const [] : [fallbackCurrent];
        _selectedPrint = fallbackCurrent;
        _loading = false;
      });
    }
  }

  void _selectPrint(CardPrint print) {
    setState(() {
      _selectedPrint = print;
      if (print.language.isNotEmpty) {
        _language = print.language.toLowerCase();
      }
      _finish = _coerceFinishForPrint(_finish, print);
    });
  }

  Future<void> _openManualSearch() async {
    final found = await Navigator.push<CardPrint>(
      context,
      MaterialPageRoute(
        builder: (_) => SearchScreen(
          store: widget.store,
          api: widget.api,
          selectOnly: true,
          initialQuery: _queryName,
        ),
      ),
    );
    if (found == null || !mounted) return;
    setState(() {
      if (!_prints.any((p) => p.id.toLowerCase() == found.id.toLowerCase())) {
        _prints = [found, ..._prints];
      }
      _error = null;
      _languageFilter = '';
      _filterQuery = '';
    });
    _selectPrint(found);
  }

  List<CardPrint> get _filteredPrints {
    final query = _filterQuery.trim().toLowerCase();
    return _prints.where((p) {
      if (_languageFilter.isNotEmpty &&
          p.language.toLowerCase() != _languageFilter) {
        return false;
      }
      if (query.isEmpty) return true;
      final setNum = '${p.setCode} #${p.collectorNumber}'.toLowerCase();
      return p.setCode.toLowerCase().contains(query) ||
          p.setName.toLowerCase().contains(query) ||
          p.collectorNumber.toLowerCase().contains(query) ||
          p.displayName.toLowerCase().contains(query) ||
          languageLabel(p.language).toLowerCase().contains(query) ||
          setNum.contains(query);
    }).toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final availableLanguages = {
      for (final p in _prints)
        if (p.language.isNotEmpty) p.language.toLowerCase(),
    }.toList()
      ..sort();
    final filtered = _filteredPrints;
    final selected = _selectedPrint;
    final selectedFinishes = selected == null
        ? CardFinish.values
        : _availableFinishesForNames(
            selected.finishes,
            ensureIncluded: _finish,
          );
    final languageOptions = [
      ..._deckSupportedLanguages,
      if (!_deckSupportedLanguages.contains(_language)) _language,
    ];

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Escolher impressão exata'),
            Text(
              widget.card.name,
              style: text.bodySmall?.copyWith(color: AppTheme.muted),
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Buscar manualmente no Scryfall',
            onPressed: _openManualSearch,
            icon: const Icon(Icons.search),
          ),
        ],
      ),
      body: Column(
        children: [
          if (!_loading && _prints.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
              child: Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      decoration: const InputDecoration(
                        labelText: 'Filtrar edição ou número',
                        prefixIcon: Icon(Icons.filter_list, size: 18),
                        isDense: true,
                      ),
                      onChanged: (v) => setState(() => _filterQuery = v),
                    ),
                  ),
                  if (availableLanguages.length > 1) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 2,
                      child: DropdownButtonFormField<String>(
                        initialValue: availableLanguages.contains(_languageFilter)
                            ? _languageFilter
                            : '',
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Lista',
                          isDense: true,
                        ),
                        items: [
                          const DropdownMenuItem(
                            value: '',
                            child: Text('Todos'),
                          ),
                          for (final lang in availableLanguages)
                            DropdownMenuItem(
                              value: lang,
                              child: Text(languageLabel(lang)),
                            ),
                        ],
                        onChanged: (v) =>
                            setState(() => _languageFilter = v ?? ''),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          if (_stale && !_loading)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Text(
                'Exibindo impressões em cache vencido.',
                style: text.bodySmall?.copyWith(color: AppTheme.muted),
              ),
            ),
          if (_error != null && !_loading)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: Card(
                color: const Color(0xFF2B2118),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        _error!,
                        style: text.bodyMedium?.copyWith(color: AppTheme.accent),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          FilledButton.tonalIcon(
                            onPressed: _loadPrints,
                            icon: const Icon(Icons.refresh, size: 18),
                            label: const Text('Tentar novamente'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _openManualSearch,
                            icon: const Icon(Icons.search, size: 18),
                            label: const Text('Buscar manualmente'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          Expanded(
            child: _loading
                ? const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(),
                        SizedBox(height: 12),
                        Text('Buscando impressões no Scryfall…'),
                      ],
                    ),
                  )
                : filtered.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _prints.isEmpty
                                ? 'Nenhuma impressão encontrada para "${widget.card.name}".'
                                : 'Nenhuma impressão corresponde ao filtro atual.',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            alignment: WrapAlignment.center,
                            children: [
                              if (_prints.isEmpty && _error == null)
                                FilledButton.tonalIcon(
                                  onPressed: _loadPrints,
                                  icon: const Icon(Icons.refresh, size: 18),
                                  label: const Text('Tentar novamente'),
                                ),
                              OutlinedButton.icon(
                                onPressed: _openManualSearch,
                                icon: const Icon(Icons.search, size: 18),
                                label: const Text('Buscar manualmente'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                    itemCount: filtered.length,
                    itemBuilder: (context, index) {
                      final print = filtered[index];
                      final isSelected =
                          selected?.id.toLowerCase() == print.id.toLowerCase();
                      final isCurrent =
                          print.id.toLowerCase() == widget.card.scryfallId;
                      final printFinishes = _availableFinishesForNames(
                        print.finishes,
                      ).map(_deckFinishLabel).join(', ');
                      return Card(
                        margin: const EdgeInsets.symmetric(vertical: 4),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(
                            color: isSelected
                                ? AppTheme.accent
                                : Colors.white.withValues(alpha: 0.08),
                            width: isSelected ? 2 : 1,
                          ),
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => _selectPrint(print),
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Row(
                              children: [
                                CardPicture(print.thumbnailUri, width: 54),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              print.displayName,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: text.titleSmall?.copyWith(
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                          if (isCurrent) ...[
                                            const SizedBox(width: 6),
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 6,
                                                    vertical: 2,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: AppTheme.background,
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                              ),
                                              child: Text(
                                                'Atual',
                                                style: text.labelSmall
                                                    ?.copyWith(
                                                      color: AppTheme.accent,
                                                    ),
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                      Text(
                                        print.setName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: text.bodySmall?.copyWith(
                                          color: AppTheme.muted,
                                        ),
                                      ),
                                      Text(
                                        '${print.setCode.toUpperCase()} #${print.collectorNumber} • ${languageLabel(print.language)}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: text.bodySmall,
                                      ),
                                      Text(
                                        [
                                          printFinishes,
                                          if (print.variants.isNotEmpty)
                                            print.variants.join(', '),
                                        ].join(' · '),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: text.labelSmall?.copyWith(
                                          color: AppTheme.muted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Icon(
                                  isSelected
                                      ? Icons.check_circle
                                      : Icons.radio_button_unchecked,
                                  color: isSelected
                                      ? AppTheme.accent
                                      : AppTheme.muted,
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
          if (selected != null)
            Container(
              decoration: BoxDecoration(
                color: AppTheme.surface,
                border: Border(
                  top: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
                ),
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          CardPicture(selected.thumbnailUri, width: 34),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              _formatPrintSummary(
                                setCode: selected.setCode,
                                collectorNumber: selected.collectorNumber,
                                language: _language,
                                finish: _finish,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.titleSmall?.copyWith(
                                color: AppTheme.accent,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                        key: ValueKey('picker_lang_${selected.id}_$_language'),
                        initialValue: _language,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Idioma',
                          isDense: true,
                        ),
                        items: [
                          for (final code in languageOptions)
                            DropdownMenuItem(
                              value: code,
                              child: Text(languageLabel(code)),
                            ),
                        ],
                        onChanged: (v) {
                          if (v != null) setState(() => _language = v);
                        },
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          for (final option in selectedFinishes)
                            ChoiceChip(
                              label: Text(_deckFinishLabel(option)),
                              selected: _finish == option,
                              onSelected: (_) =>
                                  setState(() => _finish = option),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      FilledButton.icon(
                        onPressed: () => Navigator.pop(
                          context,
                          _PickedDeckPrint(
                            print: selected,
                            language: _language,
                            finish: _finish,
                          ),
                        ),
                        icon: const Icon(Icons.check),
                        label: const Text('Aplicar impressão'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _CardGroup {
  _CardGroup({required this.title, required this.items})
      : totalCount = items.fold<int>(0, (sum, i) => sum + i.card.quantity);
  final String title;
  final List<_GroupedCardItem> items;
  final int totalCount;
}

class _GroupedCardItem {
  const _GroupedCardItem(this.card, {this.isSecondary = false});
  final DeckCard card;
  final bool isSecondary;
}

class _CategoryEntry {
  const _CategoryEntry({
    required this.name,
    required this.primaryCount,
    required this.secondaryCount,
    required this.activePrimaryCount,
    required this.maybePrimaryCount,
    required this.sidePrimaryCount,
    required this.isCustom,
  });

  final String name;
  final int primaryCount;
  final int secondaryCount;
  final int activePrimaryCount;
  final int maybePrimaryCount;
  final int sidePrimaryCount;
  final bool isCustom;
}

class _CategoryManagerSheet extends StatefulWidget {
  const _CategoryManagerSheet({
    required this.store,
    required this.initialDeck,
    required this.initialCards,
    this.initialExcludedCategories = const {},
    required this.onChanged,
  });

  final CollectionStore store;
  final Deck initialDeck;
  final List<DeckCard> initialCards;
  final Set<String> initialExcludedCategories;
  final Future<void> Function() onChanged;

  @override
  State<_CategoryManagerSheet> createState() => _CategoryManagerSheetState();
}

class _CategoryManagerSheetState extends State<_CategoryManagerSheet> {
  late Deck _deck = widget.initialDeck;
  late List<DeckCard> _cards = widget.initialCards;
  late Set<String> _excludedCategories = Set<String>.from(
    widget.initialExcludedCategories,
  );
  bool _busy = false;

  Future<void> _saveExcludedCategories() async {
    try {
      await widget.store.writeCache(
        _DeckBuilderScreenState._excludedCacheKey(_deck.id!),
        CacheEntry(
          jsonEncode(_excludedCategories.toList()..sort()),
          DateTime.utc(2100),
        ),
      );
    } catch (_) {}
  }

  List<_CategoryEntry> get _entries {
    final names = <String>{
      ..._deck.customCategories,
      for (final card in _cards) ...card.categories,
    }.toList();
    names.sort(
      (a, b) => DeckCategorizer.compareCategories(
        a,
        b,
        customOrder: _deck.customCategories,
      ),
    );
    return [
      for (final name in names)
        _CategoryEntry(
          name: name,
          primaryCount: _cards
              .where((c) => c.primaryCategory == name)
              .fold<int>(0, (s, c) => s + c.quantity),
          secondaryCount: _cards
              .where(
                (c) =>
                    c.primaryCategory != name && c.categories.contains(name),
              )
              .fold<int>(0, (s, c) => s + c.quantity),
          activePrimaryCount: _cards
              .where(
                (c) =>
                    c.primaryCategory == name &&
                    (c.zone == DeckZone.commander ||
                        c.zone == DeckZone.mainboard),
              )
              .fold<int>(0, (s, c) => s + c.quantity),
          maybePrimaryCount: _cards
              .where(
                (c) =>
                    c.primaryCategory == name &&
                    c.zone == DeckZone.maybeboard,
              )
              .fold<int>(0, (s, c) => s + c.quantity),
          sidePrimaryCount: _cards
              .where(
                (c) =>
                    c.primaryCategory == name &&
                    c.zone == DeckZone.sideboard,
              )
              .fold<int>(0, (s, c) => s + c.quantity),
          isCustom: !DeckCategorizer.defaultCategories.contains(name),
        ),
    ];
  }

  Future<void> _refresh() async {
    final freshDeck = await widget.store.findDeck(_deck.id!);
    final freshCards = await widget.store.deckCards(_deck.id!);
    await widget.onChanged();
    if (!mounted) return;
    setState(() {
      if (freshDeck != null) _deck = freshDeck;
      _cards = freshCards;
    });
  }

  Future<void> _runAction(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      await _refresh();
    } catch (error) {
      if (mounted) showError(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _createCategory() async {
    final created = await showDialog<String>(
      context: context,
      builder: (_) => const _CategoryNameDialog(
        title: 'Nova categoria',
        labelText: 'Nome da categoria',
        hintText: 'Ex: Blink, Sacrifício, Tokens',
        confirmLabel: 'Criar',
      ),
    );
    if (created == null || created.isEmpty || !mounted) return;
    final duplicate = _entries.any(
      (e) => e.name.toLowerCase() == created.toLowerCase(),
    );
    if (duplicate) {
      showError(context, 'A categoria "$created" já existe neste deck.');
      return;
    }
    await _runAction(() => widget.store.createDeckCategory(_deck.id!, created));
  }

  Future<void> _renameCategory(String oldName) async {
    final renamed = await showDialog<String>(
      context: context,
      builder: (_) => _CategoryNameDialog(
        title: 'Renomear categoria',
        labelText: 'Novo nome',
        confirmLabel: 'Renomear',
        initialValue: oldName,
      ),
    );
    if (renamed == null ||
        renamed.isEmpty ||
        renamed == oldName ||
        !mounted) {
      return;
    }
    await _runAction(() async {
      final oldLower = oldName.trim().toLowerCase();
      final newLower = renamed.trim().toLowerCase();
      if (_excludedCategories.remove(oldLower)) {
        _excludedCategories.add(newLower);
        await _saveExcludedCategories();
      }
      await widget.store.renameDeckCategory(
        deckId: _deck.id!,
        oldName: oldName,
        newName: renamed,
      );
    });
  }

  Future<void> _toggleCategoryCounting(
    String categoryName,
    bool exclude,
  ) async {
    await _runAction(() async {
      final lower = categoryName.trim().toLowerCase();
      if (exclude) {
        _excludedCategories.add(lower);
      } else {
        _excludedCategories.remove(lower);
      }
      await _saveExcludedCategories();
      final fromZone = exclude ? DeckZone.mainboard : DeckZone.maybeboard;
      final toZone = exclude ? DeckZone.maybeboard : DeckZone.mainboard;
      for (final card in _cards) {
        if (card.primaryCategory == categoryName &&
            card.zone == fromZone &&
            card.id != null) {
          await widget.store.updateDeckCard(card.copyWith(zone: toZone));
        }
      }
    });
  }

  Future<void> _deleteCategory(_CategoryEntry entry) async {
    final affectedCards = _cards
        .where(
          (c) =>
              c.primaryCategory == entry.name ||
              c.categories.contains(entry.name),
        )
        .length;
    final fallbackOptions = <String>{
      'Outros',
      for (final item in _entries)
        if (item.name != entry.name) item.name,
    }.toList();
    var fallback = 'Outros';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('Excluir categoria?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                affectedCards == 0
                    ? 'Deseja remover a categoria "${entry.name}" deste deck?'
                    : 'A categoria "${entry.name}" está ligada a $affectedCards registro(s). Cartas principais serão movidas para a categoria escolhida abaixo.',
              ),
              if (affectedCards > 0) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: fallback,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Mover cartas principais para',
                  ),
                  items: fallbackOptions
                      .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) update(() => fallback = v);
                  },
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Excluir'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    await _runAction(() async {
      _excludedCategories.remove(entry.name.trim().toLowerCase());
      await _saveExcludedCategories();
      await widget.store.deleteDeckCategory(
        deckId: _deck.id!,
        categoryName: entry.name,
        fallbackCategory: fallback,
      );
    });
  }

  Future<void> _moveCategory(
    List<_CategoryEntry> items,
    int index,
    int delta,
  ) async {
    final target = index + delta;
    if (target < 0 || target >= items.length) return;
    if (DeckCategorizer.isCommanderCategory(items[index].name) ||
        DeckCategorizer.isCommanderCategory(items[target].name)) {
      return;
    }
    final ordered = [for (final item in items) item.name];
    final moved = ordered.removeAt(index);
    ordered.insert(target, moved);
    await _runAction(
      () => widget.store.reorderDeckCategories(
        deckId: _deck.id!,
        orderedCategories: ordered,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final items = _entries;
    final commanderCount = _cards
        .where((c) => c.zone == DeckZone.commander)
        .fold<int>(0, (s, c) => s + c.quantity);
    final mainboardCount = _cards
        .where((c) => c.zone == DeckZone.mainboard)
        .fold<int>(0, (s, c) => s + c.quantity);
    final sideboardCount = _cards
        .where((c) => c.zone == DeckZone.sideboard)
        .fold<int>(0, (s, c) => s + c.quantity);
    final maybeboardCount = _cards
        .where((c) => c.zone == DeckZone.maybeboard)
        .fold<int>(0, (s, c) => s + c.quantity);
    final activeCount = commanderCount + mainboardCount;
    final excludedTotal = sideboardCount + maybeboardCount;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.82,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Gerenciar categorias',
                      style: text.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: _busy ? null : _createCategory,
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Nova categoria'),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Crie, renomeie, exclua, reordene ou defina categorias fora da contagem principal.',
                style: text.bodySmall?.copyWith(color: AppTheme.muted),
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: AppTheme.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.08),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.check_circle_outline,
                          size: 16,
                          color: AppTheme.accent,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Contam no deck ($activeCount/${_deck.format.targetSize}): Comandante $commanderCount · Deck $mainboardCount',
                            style: text.bodySmall?.copyWith(
                              color: AppTheme.foreground,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        const Icon(
                          Icons.visibility_off_outlined,
                          size: 16,
                          color: AppTheme.muted,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Não contam ($excludedTotal): Sideboard $sideboardCount · Maybeboard $maybeboardCount',
                            style: text.bodySmall?.copyWith(
                              color: AppTheme.muted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              if (_busy) const LinearProgressIndicator(),
              if (items.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  child: Text(
                    'Nenhuma categoria ativa ou customizada neste deck ainda. Toque em "Nova categoria" para começar.',
                    textAlign: TextAlign.center,
                    style: text.bodyMedium?.copyWith(color: AppTheme.muted),
                  ),
                )
              else
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final entry = items[index];
                      final isDefaultFallback = entry.name == 'Outros';
                      final isCommanderCat =
                          DeckCategorizer.isCommanderCategory(entry.name);
                      final prevIsCommander =
                          index > 0 &&
                          DeckCategorizer.isCommanderCategory(
                            items[index - 1].name,
                          );
                      final excludedCardCount =
                          entry.maybePrimaryCount + entry.sidePrimaryCount;
                      final isExcluded =
                          !isCommanderCat &&
                          ((_excludedCategories.contains(
                                    entry.name.toLowerCase(),
                                  ) &&
                                  entry.activePrimaryCount == 0) ||
                              (entry.maybePrimaryCount > 0 &&
                                  entry.activePrimaryCount == 0));
                      final hasMixedZones =
                          entry.activePrimaryCount > 0 &&
                          excludedCardCount > 0;
                      final countLabel = entry.secondaryCount == 0
                          ? '${entry.primaryCount} ${entry.primaryCount == 1 ? 'carta' : 'cartas'}'
                          : '${entry.primaryCount} principais · ${entry.secondaryCount} secundárias';
                      return ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 4,
                        ),
                        title: Row(
                          children: [
                            if (isCommanderCat) ...[
                              const Icon(
                                Icons.shield_outlined,
                                size: 16,
                                color: AppTheme.accent,
                              ),
                              const SizedBox(width: 6),
                            ],
                            Flexible(
                              child: Text(
                                entry.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: text.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: isCommanderCat
                                      ? AppTheme.accent
                                      : null,
                                ),
                              ),
                            ),
                            if (entry.isCustom) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: AppTheme.background,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  'Custom',
                                  style: text.labelSmall?.copyWith(
                                    color: AppTheme.accent,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              countLabel,
                              style: text.bodySmall?.copyWith(
                                color: AppTheme.muted,
                              ),
                            ),
                            const SizedBox(height: 4),
                            if (isCommanderCat)
                              Text(
                                'Fixada no topo · Conta no deck',
                                style: text.labelSmall?.copyWith(
                                  color: AppTheme.accent,
                                  fontWeight: FontWeight.w600,
                                ),
                              )
                            else
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  ActionChip(
                                    key: ValueKey(
                                      'category-count-toggle-${entry.name}',
                                    ),
                                    visualDensity: VisualDensity.compact,
                                    materialTapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    avatar: Icon(
                                      isExcluded
                                          ? Icons.visibility_off_outlined
                                          : Icons.check_circle_outline,
                                      size: 14,
                                      color: isExcluded
                                          ? AppTheme.muted
                                          : AppTheme.accent,
                                    ),
                                    label: Text(
                                      isExcluded
                                          ? 'Não conta (Maybeboard)'
                                          : 'Conta no deck',
                                      style: text.labelSmall?.copyWith(
                                        color: isExcluded
                                            ? AppTheme.muted
                                            : AppTheme.accent,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    onPressed: _busy
                                        ? null
                                        : () => _toggleCategoryCounting(
                                            entry.name,
                                            !isExcluded,
                                          ),
                                  ),
                                  if (hasMixedZones)
                                    Text(
                                      '${entry.activePrimaryCount} no deck · $excludedCardCount fora',
                                      style: text.labelSmall?.copyWith(
                                        color: AppTheme.muted,
                                      ),
                                    ),
                                ],
                              ),
                          ],
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'Subir ${entry.name}',
                              visualDensity: VisualDensity.compact,
                              constraints: const BoxConstraints(
                                minWidth: 34,
                                minHeight: 34,
                              ),
                              padding: EdgeInsets.zero,
                              iconSize: 20,
                              onPressed:
                                  _busy ||
                                      index == 0 ||
                                      isCommanderCat ||
                                      prevIsCommander
                                  ? null
                                  : () => _moveCategory(items, index, -1),
                              icon: const Icon(Icons.arrow_upward),
                            ),
                            IconButton(
                              tooltip: 'Descer ${entry.name}',
                              visualDensity: VisualDensity.compact,
                              constraints: const BoxConstraints(
                                minWidth: 34,
                                minHeight: 34,
                              ),
                              padding: EdgeInsets.zero,
                              iconSize: 20,
                              onPressed:
                                  _busy ||
                                      index == items.length - 1 ||
                                      isCommanderCat
                                  ? null
                                  : () => _moveCategory(items, index, 1),
                              icon: const Icon(Icons.arrow_downward),
                            ),
                            IconButton(
                              tooltip: 'Renomear ${entry.name}',
                              visualDensity: VisualDensity.compact,
                              constraints: const BoxConstraints(
                                minWidth: 34,
                                minHeight: 34,
                              ),
                              padding: EdgeInsets.zero,
                              iconSize: 20,
                              onPressed:
                                  _busy || isDefaultFallback || isCommanderCat
                                  ? null
                                  : () => _renameCategory(entry.name),
                              icon: const Icon(Icons.edit_outlined),
                            ),
                            IconButton(
                              tooltip: 'Excluir ${entry.name}',
                              visualDensity: VisualDensity.compact,
                              constraints: const BoxConstraints(
                                minWidth: 34,
                                minHeight: 34,
                              ),
                              padding: EdgeInsets.zero,
                              iconSize: 20,
                              onPressed:
                                  _busy || isDefaultFallback || isCommanderCat
                                  ? null
                                  : () => _deleteCategory(entry),
                              icon: const Icon(Icons.delete_outline),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CategoryNameDialog extends StatefulWidget {
  const _CategoryNameDialog({
    required this.title,
    required this.labelText,
    required this.confirmLabel,
    this.hintText,
    this.initialValue = '',
  });

  final String title;
  final String labelText;
  final String confirmLabel;
  final String? hintText;
  final String initialValue;

  @override
  State<_CategoryNameDialog> createState() => _CategoryNameDialogState();
}

class _CategoryNameDialogState extends State<_CategoryNameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialValue,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: 32,
        decoration: InputDecoration(
          labelText: widget.labelText,
          hintText: widget.hintText,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _controller.text.trim()),
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}

class _ExternalSyncDialogOutcome {
  const _ExternalSyncDialogOutcome({
    this.syncResult,
    this.updatedLink,
    this.unlinked = false,
  });

  final DeckExternalSyncResult? syncResult;
  final DeckSourceLink? updatedLink;
  final bool unlinked;
}

class _ExternalSyncDialog extends StatefulWidget {
  const _ExternalSyncDialog({
    required this.store,
    required this.api,
    required this.deck,
    required this.currentCards,
    this.initialLink,
    this.catalog,
    this.httpClient,
    this.proxyBaseUrl,
  });

  final CollectionStore store;
  final ScryfallClient api;
  final Deck deck;
  final List<DeckCard> currentCards;
  final DeckSourceLink? initialLink;
  final LocalCatalog? catalog;
  final http.Client? httpClient;
  final String? proxyBaseUrl;

  @override
  State<_ExternalSyncDialog> createState() => _ExternalSyncDialogState();
}

class _ExternalSyncDialogState extends State<_ExternalSyncDialog> {
  late final TextEditingController _urlController = TextEditingController(
    text: widget.initialLink?.url ?? '',
  );
  late String _syncMode = DeckSyncMode.normalize(widget.initialLink?.syncMode);
  bool _checking = false;
  bool _applying = false;
  String? _error;
  ImportedDeckPayload? _payload;
  DeckSyncDiff? _diff;
  String? _checkedUrl;
  DeckSourceLink? _persistedUpToDateLink;
  int _applyCompleted = 0;
  int _applyTotal = 0;

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _checkDifferences() async {
    final url = _urlController.text.trim();
    if (url.isEmpty) {
      setState(() => _error = 'Informe a URL do deck externo.');
      return;
    }
    setState(() {
      _checking = true;
      _error = null;
      _diff = null;
      _payload = null;
      _checkedUrl = null;
    });
    try {
      final proxyBaseUrl =
          widget.proxyBaseUrl ??
          (kIsWeb
              ? await DeckImportService.resolveProxyBaseUrl(widget.store)
              : null);
      final payload = await DeckUrlImporter.fetchDeckFromUrl(
        url,
        client: widget.httpClient,
        proxyBaseUrl: proxyBaseUrl,
      );
      if (!mounted) return;
      if (payload.entries.isEmpty) {
        setState(() {
          _checking = false;
          _error = 'Nenhuma carta encontrada nesta URL.';
        });
        return;
      }
      final diff = DeckExternalSync.computeDiff(
        widget.currentCards,
        payload.entries,
      );
      DeckSourceLink? updatedLink;
      if (!diff.hasChanges &&
          widget.deck.id != null &&
          widget.initialLink != null &&
          widget.initialLink!.url == url) {
        updatedLink = widget.initialLink!.copyWith(
          url: url,
          source: payload.source ?? DeckExternalSync.inferSourceFromUrl(url),
          lastSyncedAt: DateTime.now().toUtc(),
          syncMode: _syncMode,
        );
        await DeckExternalSync.saveSourceLink(
          widget.store,
          widget.deck.id!,
          updatedLink,
        );
      }
      if (!mounted) return;
      setState(() {
        _checking = false;
        _payload = payload;
        _diff = diff;
        _checkedUrl = url;
        if (updatedLink != null) {
          _persistedUpToDateLink = updatedLink;
        }
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _checking = false;
        _error = error.toString();
      });
    }
  }

  Future<void> _applyChanges() async {
    final payload = _payload;
    final diff = _diff;
    final url = _checkedUrl;
    if (payload == null || diff == null || !diff.hasChanges || url == null) {
      return;
    }
    setState(() {
      _applying = true;
      _error = null;
      _applyCompleted = 0;
      _applyTotal = diff.added.length;
    });
    try {
      final result = await DeckExternalSync.applyExternalSync(
        store: widget.store,
        api: widget.api,
        deck: widget.deck,
        currentCards: widget.currentCards,
        incomingEntries: payload.entries,
        catalog: widget.catalog,
        sourceUrl: url,
        sourceName:
            payload.source ?? DeckExternalSync.inferSourceFromUrl(url),
        onProgress: (completed, total) {
          if (!mounted) return;
          setState(() {
            _applyCompleted = completed;
            _applyTotal = total;
          });
        },
      );
      DeckSourceLink? updatedLink = result.sourceLink;
      if (widget.deck.id != null &&
          updatedLink != null &&
          updatedLink.syncMode != _syncMode) {
        updatedLink = updatedLink.copyWith(syncMode: _syncMode);
        await DeckExternalSync.saveSourceLink(
          widget.store,
          widget.deck.id!,
          updatedLink,
        );
      }
      if (!mounted) return;
      Navigator.pop(
        context,
        _ExternalSyncDialogOutcome(
          syncResult: result,
          updatedLink: updatedLink,
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _applying = false;
        _error = error.toString();
      });
    }
  }

  Future<void> _unlinkSource() async {
    if (widget.deck.id != null) {
      await DeckExternalSync.clearSourceLink(widget.store, widget.deck.id!);
    }
    if (!mounted) return;
    Navigator.pop(context, const _ExternalSyncDialogOutcome(unlinked: true));
  }

  Future<void> _updateSyncMode(String nextMode) async {
    final normalized = DeckSyncMode.normalize(nextMode);
    setState(() => _syncMode = normalized);
    final deckId = widget.deck.id;
    final baseLink = _persistedUpToDateLink ?? widget.initialLink;
    if (deckId != null && baseLink != null) {
      final updated = baseLink.copyWith(syncMode: normalized);
      await DeckExternalSync.saveSourceLink(widget.store, deckId, updated);
      if (!mounted) return;
      setState(() => _persistedUpToDateLink = updated);
    }
  }

  List<String> _diffSummaryParts(DeckSyncDiff diff) => [
    if (diff.added.isNotEmpty)
      '+${diff.added.length} ${diff.added.length == 1 ? 'adicionada' : 'adicionadas'}',
    if (diff.removed.isNotEmpty)
      '-${diff.removed.length} ${diff.removed.length == 1 ? 'removida' : 'removidas'}',
    if (diff.changed.isNotEmpty)
      '~${diff.changed.length} ${diff.changed.length == 1 ? 'quantidade' : 'quantidades'}',
  ];

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final busy = _checking || _applying;
    final diff = _diff;

    return PopScope(
      canPop: !busy,
      child: AlertDialog(
        title: const Text('Sincronizar com URL externa'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.initialLink != null) ...[
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          widget.initialLink!.lastSyncedAt != null
                              ? '${widget.initialLink!.source} · sincronizado em ${_DeckBuilderScreenState._formatDateBr(widget.initialLink!.lastSyncedAt!)}'
                              : 'Vinculado a ${widget.initialLink!.source}',
                          style: text.bodySmall?.copyWith(color: AppTheme.accent),
                        ),
                        TextButton(
                          onPressed: busy ? null : _unlinkSource,
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: const Text('Desvincular'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                  ],
                  TextField(
                    key: const Key('sync-url-field'),
                    controller: _urlController,
                    enabled: !busy,
                    decoration: const InputDecoration(
                      labelText: 'URL do deck externo',
                      hintText:
                          'https://archidekt.com/decks/... ou moxfield.com/decks/...',
                    ),
                    onChanged: (_) {
                      if (_diff != null || _error != null) {
                        setState(() {
                          _diff = null;
                          _payload = null;
                          _checkedUrl = null;
                          _error = null;
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Modo de sincronização',
                    style: text.labelMedium?.copyWith(color: AppTheme.muted),
                  ),
                  const SizedBox(height: 6),
                  SegmentedButton<String>(
                    key: const Key('sync-mode-selector'),
                    segments: const [
                      ButtonSegment<String>(
                        value: DeckSyncMode.pull,
                        label: Text('Pull'),
                      ),
                      ButtonSegment<String>(
                        value: DeckSyncMode.push,
                        label: Text('Push'),
                      ),
                      ButtonSegment<String>(
                        value: DeckSyncMode.twoWay,
                        label: Text('Two-way'),
                      ),
                    ],
                    selected: {_syncMode},
                    onSelectionChanged: busy
                        ? null
                        : (selected) {
                            if (selected.isEmpty) return;
                            _updateSyncMode(selected.first);
                          },
                  ),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilledButton.tonalIcon(
                      key: const Key('sync-check-diff-button'),
                      onPressed: busy ? null : _checkDifferences,
                      icon: const Icon(Icons.compare_arrows, size: 18),
                      label: const Text('Verificar diferenças'),
                    ),
                  ),
                  if (_checking) ...[
                    const SizedBox(height: 10),
                    const LinearProgressIndicator(),
                    const SizedBox(height: 6),
                    Text(
                      'Consultando deck externo...',
                      style: text.bodySmall?.copyWith(color: AppTheme.muted),
                    ),
                  ],
                  if (_applying) ...[
                    const SizedBox(height: 10),
                    LinearProgressIndicator(
                      value: _applyTotal > 0
                          ? (_applyCompleted / _applyTotal).clamp(0.0, 1.0)
                          : null,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _applyTotal > 0
                          ? 'Aplicando alterações ($_applyCompleted/$_applyTotal)...'
                          : 'Aplicando alterações...',
                      style: text.bodySmall?.copyWith(color: AppTheme.muted),
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF3F1D1D),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        _error!,
                        style: text.bodySmall?.copyWith(
                          color: const Color(0xFFFCA5A5),
                        ),
                      ),
                    ),
                  ],
                  if (diff != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      key: const Key('sync-diff-summary'),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppTheme.background,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.08),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            diff.hasChanges
                                ? _diffSummaryParts(diff).join(' · ')
                                : 'Deck já está sincronizado com a origem.',
                            style: text.titleSmall?.copyWith(
                              color: diff.hasChanges
                                  ? AppTheme.accent
                                  : const Color(0xFF81C784),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (diff.hasChanges) ...[
                            const SizedBox(height: 8),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxHeight: 200),
                              child: SingleChildScrollView(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    for (final item in diff.added)
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 2,
                                        ),
                                        child: Text(
                                          '+ ${item.newQty}× ${item.name} (${item.zone.label})',
                                          style: text.bodySmall?.copyWith(
                                            color: const Color(0xFF81C784),
                                          ),
                                        ),
                                      ),
                                    for (final item in diff.changed)
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 2,
                                        ),
                                        child: Text(
                                          '~ ${item.name}: ${item.oldQty}× → ${item.newQty}× (${item.zone.label})',
                                          style: text.bodySmall?.copyWith(
                                            color: AppTheme.accent,
                                          ),
                                        ),
                                      ),
                                    for (final item in diff.removed)
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 2,
                                        ),
                                        child: Text(
                                          '- ${item.oldQty}× ${item.name} (${item.zone.label})',
                                          style: text.bodySmall?.copyWith(
                                            color: const Color(0xFFFCA5A5),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: busy
                ? null
                : () => Navigator.pop(
                    context,
                    _persistedUpToDateLink != null
                        ? _ExternalSyncDialogOutcome(
                            updatedLink: _persistedUpToDateLink,
                          )
                        : null,
                  ),
            child: const Text('Fechar'),
          ),
          FilledButton(
            key: const Key('sync-apply-button'),
            onPressed: (!busy && diff != null && diff.hasChanges)
                ? _applyChanges
                : null,
            child: const Text('Aplicar alterações'),
          ),
        ],
      ),
    );
  }
}

class _PlatformExportDialog extends StatefulWidget {
  const _PlatformExportDialog({required this.cards});

  final List<DeckCard> cards;

  @override
  State<_PlatformExportDialog> createState() => _PlatformExportDialogState();
}

class _PlatformExportDialogState extends State<_PlatformExportDialog> {
  DeckExportPlatform _selectedPlatform = DeckExportPlatform.archidekt;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final exported = DeckExternalSync.exportDeck(
      widget.cards,
      _selectedPlatform,
    );

    return AlertDialog(
      title: const Text('Exportar para plataforma'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final platform in DeckExportPlatform.values)
                      ChoiceChip(
                        key: Key('export-platform-${platform.name}'),
                        label: Text(platform.label),
                        selected: _selectedPlatform == platform,
                        onSelected: (_) =>
                            setState(() => _selectedPlatform = platform),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  _selectedPlatform.hint,
                  style: text.bodySmall?.copyWith(color: AppTheme.muted),
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppTheme.background,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.08),
                    ),
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 240),
                    child: SingleChildScrollView(
                      child: SelectableText(
                        key: const Key('export-platform-preview'),
                        exported.trim().isEmpty
                            ? 'Nenhuma carta neste deck.'
                            : exported,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Fechar'),
        ),
        FilledButton.icon(
          key: const Key('export-platform-copy-button'),
          onPressed: exported.trim().isEmpty
              ? null
              : () async {
                  await Clipboard.setData(ClipboardData(text: exported));
                  if (context.mounted) {
                    Navigator.pop(context, _selectedPlatform.label);
                  }
                },
          icon: const Icon(Icons.copy, size: 18),
          label: const Text('Copiar lista'),
        ),
      ],
    );
  }
}

class _VisualDeckCardTile extends StatelessWidget {
  const _VisualDeckCardTile({
    super.key,
    required this.item,
    required this.owned,
    required this.onTap,
    this.onEdit,
    this.selected = false,
    this.fillHeight = false,
  });

  final _GroupedCardItem item;
  final int owned;
  final VoidCallback onTap;
  final VoidCallback? onEdit;
  final bool selected;
  final bool fillHeight;

  @override
  Widget build(BuildContext context) {
    final card = item.card;
    final hasEnough = owned >= card.quantity;
    final ownershipColor = hasEnough
        ? const Color(0xFF4ADE80)
        : (owned > 0 ? const Color(0xFFFBBF24) : AppTheme.muted);
    final borderColor = selected
        ? AppTheme.accent
        : (card.colorTag != DeckCardTag.none
              ? Color(card.colorTag.colorValue)
              : Colors.white12);

    final artWidget = ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Stack(
        fit: StackFit.expand,
        children: [
          CardPicture(card.imageUri ?? card.thumbnailUri, width: 140),
          Positioned(
            top: 6,
            right: 6,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.78),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                '${card.quantity}×',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
          Positioned(
            bottom: 6,
            left: 6,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.78),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                '$owned/${card.quantity}',
                style: TextStyle(
                  color: ownershipColor,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          if (onEdit != null)
            Positioned(
              bottom: 4,
              right: 4,
              child: Material(
                color: Colors.black.withValues(alpha: 0.72),
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: onEdit,
                  child: const Padding(
                    padding: EdgeInsets.all(4),
                    child: Icon(Icons.edit_outlined, size: 14, color: Colors.white),
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    return Opacity(
      opacity: item.isSecondary ? 0.65 : 1.0,
      child: Material(
        color: AppTheme.background,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: borderColor, width: selected ? 1.8 : 1.0),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(5),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (fillHeight)
                  Expanded(child: artWidget)
                else
                  AspectRatio(aspectRatio: 63 / 88, child: artWidget),
                const SizedBox(height: 4),
                Text(
                  card.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _QuickAddSheet extends StatefulWidget {
  const _QuickAddSheet({
    super.key,
    required this.targetZone,
    required this.initialDeckCards,
    required this.api,
    required this.store,
    required this.catalog,
    required this.usdToBrl,
    required this.brlMultiplier,
    required this.currency,
    required this.onAddCard,
  });

  final DeckZone targetZone;
  final List<DeckCard> initialDeckCards;
  final ScryfallClient api;
  final CollectionStore store;
  final LocalCatalog? catalog;
  final double usdToBrl;
  final double brlMultiplier;
  final DisplayCurrency currency;
  final Future<List<DeckCard>> Function(CardPrint card) onAddCard;

  @override
  State<_QuickAddSheet> createState() => _QuickAddSheetState();
}

class _QuickAddSheetState extends State<_QuickAddSheet> {
  final TextEditingController _searchCtrl = TextEditingController();
  late List<DeckCard> _deckCards = widget.initialDeckCards;
  List<CardPrint> _results = const [];
  final Set<String> _addingIds = {};
  bool _searching = false;
  bool _hasSearched = false;
  String? _error;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  int _countInDeck(CardPrint card) {
    final lowerName = card.displayName.trim().toLowerCase();
    return _deckCards
        .where(
          (c) =>
              (c.zone == widget.targetZone ||
                  (widget.targetZone == DeckZone.mainboard &&
                      c.zone == DeckZone.commander)) &&
              (c.scryfallId == card.id ||
                  c.name.trim().toLowerCase() == lowerName),
        )
        .fold<int>(0, (s, c) => s + c.quantity);
  }

  Future<List<CardPrint>> _offlineFallbackSearch(String query) async {
    final q = query.trim().toLowerCase();
    final found = <String, CardPrint>{};
    final cat = widget.catalog;
    if (cat != null && cat.ready) {
      for (final card in cat.cards.values) {
        if (card.displayName.toLowerCase().contains(q) ||
            card.name.toLowerCase().contains(q)) {
          found[card.id] = card;
          if (found.length >= 40) break;
        }
      }
    }
    if (found.length < 40) {
      final colCards = await widget.store.list();
      for (final c in colCards) {
        if (c.cardJson == null) continue;
        if (c.name.toLowerCase().contains(q)) {
          try {
            final print = CardPrint(
              Map<String, dynamic>.from(jsonDecode(c.cardJson!) as Map),
            );
            found[print.id] = print;
            if (found.length >= 40) break;
          } catch (_) {}
        }
      }
    }
    return found.values.toList(growable: false);
  }

  Future<void> _runSearch() async {
    final query = _searchCtrl.text.trim();
    if (query.isEmpty) return;
    setState(() {
      _searching = true;
      _hasSearched = true;
      _error = null;
    });
    try {
      var prints = <CardPrint>[];
      try {
        final res = await widget.api.searchPrints(query, maxPages: 1);
        prints = res.value;
      } catch (_) {
        prints = await _offlineFallbackSearch(query);
      }
      if (prints.isEmpty) {
        prints = await _offlineFallbackSearch(query);
      }
      if (!mounted) return;
      setState(() {
        _results = prints;
        _searching = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _searching = false;
      });
    }
  }

  Future<void> _handleAdd(CardPrint card) async {
    if (_addingIds.contains(card.id)) return;
    setState(() => _addingIds.add(card.id));
    try {
      final updated = await widget.onAddCard(card);
      if (!mounted) return;
      setState(() => _deckCards = updated);
    } finally {
      if (mounted) {
        setState(() => _addingIds.remove(card.id));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.78,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 8, 8),
                child: Row(
                  children: [
                    const Icon(
                      Icons.playlist_add_rounded,
                      color: AppTheme.accent,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Quick Add · ${widget.targetZone.label}',
                        style: text.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Concluir',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _searchCtrl,
                        autofocus: true,
                        decoration: const InputDecoration(
                          labelText: 'Buscar carta (nome ou termo)',
                          hintText: 'Ex: Sol Ring, Arcane Signet…',
                          prefixIcon: Icon(Icons.search, size: 18),
                          isDense: true,
                        ),
                        onSubmitted: (_) => _runSearch(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: _searching ? null : _runSearch,
                      child: const Text('Buscar'),
                    ),
                  ],
                ),
              ),
              if (_searching) const LinearProgressIndicator(),
              Expanded(
                child: _error != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Text(_error!, textAlign: TextAlign.center),
                        ),
                      )
                    : !_hasSearched
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            'Digite o nome de uma carta e toque em Buscar. Use +1 para adicionar várias cópias seguidas sem fechar esta janela.',
                            textAlign: TextAlign.center,
                            style: text.bodyMedium?.copyWith(
                              color: AppTheme.muted,
                            ),
                          ),
                        ),
                      )
                    : _results.isEmpty && !_searching
                    ? Center(
                        child: Text(
                          'Nenhuma carta encontrada para "${_searchCtrl.text.trim()}".',
                          style: text.bodyMedium?.copyWith(
                            color: AppTheme.muted,
                          ),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                        itemCount: _results.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (context, index) {
                          final card = _results[index];
                          final inDeck = _countInDeck(card);
                          final unitUsd = card.priceUsd(
                            _defaultFinishForPrint(card),
                          );
                          final priceLabel = unitUsd == null
                              ? null
                              : PriceService.formatCardPriceSummary(
                                  unitUsd,
                                  usdToBrl: widget.usdToBrl,
                                  multiplier: widget.brlMultiplier,
                                  currency: widget.currency,
                                );
                          final busy = _addingIds.contains(card.id);
                          return ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 4,
                            ),
                            leading: CardPicture(card.thumbnailUri, width: 40),
                            title: Text(
                              card.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  [
                                    '${card.setCode.toUpperCase()} · #${card.collectorNumber}',
                                    if (priceLabel != null) priceLabel,
                                  ].join(' · '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: text.bodySmall?.copyWith(
                                    color: AppTheme.muted,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: inDeck > 0
                                        ? AppTheme.accent.withValues(
                                            alpha: 0.16,
                                          )
                                        : AppTheme.surface,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    '$inDeck× no deck',
                                    style: text.labelSmall?.copyWith(
                                      color: inDeck > 0
                                          ? AppTheme.accent
                                          : AppTheme.muted,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            trailing: FilledButton.tonal(
                              key: Key('quick-add-plus-${card.id}'),
                              onPressed: busy ? null : () => _handleAdd(card),
                              child: const Text('+1'),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
