import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../core/app_theme.dart';
import '../../data/collection_store.dart';
import '../../data/deck_import_service.dart';
import '../../data/local_catalog.dart';
import '../../data/scryfall_client.dart';
import '../../data/sync_client.dart';
import '../../domain/deck.dart';
import '../../domain/deck_external_sync.dart';
import '../../domain/deck_url_importer.dart';
import '../../domain/price_service.dart';
import '../shared/card_widgets.dart';
import 'deck_builder_screen.dart';
import 'deck_picker.dart';

class _DeckListMetrics {
  const _DeckListMetrics({
    required this.ownedCount,
    required this.activeTotal,
    required this.totalUsd,
  });

  final int ownedCount;
  final int activeTotal;
  final double totalUsd;

  double get completionRatio =>
      activeTotal <= 0 ? 0.0 : (ownedCount / activeTotal).clamp(0.0, 1.0);
}

class DecksScreen extends StatefulWidget {
  const DecksScreen({
    super.key,
    required this.store,
    required this.api,
    this.catalog,
    this.httpClient,
    this.syncClient,
  });

  final CollectionStore store;
  final ScryfallClient api;
  final LocalCatalog? catalog;
  final http.Client? httpClient;
  final SyncClient? syncClient;

  @override
  State<DecksScreen> createState() => _DecksScreenState();
}

class _DecksScreenState extends State<DecksScreen> {
  late final SyncClient _syncClient =
      widget.syncClient ?? SyncClient(store: widget.store);
  List<Deck> _decks = [];
  Map<int, int> _counts = {};
  Map<int, List<DeckCard>> _commanders = {};
  Map<int, _DeckListMetrics> _metrics = {};
  DisplayCurrency _currency = DisplayCurrency.usd;
  double _usdToBrl = PriceService.defaultUsdToBrl;
  double _brlMultiplier = 1.0;
  bool _loading = true;
  bool _autoSynced = false;
  bool _archidektSyncing = false;
  String? _archidektSyncStatus;
  String? _error;
  DeckFormat? _formatFilter;
  String _searchQuery = '';
  String _sortBy = 'Recentes';

  @override
  void initState() {
    super.initState();
    _load();
    unawaited(_syncInBackground());
  }

  Future<void> _syncInBackground({bool force = false}) async {
    final summary = await _syncClient.tryAutoSync(force: force);
    if (!mounted) return;
    if (summary != null) {
      await _load(showLoading: false);
      if (!mounted) return;
      setState(() => _autoSynced = true);
    }
    await _syncArchidektLiveDecks();
  }

  Future<void> _syncArchidektLiveDecks() async {
    if (_archidektSyncing || !mounted) return;
    try {
      final session = await _syncClient.loadSession();
      if (!mounted || session == null) return;
      final status = await _syncClient.getArchidektStatus(session);
      if (!mounted || !status.connected) return;
      final username = status.archidektUsername?.trim() ?? '';
      if (username.isEmpty) return;

      final proxyBaseUrl = kIsWeb
          ? await DeckImportService.resolveProxyBaseUrl(widget.store)
          : null;
      final remoteDecks = await DeckExternalSync.fetchArchidektUserDecks(
        username,
        client: widget.httpClient,
        proxyBaseUrl: proxyBaseUrl,
        authToken: session.token,
        pageSize: 100,
      );
      if (!mounted || remoteDecks.isEmpty) return;

      final localDecks = await widget.store.decks();
      final byArchidektId = <String, ({Deck deck, DeckSourceLink link})>{};
      final byName = <String, Deck>{};
      for (final d in localDecks) {
        final key = d.name.trim().toLowerCase();
        if (key.isNotEmpty) byName[key] = d;
        if (d.id == null) continue;
        final link = await DeckExternalSync.loadSourceLink(widget.store, d.id!);
        if (link != null) {
          final m = RegExp(r'archidekt\.com/decks/(\d+)', caseSensitive: false)
              .firstMatch(link.url);
          if (m != null) {
            byArchidektId[m.group(1)!] = (deck: d, link: link);
          }
        }
      }

      final toSync = <ExternalProfileDeckSummary>[];
      for (final remote in remoteDecks) {
        final linked = byArchidektId[remote.id];
        if (linked == null &&
            !byName.containsKey(remote.name.trim().toLowerCase())) {
          toSync.add(remote);
        }
      }
      if (!mounted || toSync.isEmpty) return;

      setState(() {
        _archidektSyncing = true;
        _archidektSyncStatus =
            'Sincronizando Archidekt (0/${toSync.length})...';
      });

      var changed = 0;
      for (var i = 0; i < toSync.length; i++) {
        if (!mounted) return;
        final remote = toSync[i];
        setState(() {
          _archidektSyncStatus =
              'Sincronizando Archidekt (${i + 1}/${toSync.length}): ${remote.name}';
        });
        try {
          final payload = await DeckUrlImporter.fetchDeckFromUrl(
            remote.url,
            client: widget.httpClient,
            proxyBaseUrl: proxyBaseUrl,
            authToken: session.token,
          );
          if (payload.entries.isEmpty) continue;
          final effectivePayload = ImportedDeckPayload(
            name: (payload.name?.trim().isNotEmpty == true)
                ? payload.name
                : remote.name,
            format: payload.format ?? remote.format,
            description: payload.description,
            tags: payload.tags,
            customCategories: payload.customCategories,
            entries: payload.entries,
            source: payload.source ?? 'Archidekt',
          );
          final result = await DeckImportService.createAndImportDeck(
            store: widget.store,
            api: widget.api,
            payload: effectivePayload,
            catalog: widget.catalog,
          );
          if (result.deck.id != null) {
            await DeckExternalSync.saveSourceLink(
              widget.store,
              result.deck.id!,
              DeckSourceLink(
                url: remote.url,
                source: 'Archidekt',
                lastSyncedAt: remote.updatedAt ?? DateTime.now().toUtc(),
                syncMode: DeckSyncMode.twoWay,
              ),
            );
          }
          changed++;
          if ((i + 1) % 5 == 0) {
            await _load(showLoading: false);
          }
        } catch (_) {}
      }

      if (!mounted) return;
      if (changed > 0) {
        await _load(showLoading: false);
        unawaited(_syncClient.tryAutoSync(force: true));
      }
    } catch (_) {
    } finally {
      if (mounted) {
        setState(() {
          _archidektSyncing = false;
          _archidektSyncStatus = null;
        });
      }
    }
  }

  Future<void> _load({bool showLoading = true}) async {
    if (showLoading) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final results = await Future.wait<Object?>([
        widget.store.decks(),
        widget.store.deckCardCounts(),
        widget.store.deckCommanders(),
        widget.store.collectionQuantitiesByName(),
        PriceService.loadDisplayCurrency(widget.store),
        PriceService.loadBrlMultiplier(widget.store),
        PriceService.loadCachedUsdToBrlRate(widget.store),
      ]);
      final decks = results[0]! as List<Deck>;
      final counts = results[1]! as Map<int, int>;
      final commanders = results[2]! as Map<int, List<DeckCard>>;
      final ownedByName = results[3]! as Map<String, int>;
      final currency = results[4]! as DisplayCurrency;
      final brlMultiplier = results[5]! as double;
      final fxRate = results[6] as FxRateSnapshot?;

      final normalizedOwned = <String, int>{};
      for (final entry in ownedByName.entries) {
        final key = entry.key.trim().toLowerCase();
        if (key.isEmpty || entry.value <= 0) continue;
        normalizedOwned[key] = (normalizedOwned[key] ?? 0) + entry.value;
      }

      final cardLists = await Future.wait(
        decks
            .where((d) => d.id != null)
            .map((d) async => MapEntry(d.id!, await widget.store.deckCards(d.id!))),
      );

      final metrics = <int, _DeckListMetrics>{};
      for (final entry in cardLists) {
        final remainingOwned = Map<String, int>.from(normalizedOwned);
        var ownedCount = 0;
        var activeTotal = 0;
        var totalUsd = 0.0;
        for (final card in entry.value) {
          if (card.zone != DeckZone.commander &&
              card.zone != DeckZone.mainboard) {
            continue;
          }
          activeTotal += card.quantity;
          final key = card.name.trim().toLowerCase();
          final available = remainingOwned[key] ?? 0;
          final have = math.min(card.quantity, math.max(0, available));
          remainingOwned[key] = math.max(0, available - have);
          ownedCount += have;
          final price = card.unitPriceUsd;
          if (price != null && price.isFinite && price >= 0) {
            totalUsd += price * card.quantity;
          }
        }
        metrics[entry.key] = _DeckListMetrics(
          ownedCount: ownedCount,
          activeTotal: activeTotal,
          totalUsd: totalUsd,
        );
      }

      if (!mounted) return;
      setState(() {
        _decks = decks;
        _counts = counts;
        _commanders = commanders;
        _metrics = metrics;
        _currency = currency;
        _brlMultiplier = brlMultiplier;
        _usdToBrl = fxRate?.usdToBrl ?? PriceService.defaultUsdToBrl;
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (showLoading && mounted) {
        setState(() {
          _error = error.toString();
          _loading = false;
        });
      }
    }
  }

  Future<void> _createDeck() async {
    final result = await createDeckWithImportDialog(
      context,
      widget.store,
      api: widget.api,
      catalog: widget.catalog,
      httpClient: widget.httpClient,
      showExtendedMeta: true,
    );
    if (result == null || !mounted) return;
    unawaited(_syncInBackground(force: true));
    await _load();
    if (!mounted) return;
    await _openDeck(
      result.deck,
      initialNotice: result.importedEntries > 0
          ? result.summaryMessage()
          : null,
    );
  }

  Future<void> _openDeck(Deck deck, {String? initialNotice}) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => DeckBuilderScreen(
          store: widget.store,
          api: widget.api,
          initialDeck: deck,
          catalog: widget.catalog,
          initialNotice: initialNotice,
        ),
      ),
    );
    if (mounted) {
      await _load();
      unawaited(_syncInBackground(force: true));
    }
  }

  Future<void> _deleteDeck(Deck deck) async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Excluir deck?'),
        content: Text('Tem certeza que deseja excluir "${deck.name}"?'),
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
    );
    if (approved == true) {
      await widget.store.deleteDeck(deck.id!);
      await _load();
      unawaited(_syncInBackground(force: true));
    }
  }

  Future<void> _openArchidektProfileDialog() async {
    final batchResult = await showDialog<_ArchidektBatchImportResult>(
      context: context,
      builder: (_) => _ArchidektProfileImportDialog(
        store: widget.store,
        api: widget.api,
        catalog: widget.catalog,
        httpClient: widget.httpClient,
      ),
    );
    if (batchResult == null || batchResult.importedCount == 0 || !mounted) {
      return;
    }
    unawaited(_syncInBackground(force: true));
    await _load();
    if (!mounted) return;
    final message = batchResult.failedNames.isEmpty
        ? '${batchResult.importedCount} ${batchResult.importedCount == 1 ? 'deck importado' : 'decks importados'} do Archidekt.'
        : '${batchResult.importedCount} importados. Falharam: ${batchResult.failedNames.take(3).join(', ')}.';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final query = _searchQuery.trim().toLowerCase();
    final visible = _decks.where((d) {
      if (_formatFilter != null && d.format != _formatFilter) return false;
      if (query.isEmpty) return true;
      if (d.name.toLowerCase().contains(query)) return true;
      if (d.tags.any((t) => t.toLowerCase().contains(query))) return true;
      final commanders = _commanders[d.id] ?? const <DeckCard>[];
      if (commanders.any((c) => c.name.toLowerCase().contains(query))) {
        return true;
      }
      return false;
    }).toList();

    visible.sort((a, b) {
      switch (_sortBy) {
        case 'Nome':
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        case 'Mais completos':
          final ratioCmp = (_metrics[b.id]?.completionRatio ?? 0.0)
              .compareTo(_metrics[a.id]?.completionRatio ?? 0.0);
          if (ratioCmp != 0) return ratioCmp;
          return b.updatedAt.compareTo(a.updatedAt);
        case 'Maior valor':
          final valCmp = (_metrics[b.id]?.totalUsd ?? 0.0)
              .compareTo(_metrics[a.id]?.totalUsd ?? 0.0);
          if (valCmp != 0) return valCmp;
          return b.updatedAt.compareTo(a.updatedAt);
        default:
          return b.updatedAt.compareTo(a.updatedAt);
      }
    });

    return Scaffold(
      appBar: AppBar(
        title: const Text('Meus decks'),
        actions: [
          if (_autoSynced)
            const Padding(
              padding: EdgeInsets.only(right: 12),
              child: Tooltip(
                message: 'Sincronizado',
                child: Icon(
                  Icons.cloud_done_outlined,
                  size: 18,
                  color: Color(0xFF4ADE80),
                ),
              ),
            ),
          IconButton(
            key: const Key('decks-import-profile-button'),
            tooltip: 'Importar perfil Archidekt',
            onPressed: _openArchidektProfileDialog,
            icon: const Icon(Icons.cloud_download_outlined),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _createDeck,
        icon: const Icon(Icons.add),
        label: const Text('Novo deck'),
      ),
      body: Column(
        children: [
          if (_decks.isNotEmpty)
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1280),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              key: const Key('decks-search-field'),
                              decoration: const InputDecoration(
                                hintText: 'Buscar por nome, comandante ou tag…',
                                prefixIcon: Icon(Icons.search, size: 20),
                                isDense: true,
                              ),
                              onChanged: (v) => setState(() => _searchQuery = v),
                            ),
                          ),
                          const SizedBox(width: 10),
                          DropdownButtonHideUnderline(
                            child: DropdownButton<String>(
                              key: const Key('decks-sort-dropdown'),
                              value: _sortBy,
                              items: const [
                                DropdownMenuItem(
                                  value: 'Recentes',
                                  child: Text('Recentes'),
                                ),
                                DropdownMenuItem(
                                  value: 'Nome',
                                  child: Text('Nome'),
                                ),
                                DropdownMenuItem(
                                  value: 'Mais completos',
                                  child: Text('Mais completos'),
                                ),
                                DropdownMenuItem(
                                  value: 'Maior valor',
                                  child: Text('Maior valor'),
                                ),
                              ],
                              onChanged: (value) {
                                if (value != null) {
                                  setState(() => _sortBy = value);
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_archidektSyncing && _archidektSyncStatus != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                        child: Row(
                          children: [
                            const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _archidektSyncStatus!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(color: AppTheme.muted),
                              ),
                            ),
                          ],
                        ),
                      ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
                        child: Row(
                          children: [
                            ChoiceChip(
                              label: const Text('Todos'),
                              selected: _formatFilter == null,
                              onSelected: (_) =>
                                  setState(() => _formatFilter = null),
                            ),
                            const SizedBox(width: 8),
                            for (final format in DeckFormat.values)
                              if (_decks.any((d) => d.format == format)) ...[
                                ChoiceChip(
                                  label: Text(format.label),
                                  selected: _formatFilter == format,
                                  onSelected: (_) => setState(
                                    () => _formatFilter =
                                        _formatFilter == format ? null : format,
                                  ),
                                ),
                                const SizedBox(width: 8),
                              ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (_loading) const LinearProgressIndicator(),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  Text(_error!),
                  TextButton(
                    onPressed: _load,
                    child: const Text('Tentar novamente'),
                  ),
                ],
              ),
            )
          else if (!_loading && visible.isEmpty)
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.style_outlined,
                        size: 52,
                        color: AppTheme.muted,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        _decks.isEmpty
                            ? 'Nenhum deck criado ainda'
                            : 'Nenhum deck encontrado com os filtros atuais',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _decks.isEmpty
                            ? 'Organize suas listas com categorias funcionais estilo Archidekt, curva de mana e simulador de mão inicial.'
                            : 'Tente limpar a busca ou trocar o filtro de formato.',
                        textAlign: TextAlign.center,
                        style: Theme.of(
                          context,
                        ).textTheme.bodyMedium?.copyWith(color: AppTheme.muted),
                      ),
                      if (_decks.isEmpty) ...[
                        const SizedBox(height: 16),
                        FilledButton.tonalIcon(
                          onPressed: _openArchidektProfileDialog,
                          icon: const Icon(Icons.cloud_download_outlined),
                          label: const Text('Importar do Archidekt'),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            )
          else
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  if (constraints.maxWidth < 720) {
                    return ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
                      itemCount: visible.length,
                      itemBuilder: (context, index) => _buildDeckCard(
                        context,
                        visible[index],
                        isGrid: false,
                      ),
                    );
                  }
                  return Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1280),
                      child: GridView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
                        gridDelegate:
                            const SliverGridDelegateWithMaxCrossAxisExtent(
                              maxCrossAxisExtent: 430,
                              mainAxisExtent: 228,
                              crossAxisSpacing: 14,
                              mainAxisSpacing: 14,
                            ),
                        itemCount: visible.length,
                        itemBuilder: (context, index) => _buildDeckCard(
                          context,
                          visible[index],
                          isGrid: true,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildDeckCard(
    BuildContext context,
    Deck deck, {
    required bool isGrid,
  }) {
    final count = _counts[deck.id] ?? 0;
    final commanders = _commanders[deck.id] ?? const <DeckCard>[];
    final metrics = deck.id == null ? null : _metrics[deck.id!];
    final commanderImage =
        commanders.isNotEmpty ? commanders.first.imageUri?.trim() : null;
    final hasCommanderImage =
        commanderImage != null && commanderImage.isNotEmpty;

    return Card(
      margin: isGrid ? EdgeInsets.zero : const EdgeInsets.only(bottom: 12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _openDeck(deck),
        child: Padding(
          padding: EdgeInsets.all(isGrid ? 14 : 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      deck.name,
                      maxLines: isGrid ? 1 : null,
                      overflow: isGrid ? TextOverflow.ellipsis : null,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: AppTheme.background,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '$count/${deck.format.targetSize}',
                      style: Theme.of(
                        context,
                      ).textTheme.labelMedium?.copyWith(color: AppTheme.accent),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Excluir deck',
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints(
                      minWidth: 44,
                      minHeight: 44,
                    ),
                    padding: isGrid ? EdgeInsets.zero : null,
                    onPressed: () => _deleteDeck(deck),
                    icon: const Icon(Icons.delete_outline, size: 20),
                  ),
                ],
              ),
              Text(
                deck.format.label,
                maxLines: isGrid ? 1 : null,
                overflow: isGrid ? TextOverflow.ellipsis : null,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: AppTheme.muted),
              ),
              if (commanders.isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: AppTheme.accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: AppTheme.accent.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (hasCommanderImage)
                        ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: CardPicture(commanderImage, width: 28),
                        )
                      else
                        const Icon(
                          Icons.shield_outlined,
                          size: 16,
                          color: AppTheme.accent,
                        ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          commanders.length >= 2
                              ? 'Parceiros: ${commanders.map((c) => c.name).join(' & ')}'
                              : 'Comandante: ${commanders.first.name}',
                          maxLines: isGrid ? 1 : null,
                          overflow: isGrid ? TextOverflow.ellipsis : null,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: AppTheme.accent,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ),
                    ],
                  ),
                ),
              ] else if (deck.format.hasCommander) ...[
                const SizedBox(height: 6),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.shield_outlined,
                      size: 14,
                      color: AppTheme.muted,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      'Sem comandante',
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(color: AppTheme.muted),
                    ),
                  ],
                ),
              ],
              if (metrics != null &&
                  (metrics.activeTotal > 0 || metrics.totalUsd > 0)) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    if (metrics.activeTotal > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: metrics.ownedCount >= metrics.activeTotal
                              ? const Color(0xFF4ADE80).withValues(alpha: 0.14)
                              : AppTheme.background,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: metrics.ownedCount >= metrics.activeTotal
                                ? const Color(0xFF4ADE80)
                                    .withValues(alpha: 0.35)
                                : Colors.white12,
                          ),
                        ),
                        child: Text(
                          metrics.ownedCount >= metrics.activeTotal
                              ? '100% na coleção'
                              : '${metrics.ownedCount}/${metrics.activeTotal} na coleção',
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: metrics.ownedCount >= metrics.activeTotal
                                    ? const Color(0xFF81C784)
                                    : AppTheme.muted,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ),
                    if (metrics.totalUsd > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.accent.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: AppTheme.accent.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Text(
                          PriceService.formatPrimaryPrice(
                            metrics.totalUsd,
                            currency: _currency,
                            usdToBrl: _usdToBrl,
                            multiplier: _brlMultiplier,
                          ),
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: AppTheme.accent,
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                      ),
                  ],
                ),
              ],
              if (deck.tags.isNotEmpty) ...[
                const SizedBox(height: 8),
                if (isGrid)
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (var i = 0; i < deck.tags.length; i++) ...[
                          if (i > 0) const SizedBox(width: 6),
                          Chip(
                            label: Text(deck.tags[i]),
                            visualDensity: VisualDensity.compact,
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                            padding: EdgeInsets.zero,
                          ),
                        ],
                      ],
                    ),
                  )
                else
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      for (final tag in deck.tags)
                        Chip(
                          label: Text(tag),
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                        ),
                    ],
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ArchidektBatchImportResult {
  const _ArchidektBatchImportResult({
    required this.importedCount,
    required this.failedNames,
  });

  final int importedCount;
  final List<String> failedNames;
}

class _ArchidektProfileImportDialog extends StatefulWidget {
  const _ArchidektProfileImportDialog({
    required this.store,
    required this.api,
    this.catalog,
    this.httpClient,
  });

  final CollectionStore store;
  final ScryfallClient api;
  final LocalCatalog? catalog;
  final http.Client? httpClient;

  @override
  State<_ArchidektProfileImportDialog> createState() =>
      _ArchidektProfileImportDialogState();
}

class _ArchidektProfileImportDialogState
    extends State<_ArchidektProfileImportDialog> {
  final _usernameCtrl = TextEditingController();
  final _selectedIds = <String>{};

  List<ExternalProfileDeckSummary> _results = const [];
  bool _searching = false;
  bool _importing = false;
  bool _hasSearched = false;
  String _lastSearchedUser = '';
  int _importDone = 0;
  int _importTotal = 0;
  String _importStatusText = '';
  String? _usernameError;
  String? _generalError;
  String? _authToken;
  bool _archidektConnected = false;

  @override
  void initState() {
    super.initState();
    unawaited(_prefillFromConnectedArchidekt());
  }

  Future<void> _prefillFromConnectedArchidekt() async {
    try {
      final client = SyncClient(
        store: widget.store,
        client: widget.httpClient,
      );
      final session = await client.loadSession();
      if (!mounted || session == null) return;
      _authToken = session.token;
      final status = await client.getArchidektStatus(session);
      if (!mounted) return;
      _archidektConnected = status.connected;
      final connectedUser = status.archidektUsername?.trim() ?? '';
      if (connectedUser.isNotEmpty && _usernameCtrl.text.trim().isEmpty) {
        _usernameCtrl.text = connectedUser;
        await _search();
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _usernameCtrl.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    if (_searching || _importing) return;
    final username = _usernameCtrl.text.trim();
    if (username.isEmpty) {
      setState(() => _usernameError = 'Informe o nome de usuário.');
      return;
    }

    setState(() {
      _searching = true;
      _hasSearched = false;
      _usernameError = null;
      _generalError = null;
      _results = const [];
      _selectedIds.clear();
      _lastSearchedUser = username;
    });

    try {
      final proxyBaseUrl = kIsWeb
          ? await DeckImportService.resolveProxyBaseUrl(widget.store)
          : null;
      final authToken =
          _authToken ??
          (await SyncClient(
            store: widget.store,
            client: widget.httpClient,
          ).loadSession())?.token;
      _authToken = authToken;
      final decks = await DeckExternalSync.fetchArchidektUserDecks(
        username,
        client: widget.httpClient,
        proxyBaseUrl: proxyBaseUrl,
        authToken: authToken,
      );
      if (!mounted) return;
      setState(() {
        _searching = false;
        _hasSearched = true;
        _results = decks;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _searching = false;
        _generalError = error.toString();
      });
    }
  }

  void _toggleSelectAll() {
    if (_searching || _importing || _results.isEmpty) return;
    setState(() {
      if (_selectedIds.length == _results.length) {
        _selectedIds.clear();
      } else {
        _selectedIds
          ..clear()
          ..addAll(_results.map((d) => d.id));
      }
    });
  }

  Future<void> _importSelected() async {
    if (_searching || _importing) return;
    final selected = _results
        .where((d) => _selectedIds.contains(d.id))
        .toList(growable: false);
    if (selected.isEmpty) return;

    setState(() {
      _importing = true;
      _generalError = null;
      _importDone = 0;
      _importTotal = selected.length;
      _importStatusText = 'Preparando importação...';
    });

    var importedCount = 0;
    final failedNames = <String>[];

    try {
      final proxyBaseUrl = kIsWeb
          ? await DeckImportService.resolveProxyBaseUrl(widget.store)
          : null;
      final authToken =
          _authToken ??
          (await SyncClient(
            store: widget.store,
            client: widget.httpClient,
          ).loadSession())?.token;

      for (var i = 0; i < selected.length; i++) {
        final summary = selected[i];
        if (!mounted) return;
        setState(() {
          _importStatusText =
              'Importando ${i + 1}/${selected.length}: ${summary.name}...';
        });

        try {
          final payload = await DeckUrlImporter.fetchDeckFromUrl(
            summary.url,
            client: widget.httpClient,
            proxyBaseUrl: proxyBaseUrl,
            authToken: authToken,
          );
          if (payload.entries.isEmpty) {
            failedNames.add(summary.name);
          } else {
            final effectivePayload = ImportedDeckPayload(
              name: (payload.name?.trim().isNotEmpty == true)
                  ? payload.name
                  : summary.name,
              format: payload.format ?? summary.format,
              description: payload.description,
              tags: payload.tags,
              customCategories: payload.customCategories,
              entries: payload.entries,
              source: payload.source ?? 'Archidekt',
            );
            final result = await DeckImportService.createAndImportDeck(
              store: widget.store,
              api: widget.api,
              payload: effectivePayload,
              catalog: widget.catalog,
              onProgress: (completed, total) {
                if (!mounted) return;
                setState(() {
                  _importStatusText =
                      'Importando ${i + 1}/${selected.length}: ${summary.name} ($completed/$total)...';
                });
              },
            );
            if (result.deck.id != null) {
              await DeckExternalSync.saveSourceLink(
                widget.store,
                result.deck.id!,
                DeckSourceLink(
                  url: summary.url,
                  source: effectivePayload.source ?? 'Archidekt',
                  lastSyncedAt: DateTime.now().toUtc(),
                  syncMode: _archidektConnected
                      ? DeckSyncMode.twoWay
                      : DeckSyncMode.pull,
                ),
              );
            }
            importedCount += 1;
          }
        } catch (_) {
          failedNames.add(summary.name);
        }

        if (!mounted) return;
        setState(() {
          _importDone = i + 1;
        });
      }

      if (!mounted) return;
      if (importedCount == 0 && failedNames.isNotEmpty) {
        setState(() {
          _importing = false;
          _importStatusText = '';
          _generalError =
              'Não foi possível importar os decks selecionados (${failedNames.take(3).join(', ')}).';
        });
        return;
      }

      Navigator.pop(
        context,
        _ArchidektBatchImportResult(
          importedCount: importedCount,
          failedNames: failedNames,
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _importing = false;
        _importStatusText = '';
        _generalError = error.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final locked = _searching || _importing;
    final allSelected =
        _results.isNotEmpty && _selectedIds.length == _results.length;

    return PopScope(
      canPop: !_importing,
      child: AlertDialog(
        title: const Text('Importar perfil Archidekt'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _usernameCtrl,
                    enabled: !locked,
                    autofocus: true,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _search(),
                    decoration: InputDecoration(
                      labelText: 'Usuário do Archidekt',
                      hintText: 'Ex: edhrec',
                      errorText: _usernameError,
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (_) {
                      if (_usernameError != null) {
                        setState(() => _usernameError = null);
                      }
                    },
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: locked ? null : _search,
                    icon: _searching
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.search, size: 18),
                    label: Text(_searching ? 'Buscando...' : 'Buscar decks'),
                  ),
                  if (_hasSearched &&
                      _results.isEmpty &&
                      _generalError == null &&
                      !_searching) ...[
                    const SizedBox(height: 12),
                    Text(
                      'Nenhum deck público encontrado para "@$_lastSearchedUser".',
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(color: AppTheme.muted),
                    ),
                  ],
                  if (_results.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${_results.length} ${_results.length == 1 ? 'deck encontrado' : 'decks encontrados'}'
                            '${_selectedIds.isNotEmpty ? ' · ${_selectedIds.length} selecionado(s)' : ''}',
                            style: Theme.of(context).textTheme.labelMedium
                                ?.copyWith(color: AppTheme.muted),
                          ),
                        ),
                        TextButton(
                          onPressed: locked ? null : _toggleSelectAll,
                          child: Text(
                            allSelected
                                ? 'Desmarcar todos'
                                : 'Selecionar todos',
                          ),
                        ),
                      ],
                    ),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 280),
                      child: Material(
                        color: AppTheme.background,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: BorderSide(
                            color: AppTheme.muted.withValues(alpha: 0.25),
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: _results.length,
                          separatorBuilder: (context, index) => Divider(
                            height: 1,
                            color: AppTheme.muted.withValues(alpha: 0.15),
                          ),
                          itemBuilder: (context, index) {
                            final deck = _results[index];
                            final selected = _selectedIds.contains(deck.id);
                            return CheckboxListTile(
                              value: selected,
                              enabled: !locked,
                              dense: true,
                              controlAffinity: ListTileControlAffinity.leading,
                              onChanged: (checked) => setState(() {
                                if (checked == true) {
                                  _selectedIds.add(deck.id);
                                } else {
                                  _selectedIds.remove(deck.id);
                                }
                              }),
                              title: Text(
                                deck.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                '${deck.format.label} · ${deck.cardCount} ${deck.cardCount == 1 ? 'carta' : 'cartas'}',
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                  if (_importing) ...[
                    const SizedBox(height: 14),
                    LinearProgressIndicator(
                      value: _importDone > 0 && _importTotal > 0
                          ? (_importDone / _importTotal).clamp(0.0, 1.0)
                          : null,
                    ),
                    if (_importStatusText.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        _importStatusText,
                        style: Theme.of(
                          context,
                        ).textTheme.bodySmall?.copyWith(color: AppTheme.muted),
                      ),
                    ],
                  ],
                  if (_generalError != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Theme.of(
                          context,
                        ).colorScheme.error.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        _generalError!,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.error,
                        ),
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
            onPressed: _importing ? null : () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: (locked || _selectedIds.isEmpty)
                ? null
                : _importSelected,
            child: const Text('Importar selecionados'),
          ),
        ],
      ),
    );
  }
}
