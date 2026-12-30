import 'dart:async';
import 'dart:convert';

import '../../core/app_theme.dart';
import '../../core/external_url.dart';
import '../../domain/named_collection.dart';
import '../../domain/price_service.dart';
import '../../data/official_images.dart';
import 'collection_picker.dart';
import 'export_sheet.dart';
import 'package:flutter/material.dart';

import '../../data/api_cache.dart';
import '../../data/collection_store.dart';
import '../../data/scryfall_client.dart';
import '../../data/sync_client.dart';
import '../../data/trade_client.dart';
import '../../domain/collection_card.dart';
import '../cards/search_screen.dart';
import '../decks/deck_picker.dart';
import '../shared/card_widgets.dart';

class _PortfolioSnapshot {
  const _PortfolioSnapshot({
    required this.ts,
    required this.usd,
    required this.brl,
  });

  final int ts;
  final double usd;
  final double brl;

  Map<String, dynamic> toJson() => {'ts': ts, 'usd': usd, 'brl': brl};

  static _PortfolioSnapshot? fromJson(Map<String, dynamic> json) {
    final ts = (json['ts'] as num?)?.toInt();
    final usd = (json['usd'] as num?)?.toDouble();
    final brl = (json['brl'] as num?)?.toDouble();
    if (ts == null || usd == null || brl == null) return null;
    if (!usd.isFinite || !brl.isFinite) return null;
    return _PortfolioSnapshot(ts: ts, usd: usd, brl: brl);
  }
}

class CollectionScreen extends StatefulWidget {
  const CollectionScreen({super.key, required this.store, required this.api});
  final CollectionStore store;
  final ScryfallClient api;
  @override
  State<CollectionScreen> createState() => _CollectionScreenState();
}

class _CollectionScreenState extends State<CollectionScreen> {
  static const String portfolioSnapshotsCacheKey =
      'mtg-local:portfolio_snapshots';

  List<CollectionCard> _cards = [];
  List<NamedCollection> _collections = [];
  int _collectionId = 0;
  String _query = '', _sort = 'Nome';
  Map<String, String> _filters = const {};
  List<CollectionCard>? _cachedVisible;
  List<CollectionCard>? _cachedCardsRef;
  String? _cachedQuery;
  String? _cachedSort;
  Map<String, String>? _cachedFiltersRef;
  bool _loading = true;
  bool _refreshingPrices = false;
  bool? _gridOverride;
  int _loadGeneration = 0;
  String? _error;
  FxRateSnapshot? _fxRate;
  double _brlMultiplier = 1.0;
  DisplayCurrency _currency = DisplayCurrency.usd;
  Map<int, int> _haveByCardId = const {};
  Map<String, int> _haveByNaturalKey = const {};
  List<_PortfolioSnapshot> _portfolioSnapshots = const [];

  double get _usdToBrl => _fxRate?.usdToBrl ?? PriceService.defaultUsdToBrl;

  int _haveQuantityFor(CollectionCard card) {
    if (card.id != null && _haveByCardId.containsKey(card.id)) {
      return _haveByCardId[card.id]!;
    }
    final key =
        '${card.scryfallId.toLowerCase()}|${card.setCode.toLowerCase()}|${card.collectorNumber}|${card.language.toLowerCase()}|${card.finish.name}';
    return _haveByNaturalKey[key] ?? 0;
  }

  Future<void> _loadTradeHaveIndex() async {
    try {
      final binder = await TradeClient(store: widget.store).loadLocalBinder();
      final byId = <int, int>{};
      final byKey = <String, int>{};
      for (final item in binder.have) {
        if (item.collectionCardId != null) {
          byId[item.collectionCardId!] =
              (byId[item.collectionCardId!] ?? 0) + item.quantity;
        }
        byKey[item.naturalKey] = (byKey[item.naturalKey] ?? 0) + item.quantity;
      }
      if (!mounted) return;
      setState(() {
        _haveByCardId = byId;
        _haveByNaturalKey = byKey;
      });
    } catch (_) {}
  }

  bool _isGrid(double width) => _gridOverride ?? (width >= 900);

  @override
  void initState() {
    super.initState();
    _load();
    unawaited(_loadPricing());
    unawaited(_loadTradeHaveIndex());
  }

  Future<void> _loadPricing() async {
    try {
      final results = await Future.wait<Object>([
        PriceService.loadUsdToBrlRate(widget.store),
        PriceService.loadBrlMultiplier(widget.store),
        PriceService.loadDisplayCurrency(widget.store),
      ]);
      if (!mounted) return;
      setState(() {
        _fxRate = results[0] as FxRateSnapshot;
        _brlMultiplier = results[1] as double;
        _currency = results[2] as DisplayCurrency;
      });
    } catch (_) {}
  }

  Future<void> _setCurrency(DisplayCurrency next) async {
    if (_currency == next) return;
    setState(() => _currency = next);
    try {
      await PriceService.saveDisplayCurrency(widget.store, next);
    } catch (_) {}
  }

  String _formatPrice(double usd) => PriceService.formatPrimaryPrice(
    usd,
    currency: _currency,
    usdToBrl: _usdToBrl,
    multiplier: _brlMultiplier,
  );

  Future<List<_PortfolioSnapshot>> _readPortfolioSnapshots() async {
    try {
      final entry = await widget.store.readCache(portfolioSnapshotsCacheKey);
      if (entry == null || entry.body.trim().isEmpty) return const [];
      final decoded = jsonDecode(entry.body);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((m) => _PortfolioSnapshot.fromJson(m.cast<String, dynamic>()))
          .whereType<_PortfolioSnapshot>()
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> _recordPortfolioSnapshot(
    List<CollectionCard> allCards, {
    required bool forceAppend,
  }) async {
    final hasPriced = allCards.any((c) => c.unitPriceUsd != null);
    if (!hasPriced) return;
    final totalUsd = allCards.fold<double>(
      0,
      (sum, c) => sum + (c.unitPriceUsd ?? 0) * c.quantity,
    );
    final totalBrl = PriceService.estimateBrl(
      totalUsd,
      usdToBrl: _usdToBrl,
      multiplier: _brlMultiplier,
    );
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    final current = await _readPortfolioSnapshots();
    var next = List<_PortfolioSnapshot>.from(current);
    final snap = _PortfolioSnapshot(ts: nowMs, usd: totalUsd, brl: totalBrl);
    const tenMinutesMs = 10 * 60 * 1000;
    if (!forceAppend &&
        next.isNotEmpty &&
        (nowMs - next.last.ts) < tenMinutesMs) {
      next[next.length - 1] = snap;
    } else {
      next.add(snap);
    }
    if (next.length > 60) {
      next = next.sublist(next.length - 60);
    }
    try {
      await widget.store.writeCache(
        portfolioSnapshotsCacheKey,
        CacheEntry(
          jsonEncode(next.map((e) => e.toJson()).toList()),
          DateTime.utc(2099),
        ),
      );
    } catch (_) {}
    if (!mounted) return;
    setState(() => _portfolioSnapshots = next);
  }

  Future<void> _load({bool recordSnapshot = true}) async {
    final generation = ++_loadGeneration;
    final collectionId = _collectionId;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final groups = await widget.store.collections();
      final cards = await widget.store.list(
        collectionId: collectionId == 0 ? null : collectionId,
      );
      if (!mounted || generation != _loadGeneration) return;
      OfficialImages.prefetch(cards.map((c) => c.thumbnailUri));
      final existingSnaps = await _readPortfolioSnapshots();
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _cards = cards;
        _collections = groups;
        _portfolioSnapshots = existingSnaps;
        _loading = false;
        _error = null;
      });
      if (recordSnapshot) {
        final allCards = collectionId == 0 ? cards : await widget.store.list();
        if (mounted && generation == _loadGeneration) {
          await _recordPortfolioSnapshot(allCards, forceAppend: false);
        }
      }
    } catch (error) {
      if (mounted && generation == _loadGeneration)
        setState(() {
          _error = error.toString();
          _loading = false;
        });
    }
  }

  Future<void> _refreshCollectionPrices() async {
    if (_refreshingPrices || _cards.isEmpty) return;
    setState(() => _refreshingPrices = true);
    try {
      final prints = await widget.api.fetchCollectionPrintsBatch(
        _cards.map((c) => c.scryfallId),
      );
      if (!mounted) return;
      if (prints.isEmpty) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text(
                'Nenhuma carta com Scryfall ID válido para atualizar.',
              ),
            ),
          );
        return;
      }
      final map = {
        for (final p in prints) p.id.toLowerCase(): jsonEncode(p.raw),
      };
      final updated = await widget.store.updateCollectionCardPrices(map);
      try {
        final session = await SyncClient(store: widget.store).loadSession();
        await TradeClient(store: widget.store).propagateCollectionPrices(
          {for (final p in prints) p.id.toLowerCase(): p},
          session: session,
        );
      } catch (_) {}
      await _load(recordSnapshot: false);
      final allCards = await widget.store.list();
      await _recordPortfolioSnapshot(allCards, forceAppend: true);
      await _loadTradeHaveIndex();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              '$updated registros atualizados com cotações do Scryfall.',
            ),
          ),
        );
    } catch (error) {
      if (mounted) showError(context, error);
    } finally {
      if (mounted) setState(() => _refreshingPrices = false);
    }
  }

  bool _matches(CollectionCard card, String normalizedQuery) {
    if (normalizedQuery.isNotEmpty &&
        !card.name.toLowerCase().contains(normalizedQuery)) {
      return false;
    }
    for (final filter in _filters.entries) {
      if (filter.value.isEmpty) continue;
      final ok = switch (filter.key) {
        'Edição' => card.setCode == filter.value,
        'Cor' =>
          filter.value == 'C'
              ? card.colors.isEmpty && card.cardJson != null
              : card.colors.contains(filter.value),
        'Raridade' => card.rarity == filter.value,
        'Tipo' => card.typeLine.contains(filter.value),
        'Acabamento' => card.finish.name == filter.value,
        'Idioma' => card.language == filter.value,
        _ => true,
      };
      if (!ok) return false;
    }
    return true;
  }

  int _compareNullablePrice(
    double? a,
    double? b, {
    required bool descending,
  }) {
    if (a == null && b == null) return 0;
    if (a == null) return 1;
    if (b == null) return -1;
    return descending ? b.compareTo(a) : a.compareTo(b);
  }

  List<CollectionCard> get _visible {
    if (_cachedVisible != null &&
        identical(_cachedCardsRef, _cards) &&
        _cachedQuery == _query &&
        _cachedSort == _sort &&
        identical(_cachedFiltersRef, _filters)) {
      return _cachedVisible!;
    }
    final normalizedQuery = _query.toLowerCase();
    final result = _cards
        .where((card) => _matches(card, normalizedQuery))
        .toList();
    result.sort((a, b) {
      final comparison = switch (_sort) {
        'Maior valor' => _compareNullablePrice(
          a.unitPriceUsd,
          b.unitPriceUsd,
          descending: true,
        ),
        'Menor valor' => _compareNullablePrice(
          a.unitPriceUsd,
          b.unitPriceUsd,
          descending: false,
        ),
        'Valor total' => _compareNullablePrice(
          a.unitPriceUsd == null ? null : a.unitPriceUsd! * a.quantity,
          b.unitPriceUsd == null ? null : b.unitPriceUsd! * b.quantity,
          descending: true,
        ),
        'Quantidade' => b.quantity.compareTo(a.quantity),
        'Edição' => a.setName.compareTo(b.setName),
        'Data adicionada' => b.dateAdded.compareTo(a.dateAdded),
        _ => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      };
      if (comparison != 0) return comparison;
      final nameCmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      if (nameCmp != 0) return nameCmp;
      return (a.id ?? 0).compareTo(b.id ?? 0);
    });
    final frozen = List<CollectionCard>.unmodifiable(result);
    _cachedCardsRef = _cards;
    _cachedQuery = _query;
    _cachedSort = _sort;
    _cachedFiltersRef = _filters;
    _cachedVisible = frozen;
    return frozen;
  }

  Future<void> _filterSheet() async {
    final draft = Map<String, String>.from(_filters);
    final types = [
      'Creature',
      'Instant',
      'Sorcery',
      'Artifact',
      'Enchantment',
      'Land',
      'Planeswalker',
      'Battle',
      'Tribal',
      'Kindred',
    ];
    final options = <String, List<String>>{
      'Edição': _cards.map((c) => c.setCode).toSet().toList()..sort(),
      'Cor': ['W', 'U', 'B', 'R', 'G', 'C'],
      'Raridade':
          _cards
              .map((c) => c.rarity)
              .where((r) => r.isNotEmpty)
              .toSet()
              .toList()
            ..sort(),
      'Tipo': types
          .where((t) => _cards.any((c) => c.typeLine.contains(t)))
          .toList(),
      'Acabamento': CardFinish.values.map((f) => f.name).toList(),
      'Idioma': _cards.map((c) => c.language).toSet().toList()..sort(),
    };
    for (final option in options.entries) {
      if (!option.value.contains(draft[option.key])) draft[option.key] = '';
    }
    final result = await showModalBottomSheet<Map<String, String>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => SafeArea(
          child: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Filtros',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  for (final option in options.entries)
                    DropdownButtonFormField<String>(
                      initialValue: draft[option.key] ?? '',
                      decoration: InputDecoration(labelText: option.key),
                      items: ['', ...option.value]
                          .map(
                            (value) => DropdownMenuItem(
                              value: value,
                              child: Text(
                                value.isEmpty
                                    ? 'Todos'
                                    : option.key == 'Idioma'
                                    ? languageLabel(value)
                                    : option.key == 'Acabamento'
                                    ? finishLabel(
                                        CardFinish.values.byName(value),
                                      )
                                    : value,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (value) => draft[option.key] = value!,
                    ),
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: () => Navigator.pop(context, draft),
                    child: const Text('Aplicar filtros'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context, <String, String>{}),
                    child: const Text('Limpar filtros'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (mounted && result != null) {
      setState(() => _filters = Map<String, String>.unmodifiable(result));
    }
  }

  Future<void> _add() async {
    var targetCollectionId = _collectionId;
    if (targetCollectionId == 0) {
      if (_collections.length <= 1) {
        targetCollectionId = 1;
      } else {
        final chosen = await chooseCollection(context, widget.store);
        if (chosen == null || !mounted) return;
        targetCollectionId = chosen.id;
      }
    }
    await Navigator.push<CollectionCard>(
      context,
      MaterialPageRoute(
        builder: (_) => SearchScreen(
          store: widget.store,
          api: widget.api,
          collectionId: targetCollectionId,
        ),
      ),
    );
    if (mounted) await _load();
  }

  String _currentCollectionName() {
    for (final c in _collections) {
      if (c.id == _collectionId) return c.name;
    }
    return 'Pasta';
  }

  Future<void> _renameCurrentCollection() async {
    if (_collectionId <= 1) return;
    final currentName = _currentCollectionName();
    final formKey = GlobalKey<FormState>();
    var draftName = currentName;
    String? serverError;
    var busy = false;
    final renamed = await showDialog<NamedCollection>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, update) => PopScope(
          canPop: !busy,
          child: AlertDialog(
            title: const Text('Renomear pasta'),
            content: Form(
              key: formKey,
              child: TextFormField(
                initialValue: currentName,
                enabled: !busy,
                autofocus: true,
                maxLength: 80,
                decoration: InputDecoration(
                  labelText: 'Nome da pasta',
                  errorText: serverError,
                ),
                onChanged: (value) => draftName = value,
                validator: (value) => (value == null || value.trim().isEmpty)
                    ? 'Informe um nome válido para a coleção.'
                    : null,
              ),
            ),
            actions: [
              TextButton(
                onPressed: busy ? null : () => Navigator.pop(dialogContext),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: busy
                    ? null
                    : () async {
                        if (formKey.currentState?.validate() != true) return;
                        update(() {
                          busy = true;
                          serverError = null;
                        });
                        try {
                          final updated = await widget.store.renameCollection(
                            _collectionId,
                            draftName,
                          );
                          if (dialogContext.mounted) {
                            Navigator.pop(dialogContext, updated);
                          }
                        } catch (error) {
                          if (dialogContext.mounted) {
                            update(() {
                              busy = false;
                              serverError = error is ArgumentError
                                  ? '${error.message}'
                                  : error.toString();
                            });
                          }
                        }
                      },
                child: const Text('Salvar'),
              ),
            ],
          ),
        ),
      ),
    );
    if (renamed != null && mounted) {
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(content: Text('Pasta renomeada para "${renamed.name}".')),
          );
      }
    }
  }

  Future<void> _deleteCurrentCollection() async {
    if (_collectionId <= 1) return;
    final currentName = _currentCollectionName();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Excluir pasta "$currentName"?'),
        content: const Text(
          'Todas as cartas desta pasta serão movidas com segurança para "Minha coleção".',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      final moved = await widget.store.deleteCollection(_collectionId);
      if (!mounted) return;
      setState(() {
        _collectionId = 1;
        _filters = const {};
      });
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                moved > 0
                    ? 'Pasta excluída. $moved cartas movidas para "Minha coleção".'
                    : 'Pasta "$currentName" excluída.',
              ),
            ),
          );
      }
    } catch (error) {
      if (mounted) showError(context, error);
    }
  }

  Future<void> _details(CollectionCard initial) async {
    var card = initial;
    var busy = false;
    var mutated = false;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      isDismissible: true,
      enableDrag: true,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          Future<void> change(int delta) async {
            if (busy) return;
            final next = card.quantity + delta;
            if (next == 0) {
              final approved = await showDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('Remover da coleção?'),
                  content: Text(card.name),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Cancelar'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Remover'),
                    ),
                  ],
                ),
              );
              if (approved != true || !context.mounted) return;
            }
            update(() => busy = true);
            try {
              await widget.store.setQuantity(card.id!, next);
              mutated = true;
              final fresh = next > 0 ? await widget.store.find(card.id!) : null;
              if (!context.mounted) return;
              if (fresh == null) {
                Navigator.pop(context);
              } else {
                update(() => card = fresh);
              }
            } catch (error) {
              if (context.mounted) showError(context, error);
            } finally {
              if (context.mounted) update(() => busy = false);
            }
          }

          final subtitle =
              '${card.setName} · ${card.setCode.toUpperCase()} · #${card.collectorNumber}';
          final unitUsd = card.unitPriceUsd;
          final priceSummary = PriceService.formatCardPriceSummary(
            unitUsd,
            usdToBrl: _usdToBrl,
            multiplier: _brlMultiplier,
            currency: _currency,
          );

          return PopScope(
            canPop: !busy,
            child: SafeArea(
              child: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ZoomableCardPicture(
                        name: card.name,
                        thumbnailUri: card.imageUri ?? card.thumbnailUri,
                        imageUri: card.imageUri ?? card.thumbnailUri,
                        backImageUri: extractBackImageUri(card.cardJson),
                        subtitle: subtitle,
                        priceLabel: priceSummary,
                        width: 180,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        card.name,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      Text(subtitle),
                      Text(
                        '${languageLabel(card.language)} · ${finishLabel(card.finish)} · ${conditionLabel(card.condition)}',
                      ),
                      Text(
                        'Adicionada em ${card.dateAdded.toLocal().toString().split(' ').first}',
                      ),
                      const SizedBox(height: 8),
                      Text(
                        priceSummary,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: unitUsd != null
                              ? AppTheme.accent
                              : AppTheme.muted,
                          fontWeight: unitUsd != null
                              ? FontWeight.w600
                              : FontWeight.normal,
                        ),
                      ),
                      if (unitUsd != null && card.quantity > 1)
                        Text(
                          'Total (${card.quantity}×): ${PriceService.formatUsd(unitUsd * card.quantity)} · ≈ ${PriceService.formatBrl(PriceService.estimateBrl(unitUsd * card.quantity, usdToBrl: _usdToBrl, multiplier: _brlMultiplier))}',
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: AppTheme.muted),
                        ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        key: const Key('collection-open-ligamagic'),
                        onPressed: () async {
                          final opened = await openExternalUrl(
                            PriceService.ligaMagicCardSearchUrl(card.name),
                          );
                          if (!opened && context.mounted) {
                            showError(
                              context,
                              'Não foi possível abrir a LigaMagic no navegador.',
                            );
                          }
                        },
                        icon: const Icon(Icons.open_in_new, size: 18),
                        label: const Text('Ver na LigaMagic'),
                      ),
                      const SizedBox(height: 8),
                      Builder(
                        builder: (ctx) {
                          final inHaveQty = _haveQuantityFor(card);
                          return OutlinedButton.icon(
                            key: const Key('collection-add-to-trade-have'),
                            onPressed: busy
                                ? null
                                : () async {
                                    update(() => busy = true);
                                    try {
                                      final syncClient = SyncClient(
                                        store: widget.store,
                                      );
                                      final session = await syncClient
                                          .loadSession();
                                      final tradeClient = TradeClient(
                                        store: widget.store,
                                      );
                                      await tradeClient.addCollectionCardToHave(
                                        card,
                                        quantity: 1,
                                        session: session,
                                      );
                                      await _loadTradeHaveIndex();
                                      if (ctx.mounted) {
                                        update(() {});
                                        ScaffoldMessenger.of(ctx).showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              '"${card.name}" adicionada à sua lista Have de trocas.',
                                            ),
                                          ),
                                        );
                                      }
                                    } catch (error) {
                                      if (ctx.mounted) {
                                        showError(ctx, error);
                                      }
                                    } finally {
                                      if (ctx.mounted) {
                                        update(() => busy = false);
                                      }
                                    }
                                  },
                            icon: Icon(
                              inHaveQty > 0
                                  ? Icons.check_circle_outline_rounded
                                  : Icons.swap_horiz_rounded,
                              size: 18,
                              color: inHaveQty > 0 ? AppTheme.accent : null,
                            ),
                            label: Text(
                              inHaveQty > 0
                                  ? 'No Have ($inHaveQty×) · +1 para troca'
                                  : 'Marcar para troca (Have)',
                            ),
                          );
                        },
                      ),
                      if (_collections.length > 1) ...[
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          key: const Key('collection-detail-move-folder'),
                          onPressed: busy
                              ? null
                              : () async {
                                  final chosen = await chooseCollection(
                                    context,
                                    widget.store,
                                  );
                                  if (chosen == null || !context.mounted) {
                                    return;
                                  }
                                  if (chosen.id == card.collectionId) {
                                    ScaffoldMessenger.of(context)
                                      ..hideCurrentSnackBar()
                                      ..showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            'A carta já está na pasta "${chosen.name}".',
                                          ),
                                        ),
                                      );
                                    return;
                                  }
                                  update(() => busy = true);
                                  try {
                                    await widget.store.moveCardToCollection(
                                      card.id!,
                                      chosen.id,
                                    );
                                    mutated = true;
                                    if (!context.mounted) return;
                                    Navigator.pop(context);
                                    if (mounted) {
                                      ScaffoldMessenger.of(this.context)
                                        ..hideCurrentSnackBar()
                                        ..showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              '"${card.name}" movida para "${chosen.name}".',
                                            ),
                                          ),
                                        );
                                    }
                                  } catch (error) {
                                    if (context.mounted) {
                                      showError(context, error);
                                      update(() => busy = false);
                                    }
                                  }
                                },
                          icon: const Icon(
                            Icons.drive_file_move_outlined,
                            size: 18,
                          ),
                          label: const Text('Mover de pasta'),
                        ),
                      ],
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          IconButton(
                            onPressed: busy ? null : () => change(-1),
                            icon: const Icon(Icons.remove),
                          ),
                          Text('Quantidade: ${card.quantity}'),
                          IconButton(
                            onPressed: busy ? null : () => change(1),
                            icon: const Icon(Icons.add),
                          ),
                        ],
                      ),
                      FilledButton(
                        onPressed: busy ? null : () => Navigator.pop(context),
                        child: const Text('Fechar'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
    if (mutated && mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final cards = _loading || _error != null ? <CollectionCard>[] : _visible;
    final total = cards.fold<int>(0, (sum, c) => sum + c.quantity);
    final totalUsd = cards.fold<double>(
      0,
      (sum, c) => sum + (c.unitPriceUsd ?? 0) * c.quantity,
    );
    final hasPricedCards = cards.any((c) => c.unitPriceUsd != null);
    final fxLabel = _usdToBrl.toStringAsFixed(2).replaceAll('.', ',');
    final totalBrl = PriceService.estimateBrl(
      totalUsd,
      usdToBrl: _usdToBrl,
      multiplier: _brlMultiplier,
    );
    final pricingBanner = hasPricedCards
        ? _currency == DisplayCurrency.brl
              ? '≈ ${PriceService.formatBrl(totalBrl)} · ${PriceService.formatUsd(totalUsd)} (TCGplayer) · USD/BRL $fxLabel'
              : '${PriceService.formatUsd(totalUsd)} (TCGplayer) · ≈ ${PriceService.formatBrl(totalBrl)} · USD/BRL $fxLabel'
        : 'Cotações TCGplayer (USD) · câmbio USD/BRL $fxLabel';
    Widget? portfolioDeltaBadge;
    if (_portfolioSnapshots.length >= 2) {
      final latest = _portfolioSnapshots.last;
      final prev = _portfolioSnapshots[_portfolioSnapshots.length - 2];
      final deltaUsd = latest.usd - prev.usd;
      final deltaBrl = latest.brl - prev.brl;
      if (deltaUsd.abs() >= 0.01) {
        final isUp = deltaUsd > 0;
        final sign = isUp ? '+' : '-';
        final amountText = _currency == DisplayCurrency.brl
            ? PriceService.formatBrl(deltaBrl.abs())
            : PriceService.formatUsd(deltaUsd.abs());
        final pctText = prev.usd > 0
            ? ' ($sign${((deltaUsd.abs() / prev.usd) * 100).toStringAsFixed(1).replaceAll('.', ',')}%)'
            : '';
        final badgeColor = isUp ? const Color(0xFF4ADE80) : Colors.redAccent;
        portfolioDeltaBadge = Container(
          key: const Key('collection-portfolio-delta-badge'),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: badgeColor.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: badgeColor.withValues(alpha: 0.45)),
          ),
          child: Text(
            '$sign$amountText$pctText',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: badgeColor,
              fontWeight: FontWeight.w800,
            ),
          ),
        );
      }
    }
    final currencySwitch = SegmentedButton<DisplayCurrency>(
      key: const Key('collection-currency-switch'),
      segments: const [
        ButtonSegment<DisplayCurrency>(
          value: DisplayCurrency.usd,
          label: Text('US\$'),
        ),
        ButtonSegment<DisplayCurrency>(
          value: DisplayCurrency.brl,
          label: Text('R\$ est.'),
        ),
      ],
      selected: {_currency},
      showSelectedIcon: false,
      style: ButtonStyle(
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: WidgetStateProperty.all(
          const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        ),
      ),
      onSelectionChanged: (selection) {
        if (selection.isNotEmpty) {
          unawaited(_setCurrency(selection.first));
        }
      },
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final isDesktop = width >= 820;
        final isGrid = _isGrid(width);

        final collectionField = _collections.isNotEmpty
            ? DropdownButtonFormField<int>(
                key: ValueKey(_collectionId),
                initialValue: _collectionId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Coleção'),
                items: [
                  const DropdownMenuItem(
                    value: 0,
                    child: Text('Todas as coleções'),
                  ),
                  ..._collections.map(
                    (c) => DropdownMenuItem(
                      value: c.id,
                      child: Text(c.name, overflow: TextOverflow.ellipsis),
                    ),
                  ),
                ],
                onChanged: _loading
                    ? null
                    : (id) {
                        setState(() {
                          _collectionId = id!;
                          _loading = true;
                          _filters = const {};
                        });
                        _load();
                      },
              )
            : null;

        final searchField = TextField(
          decoration: const InputDecoration(
            labelText: 'Buscar por nome',
            prefixIcon: Icon(Icons.search),
          ),
          onChanged: (value) => setState(() => _query = value),
        );

        final sortField = DropdownButtonFormField<String>(
          key: const Key('collection-sort-field'),
          initialValue: _sort,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Ordenar por'),
          items:
              const [
                    'Nome',
                    'Maior valor',
                    'Menor valor',
                    'Valor total',
                    'Quantidade',
                    'Edição',
                    'Data adicionada',
                  ]
                  .map(
                    (s) => DropdownMenuItem(
                      value: s,
                      child: Text(s, overflow: TextOverflow.ellipsis),
                    ),
                  )
                  .toList(),
          onChanged: (value) => setState(() => _sort = value!),
        );

        return Scaffold(
          appBar: AppBar(
            title: const Text('Minhas coleções'),
            actions: [
              PopupMenuButton<String>(
                tooltip: 'Coleções e exportação',
                onSelected: (action) async {
                  if (action == 'refresh_prices') {
                    await _refreshCollectionPrices();
                  } else if (action == 'export') {
                    await showExportSheet(
                      context,
                      _cards,
                      _collectionId == 0
                          ? 'Todas as coleções'
                          : _collections
                                .firstWhere((c) => c.id == _collectionId)
                                .name,
                      widget.api,
                    );
                  } else if (action == 'to_deck') {
                    final visible = _visible;
                    if (visible.isEmpty) {
                      showError(context, 'Nenhuma carta visível para enviar.');
                      return;
                    }
                    final deck = await chooseOrCreateDeck(
                      context,
                      widget.store,
                      api: widget.api,
                      title:
                          'Enviar ${visible.length} registros para qual deck?',
                    );
                    if (deck != null && mounted) {
                      final added = await widget.store.addCollectionCardsToDeck(
                        deckId: deck.id!,
                        cards: visible,
                      );
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              '$added cartas enviadas para "${deck.name}".',
                            ),
                          ),
                        );
                      }
                    }
                  } else if (action == 'rename_folder') {
                    await _renameCurrentCollection();
                  } else if (action == 'delete_folder') {
                    await _deleteCurrentCollection();
                  } else if (action == 'create') {
                    final created = await createNamedCollection(
                      context,
                      widget.store,
                    );
                    if (created != null && mounted) {
                      setState(() => _collectionId = created.id);
                      await _load();
                    }
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'refresh_prices',
                    enabled:
                        !_loading &&
                        !_refreshingPrices &&
                        _error == null &&
                        _cards.isNotEmpty,
                    child: const Text('Atualizar cotações (Scryfall)'),
                  ),
                  PopupMenuItem(
                    value: 'export',
                    enabled: !_loading && _error == null && _cards.isNotEmpty,
                    child: const Text('Exportar CSV'),
                  ),
                  PopupMenuItem(
                    value: 'to_deck',
                    enabled: !_loading && _error == null && _visible.isNotEmpty,
                    child: const Text('Enviar para Deck / Criar Deck'),
                  ),
                  const PopupMenuItem(
                    value: 'create',
                    child: Text('Nova coleção'),
                  ),
                  if (_collectionId > 1) ...[
                    const PopupMenuDivider(),
                    const PopupMenuItem(
                      value: 'rename_folder',
                      key: Key('collection-menu-rename-folder'),
                      child: Text('Renomear pasta atual'),
                    ),
                    const PopupMenuItem(
                      value: 'delete_folder',
                      key: Key('collection-menu-delete-folder'),
                      child: Text('Excluir pasta (mover p/ Minha coleção)'),
                    ),
                  ],
                ],
              ),
              IconButton(
                tooltip: 'Filtros',
                onPressed: _loading || _error != null ? null : _filterSheet,
                icon: const Icon(Icons.filter_list),
              ),
              IconButton(
                tooltip: isGrid ? 'Mostrar lista' : 'Mostrar grid',
                onPressed: () => setState(() => _gridOverride = !isGrid),
                icon: Icon(isGrid ? Icons.view_list : Icons.grid_view),
              ),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: _loading ? null : _add,
            icon: const Icon(Icons.add),
            label: const Text('Adicionar carta'),
          ),
          body: CustomScrollView(
            slivers: [
              DesktopConstrainedSliver(
                maxWidth: 1200,
                minHorizontalPadding: 16,
                top: 16,
                bottom: 8,
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: isDesktop
                        ? CrossAxisAlignment.stretch
                        : CrossAxisAlignment.center,
                    children: [
                      if (isDesktop)
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                if (collectionField != null) ...[
                                  Expanded(flex: 3, child: collectionField),
                                  const SizedBox(width: 12),
                                ],
                                Expanded(flex: 4, child: searchField),
                                const SizedBox(width: 12),
                                Expanded(flex: 3, child: sortField),
                              ],
                            ),
                          ),
                        )
                      else ...[
                        if (collectionField != null) collectionField,
                        searchField,
                        sortField,
                      ],
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              AppTheme.surface,
                              AppTheme.background.withValues(alpha: 0.92),
                            ],
                          ),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: AppTheme.accent.withValues(alpha: 0.28),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Wrap(
                              spacing: 12,
                              runSpacing: 10,
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      hasPricedCards
                                          ? _formatPrice(totalUsd)
                                          : 'Sem cotações na seleção',
                                      style: Theme.of(context)
                                          .textTheme
                                          .headlineSmall
                                          ?.copyWith(
                                            color: hasPricedCards
                                                ? AppTheme.accent
                                                : AppTheme.muted,
                                            fontWeight: FontWeight.w800,
                                          ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '$total cartas · ${cards.length} registros',
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelLarge
                                          ?.copyWith(
                                            color: AppTheme.foreground,
                                          ),
                                    ),
                                  ],
                                ),
                                currencySwitch,
                              ],
                            ),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  pricingBanner,
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(color: AppTheme.muted),
                                ),
                                if (portfolioDeltaBadge != null)
                                  portfolioDeltaBadge,
                              ],
                            ),
                            if (_filters.values.any((v) => v.isNotEmpty)) ...[
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  for (final entry in _filters.entries)
                                    if (entry.value.isNotEmpty)
                                      InputChip(
                                        visualDensity: VisualDensity.compact,
                                        label: Text(
                                          '${entry.key}: ${entry.key == 'Idioma' ? languageLabel(entry.value) : entry.key == 'Acabamento' ? finishLabel(CardFinish.values.byName(entry.value)) : entry.value}',
                                        ),
                                        onDeleted: () => setState(() {
                                          final next =
                                              Map<String, String>.from(
                                                _filters,
                                              )..remove(entry.key);
                                          _filters =
                                              Map<String, String>.unmodifiable(
                                                next,
                                              );
                                        }),
                                      ),
                                  ActionChip(
                                    visualDensity: VisualDensity.compact,
                                    avatar: const Icon(
                                      Icons.clear_all_rounded,
                                      size: 16,
                                    ),
                                    label: const Text('Limpar filtros'),
                                    onPressed: () => setState(
                                      () => _filters = const {},
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (_refreshingPrices) const LinearProgressIndicator(),
                      if (_loading) ...[
                        const SizedBox(height: 8),
                        const LinearProgressIndicator(),
                      ],
                      if (_error != null) ...[
                        const SizedBox(height: 8),
                        Text(_error!),
                        TextButton(
                          onPressed: _load,
                          child: const Text('Tentar novamente'),
                        ),
                      ],
                      if (!_loading && _error == null && cards.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(24),
                          child: Center(
                            child: Text(
                              'Nenhuma carta. Adicione uma ou revise os filtros.',
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (isGrid)
                DesktopConstrainedSliver(
                  maxWidth: 1200,
                  minHorizontalPadding: 12,
                  top: 4,
                  bottom: 100,
                  sliver: SliverGrid(
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 230,
                          mainAxisExtent: 315,
                          crossAxisSpacing: 12,
                          mainAxisSpacing: 12,
                        ),
                    delegate: SliverChildBuilderDelegate((context, index) {
                      final card = cards[index];
                      final haveQty = _haveQuantityFor(card);
                      return Card(
                        clipBehavior: Clip.antiAlias,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: BorderSide(
                            color: haveQty > 0
                                ? AppTheme.accent.withValues(alpha: 0.4)
                                : Colors.white10,
                          ),
                        ),
                        child: InkWell(
                          onTap: () => _details(card),
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Column(
                              children: [
                                Expanded(
                                  child: Stack(
                                    alignment: Alignment.topRight,
                                    children: [
                                      Center(
                                        child: CardPicture(
                                          card.thumbnailUri,
                                          width: 150,
                                        ),
                                      ),
                                      if (haveQty > 0)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: AppTheme.background
                                                .withValues(alpha: 0.9),
                                            borderRadius: BorderRadius.circular(
                                              8,
                                            ),
                                            border: Border.all(
                                              color: AppTheme.accent.withValues(
                                                alpha: 0.7,
                                              ),
                                            ),
                                          ),
                                          child: Text(
                                            'Have ${haveQty}×',
                                            style: const TextStyle(
                                              color: AppTheme.accent,
                                              fontSize: 10,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  card.name,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: Theme.of(context).textTheme.titleSmall,
                                ),
                                Text(
                                  '${card.setCode.toUpperCase()} · #${card.collectorNumber}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(color: AppTheme.muted),
                                ),
                                const SizedBox(height: 4),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AppTheme.accent.withValues(
                                      alpha: 0.12,
                                    ),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    card.unitPriceUsd == null
                                        ? '${card.quantity}× · ${finishLabel(card.finish)}'
                                        : '${card.quantity}× · ${finishLabel(card.finish)} · ${_formatPrice(card.unitPriceUsd!)}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall
                                        ?.copyWith(
                                          color: AppTheme.accent,
                                          fontWeight: FontWeight.w700,
                                        ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }, childCount: cards.length),
                  ),
                )
              else
                DesktopConstrainedSliver(
                  maxWidth: 1100,
                  minHorizontalPadding: 8,
                  bottom: 100,
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate((context, index) {
                      final card = cards[index];
                      final unitUsd = card.unitPriceUsd;
                      final haveQty = _haveQuantityFor(card);
                      return ListTile(
                        onTap: () => _details(card),
                        leading: ZoomableCardPicture(
                          name: card.name,
                          thumbnailUri: card.thumbnailUri,
                          imageUri: card.imageUri ?? card.thumbnailUri,
                          backImageUri: extractBackImageUri(card.cardJson),
                          subtitle:
                              '${card.setName} · ${card.setCode.toUpperCase()} · #${card.collectorNumber}',
                          priceLabel: PriceService.formatCardPriceSummary(
                            unitUsd,
                            usdToBrl: _usdToBrl,
                            multiplier: _brlMultiplier,
                            currency: _currency,
                          ),
                          width: 44,
                        ),
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                card.name,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (haveQty > 0) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: AppTheme.accent.withValues(
                                    alpha: 0.14,
                                  ),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  'Have ${haveQty}×',
                                  style: Theme.of(context).textTheme.labelSmall
                                      ?.copyWith(
                                        color: AppTheme.accent,
                                        fontWeight: FontWeight.w700,
                                      ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        subtitle: Text(
                          '${card.setCode.toUpperCase()} · #${card.collectorNumber}\n'
                          '${languageLabel(card.language)} · ${finishLabel(card.finish)}',
                        ),
                        trailing: unitUsd == null
                            ? Text('${card.quantity}×')
                            : Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.end,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '${card.quantity}×',
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelMedium
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                  const SizedBox(height: 2),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppTheme.accent.withValues(
                                        alpha: 0.12,
                                      ),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      _formatPrice(unitUsd),
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelSmall
                                          ?.copyWith(
                                            color: AppTheme.accent,
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                  ),
                                ],
                              ),
                      );
                    }, childCount: cards.length),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
