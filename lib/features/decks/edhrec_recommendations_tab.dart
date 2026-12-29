import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../data/collection_store.dart';
import '../../data/deck_import_service.dart';
import '../../data/local_catalog.dart';
import '../../data/scryfall_client.dart';
import '../../data/sync_client.dart';
import '../../domain/deck.dart';
import '../../domain/deck_categorizer.dart';
import '../../domain/edhrec_service.dart';
import '../shared/card_widgets.dart';

class EdhrecRecommendationsTab extends StatefulWidget {
  const EdhrecRecommendationsTab({
    super.key,
    required this.deck,
    required this.cards,
    required this.ownedByName,
    required this.store,
    required this.api,
    required this.onCardAdded,
    this.catalog,
    this.edhrecService,
  });

  final Deck deck;
  final List<DeckCard> cards;
  final Map<String, int> ownedByName;
  final CollectionStore store;
  final ScryfallClient api;
  final LocalCatalog? catalog;
  final EdhrecService? edhrecService;
  final Future<void> Function() onCardAdded;

  static List<String> detectCommanders(List<DeckCard> cards) {
    final seen = <String>{};
    final names = <String>[];
    for (final card in cards) {
      if (card.zone == DeckZone.commander ||
          DeckCategorizer.isCommanderCategory(card.primaryCategory)) {
        final clean = card.name.trim();
        final key = clean.toLowerCase();
        if (clean.isNotEmpty && seen.add(key)) {
          names.add(clean);
        }
      }
    }
    return names;
  }

  static List<String> detectCommanderCandidates(List<DeckCard> cards) {
    final commanders = detectCommanders(
      cards,
    ).map((n) => n.toLowerCase()).toSet();
    final seen = <String>{};
    final names = <String>[];
    for (final card in cards) {
      final typeLower = card.typeLine.toLowerCase();
      final isLegendary = typeLower.contains('legendary');
      final isValidType =
          typeLower.contains('creature') || typeLower.contains('planeswalker');
      if (!isLegendary || !isValidType) continue;
      final clean = card.name.trim();
      final key = clean.toLowerCase();
      if (clean.isNotEmpty && !commanders.contains(key) && seen.add(key)) {
        names.add(clean);
      }
    }
    return names;
  }

  @override
  State<EdhrecRecommendationsTab> createState() =>
      _EdhrecRecommendationsTabState();
}

class _EdhrecRecommendationsTabState extends State<EdhrecRecommendationsTab>
    with AutomaticKeepAliveClientMixin {
  late EdhrecService _service = widget.edhrecService ?? const EdhrecService();
  final TextEditingController _commanderSearchController =
      TextEditingController();
  final TextEditingController _filterController = TextEditingController();

  bool _loading = false;
  String? _error;
  bool _lastNotFoundAsCommander = false;
  EdhrecPageResult? _result;
  List<EdhrecThemeTag> _cachedThemes = const [];

  List<String> _activeCommanderNames = const [];
  String? _manualCardQuery;
  bool _isManualOverride = false;
  bool _searchExpanded = false;
  bool _searchAsCard = false;

  EdhrecBudgetFilter _budget = EdhrecBudgetFilter.any;
  String? _selectedThemeSlug;
  String? _selectedSectionKey;
  String _filterQuery = '';
  bool _hideInDeck = false;
  final Map<String, DeckZone> _addingCardZones = {};
  int _requestSeq = 0;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    final detected = EdhrecRecommendationsTab.detectCommanders(widget.cards);
    if (detected.isNotEmpty) {
      _activeCommanderNames = detected;
      _searchExpanded = false;
      _loadRecommendations();
    } else {
      _searchExpanded = true;
    }
  }

  @override
  void didUpdateWidget(covariant EdhrecRecommendationsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.edhrecService != widget.edhrecService) {
      _service = widget.edhrecService ?? const EdhrecService();
    }
    if (!_isManualOverride) {
      final oldDetected = EdhrecRecommendationsTab.detectCommanders(
        oldWidget.cards,
      );
      final newDetected = EdhrecRecommendationsTab.detectCommanders(
        widget.cards,
      );
      if (oldDetected.join('|').toLowerCase() !=
          newDetected.join('|').toLowerCase()) {
        _activeCommanderNames = newDetected;
        _manualCardQuery = null;
        _selectedThemeSlug = null;
        _budget = EdhrecBudgetFilter.any;
        _selectedSectionKey = null;
        _cachedThemes = const [];
        if (newDetected.isNotEmpty) {
          _searchExpanded = false;
          _loadRecommendations();
        } else {
          _result = null;
          _error = null;
          _searchExpanded = true;
        }
      }
    }
  }

  @override
  void dispose() {
    _commanderSearchController.dispose();
    _filterController.dispose();
    super.dispose();
  }

  Future<void> _loadRecommendations({bool resetSection = true}) async {
    final isCardSearch = _manualCardQuery != null;
    if (!isCardSearch && _activeCommanderNames.isEmpty) {
      return;
    }
    final seq = ++_requestSeq;
    setState(() {
      _loading = true;
      _error = null;
      _lastNotFoundAsCommander = false;
      if (resetSection) {
        _selectedSectionKey = null;
      }
    });

    try {
      final proxyBaseUrl = (_service.proxyBaseUrl?.trim().isNotEmpty == true)
          ? _service.proxyBaseUrl
          : (kIsWeb
                ? await DeckImportService.resolveProxyBaseUrl(widget.store)
                : null);
      final authToken = (_service.authToken?.trim().isNotEmpty == true)
          ? _service.authToken
          : (kIsWeb || proxyBaseUrl != null
                ? SyncClient.parseSessionEntry(
                    await widget.store.readCache(SyncClient.sessionCacheKey),
                  )?.token
                : null);
      final result = isCardSearch
          ? await _service.fetchCardRecommendations(
              _manualCardQuery!,
              proxyBaseUrl: proxyBaseUrl,
              authToken: authToken,
            )
          : await _service.fetchCommanderRecommendations(
              _activeCommanderNames,
              themeSlug: _selectedThemeSlug,
              budget: _budget,
              proxyBaseUrl: proxyBaseUrl,
              authToken: authToken,
            );
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        _result = result;
        if (result.isCardPage) {
          _cachedThemes = const [];
        } else if (result.themes.isNotEmpty || _selectedThemeSlug == null) {
          _cachedThemes = result.themes;
        }
        _loading = false;
      });
    } catch (err) {
      if (!mounted || seq != _requestSeq) return;
      final notFoundCommander =
          !isCardSearch && err is EdhrecException && err.statusCode == 404;
      setState(() {
        _error = err.toString();
        _lastNotFoundAsCommander = notFoundCommander;
        _loading = false;
      });
    }
  }

  void _submitManualSearch({bool? forceCardMode}) {
    final query = _commanderSearchController.text.trim();
    if (query.isEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Digite o nome de um comandante ou carta.'),
          ),
        );
      return;
    }
    final asCard = forceCardMode ?? _searchAsCard;
    FocusScope.of(context).unfocus();
    setState(() {
      _isManualOverride = true;
      _searchAsCard = asCard;
      _budget = EdhrecBudgetFilter.any;
      _selectedThemeSlug = null;
      _selectedSectionKey = null;
      _cachedThemes = const [];
      if (asCard) {
        _manualCardQuery = query;
        _activeCommanderNames = const [];
      } else {
        _manualCardQuery = null;
        _activeCommanderNames = [query];
      }
    });
    _loadRecommendations();
  }

  void _selectCandidate(String name) {
    _commanderSearchController.text = name;
    setState(() {
      _isManualOverride = true;
      _searchAsCard = false;
      _manualCardQuery = null;
      _activeCommanderNames = [name];
      _budget = EdhrecBudgetFilter.any;
      _selectedThemeSlug = null;
      _selectedSectionKey = null;
      _cachedThemes = const [];
    });
    _loadRecommendations();
  }

  void _resetToDeckCommander(List<String> detectedCommanders) {
    _commanderSearchController.clear();
    setState(() {
      _isManualOverride = false;
      _searchAsCard = false;
      _manualCardQuery = null;
      _activeCommanderNames = detectedCommanders;
      _budget = EdhrecBudgetFilter.any;
      _selectedThemeSlug = null;
      _selectedSectionKey = null;
      _cachedThemes = const [];
      _searchExpanded = false;
    });
    _loadRecommendations();
  }

  void _selectBudget(EdhrecBudgetFilter budget) {
    if (_budget == budget && _selectedThemeSlug == null) return;
    setState(() {
      _budget = budget;
      _selectedThemeSlug = null;
    });
    _loadRecommendations();
  }

  void _selectTheme(String slug) {
    final nextSlug = _selectedThemeSlug == slug ? null : slug;
    setState(() {
      _selectedThemeSlug = nextSlug;
      _budget = EdhrecBudgetFilter.any;
    });
    _loadRecommendations();
  }

  void _clearRecommendationFilter() {
    _filterController.clear();
    setState(() => _filterQuery = '');
  }

  Future<void> _addRecommendation(
    EdhrecCardRecommendation rec,
    DeckZone targetZone,
  ) async {
    final busyKey = rec.sanitizedSlug.isNotEmpty
        ? rec.sanitizedSlug
        : rec.name.toLowerCase();
    if (_addingCardZones.containsKey(busyKey)) return;
    setState(() => _addingCardZones[busyKey] = targetZone);
    try {
      final result = await DeckImportService.importEntriesIntoDeck(
        store: widget.store,
        api: widget.api,
        catalog: widget.catalog,
        deck: widget.deck,
        entries: [
          ParsedDeckEntry(
            quantity: 1,
            name: rec.name,
            scryfallId: rec.scryfallId,
            zone: targetZone,
          ),
        ],
        overrideZone: targetZone,
        source: 'EDHREC',
      );
      if (!mounted) return;
      if (result.importedEntries > 0) {
        await widget.onCardAdded();
        if (!mounted) return;
        final destLabel = targetZone == DeckZone.maybeboard
            ? 'Maybeboard'
            : 'deck';
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(content: Text('"${rec.name}" adicionada ao $destLabel.')),
          );
      } else {
        showError(
          context,
          'Não foi possível encontrar "${rec.name}" no Scryfall ou no catálogo local.',
        );
      }
    } catch (err) {
      if (mounted) showError(context, err);
    } finally {
      if (mounted) {
        setState(() => _addingCardZones.remove(busyKey));
      }
    }
  }

  static Map<String, DeckZone> _buildInDeckZones(List<DeckCard> cards) {
    final map = <String, DeckZone>{};
    int priority(DeckZone zone) => switch (zone) {
      DeckZone.commander => 3,
      DeckZone.mainboard => 3,
      DeckZone.sideboard => 2,
      DeckZone.maybeboard => 1,
    };
    void register(String key, DeckZone zone) {
      if (key.isEmpty) return;
      final prev = map[key];
      if (prev == null || priority(zone) > priority(prev)) {
        map[key] = zone;
      }
    }

    for (final card in cards) {
      final full = card.name.trim().toLowerCase();
      final front = card.name.split(' // ').first.trim().toLowerCase();
      register(full, card.zone);
      register(front, card.zone);
    }
    return map;
  }

  static Map<String, int> _buildNormalizedOwned(Map<String, int> ownedByName) {
    final map = <String, int>{};
    for (final entry in ownedByName.entries) {
      final full = entry.key.trim().toLowerCase();
      final front = entry.key.split(' // ').first.trim().toLowerCase();
      if (full.isNotEmpty) {
        map[full] = (map[full] ?? 0) + entry.value;
      }
      if (front.isNotEmpty && front != full) {
        final existing = map[front] ?? 0;
        if (entry.value > existing) {
          map[front] = entry.value;
        }
      }
    }
    return map;
  }

  static DeckZone? _lookupZone(
    Map<String, DeckZone> inDeckZones,
    EdhrecCardRecommendation rec,
  ) {
    final full = rec.name.trim().toLowerCase();
    final front = rec.name.split(' // ').first.trim().toLowerCase();
    return inDeckZones[full] ?? inDeckZones[front];
  }

  static int _lookupOwned(
    Map<String, int> normalizedOwned,
    EdhrecCardRecommendation rec,
  ) {
    final full = rec.name.trim().toLowerCase();
    final front = rec.name.split(' // ').first.trim().toLowerCase();
    return normalizedOwned[full] ?? normalizedOwned[front] ?? 0;
  }

  static bool _isInMainDeck(DeckZone? zone) =>
      zone == DeckZone.commander || zone == DeckZone.mainboard;

  String _sectionKey(int index, EdhrecCardSection section) =>
      '$index:${section.tag}:${section.header}';

  Widget _centeredMaxWidth(Widget child) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 1280),
      child: SizedBox(width: double.infinity, child: child),
    ),
  );

  Widget _buildRecommendationTile({
    required ({
      int index,
      EdhrecCardSection section,
      List<EdhrecCardRecommendation> cards,
    })
    group,
    required int index,
    required Map<String, DeckZone> inDeckZones,
    required Map<String, int> normalizedOwned,
    required bool isGrid,
  }) {
    final rec = group.cards[index];
    final busyKey = rec.sanitizedSlug.isNotEmpty
        ? rec.sanitizedSlug
        : rec.name.toLowerCase();
    final busyZone = _addingCardZones[busyKey];
    final existingZone = _lookupZone(inDeckZones, rec);
    final owned = _lookupOwned(normalizedOwned, rec);
    return _EdhrecRecommendationTile(
      key: ValueKey(
        'edhrec-card-${group.index}-${rec.sanitizedSlug}-$index',
      ),
      recommendation: rec,
      existingZone: existingZone,
      ownedCount: owned,
      busyZone: busyZone,
      isGrid: isGrid,
      onAddToDeck: () => _addRecommendation(rec, DeckZone.mainboard),
      onAddToMaybeboard: () => _addRecommendation(rec, DeckZone.maybeboard),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final text = Theme.of(context).textTheme;
    final detectedCommanders = EdhrecRecommendationsTab.detectCommanders(
      widget.cards,
    );
    final candidates = EdhrecRecommendationsTab.detectCommanderCandidates(
      widget.cards,
    );
    final hasActiveTarget =
        _manualCardQuery != null || _activeCommanderNames.isNotEmpty;
    final inDeckZones = _buildInDeckZones(widget.cards);
    final normalizedOwned = _buildNormalizedOwned(widget.ownedByName);

    final sections = _result?.sections ?? const <EdhrecCardSection>[];
    final lowerQuery = _filterQuery.trim().toLowerCase();

    final seenInDeckNames = <String>{};
    for (final section in sections) {
      for (final card in section.cards) {
        final zone = _lookupZone(inDeckZones, card);
        if (_isInMainDeck(zone)) {
          seenInDeckNames.add(card.name.trim().toLowerCase());
        }
      }
    }
    final inDeckCount = seenInDeckNames.length;

    final filteredSections =
        <({int index, EdhrecCardSection section, List<EdhrecCardRecommendation> cards})>[];
    var totalVisibleCards = 0;
    for (var i = 0; i < sections.length; i++) {
      final section = sections[i];
      final key = _sectionKey(i, section);
      if (_selectedSectionKey != null && _selectedSectionKey != key) {
        continue;
      }
      final cards = <EdhrecCardRecommendation>[
        for (final rec in section.cards)
          if ((!_hideInDeck || !_isInMainDeck(_lookupZone(inDeckZones, rec))) &&
              (lowerQuery.isEmpty ||
                  rec.name.toLowerCase().contains(lowerQuery) ||
                  rec.sectionHeader.toLowerCase().contains(lowerQuery)))
            rec,
      ];
      if (cards.isNotEmpty) {
        filteredSections.add((index: i, section: section, cards: cards));
        totalVisibleCards += cards.length;
      }
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final viewportWidth = constraints.maxWidth;
        final isDesktopGrid = viewportWidth >= 820;
        final gridHorizontalPadding = viewportWidth > 1280
            ? ((viewportWidth - 1280) / 2) + 12
            : 12.0;

        return CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: _centeredMaxWidth(
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                  child: _buildHeaderCard(
                    context,
                    text: text,
                    detectedCommanders: detectedCommanders,
                    candidates: candidates,
                    hasActiveTarget: hasActiveTarget,
                  ),
                ),
              ),
            ),
            if (_loading)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(),
                        SizedBox(height: 12),
                        Text('Consultando recomendações no EDHREC...'),
                      ],
                    ),
                  ),
                ),
              )
            else if (_error != null)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.cloud_off_outlined,
                          size: 40,
                          color: AppTheme.muted,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: text.bodyMedium?.copyWith(
                            color: AppTheme.muted,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          alignment: WrapAlignment.center,
                          children: [
                            FilledButton.tonalIcon(
                              onPressed: _loadRecommendations,
                              icon: const Icon(Icons.refresh, size: 18),
                              label: const Text('Tentar novamente'),
                            ),
                            if (_lastNotFoundAsCommander &&
                                _commanderSearchController.text
                                    .trim()
                                    .isNotEmpty)
                              OutlinedButton.icon(
                                onPressed: () =>
                                    _submitManualSearch(forceCardMode: true),
                                icon: const Icon(
                                  Icons.style_outlined,
                                  size: 18,
                                ),
                                label: const Text('Buscar como carta'),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else if (_result == null)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.auto_awesome_outlined,
                          size: 40,
                          color: AppTheme.accent,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Nenhum comandante definido neste deck.',
                          textAlign: TextAlign.center,
                          style: text.titleMedium,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Defina um comandante na zona de Comandante ou use a busca acima para explorar sinergias do EDHREC.',
                          textAlign: TextAlign.center,
                          style: text.bodySmall?.copyWith(
                            color: AppTheme.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else ...[
              SliverToBoxAdapter(
                child: _centeredMaxWidth(
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (!_result!.isCardPage) ...[
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                for (final filter
                                    in EdhrecBudgetFilter.values) ...[
                                  ChoiceChip(
                                    label: Text(filter.label),
                                    selected:
                                        _selectedThemeSlug == null &&
                                        _budget == filter,
                                    onSelected: (_) => _selectBudget(filter),
                                  ),
                                  const SizedBox(width: 6),
                                ],
                                for (final theme in _cachedThemes.take(10)) ...[
                                  ChoiceChip(
                                    label: Text(
                                      theme.count > 0
                                          ? '${theme.label} (${theme.count})'
                                          : theme.label,
                                    ),
                                    selected: _selectedThemeSlug == theme.slug,
                                    onSelected: (_) =>
                                        _selectTheme(theme.slug),
                                  ),
                                  const SizedBox(width: 6),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(height: 8),
                        ],
                        if (sections.length > 1) ...[
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                ChoiceChip(
                                  label: const Text('Todas'),
                                  selected: _selectedSectionKey == null,
                                  onSelected: (_) => setState(
                                    () => _selectedSectionKey = null,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                for (var i = 0; i < sections.length; i++) ...[
                                  ChoiceChip(
                                    label: Text(sections[i].header),
                                    selected:
                                        _selectedSectionKey ==
                                        _sectionKey(i, sections[i]),
                                    onSelected: (_) => setState(() {
                                      final key = _sectionKey(i, sections[i]);
                                      _selectedSectionKey =
                                          _selectedSectionKey == key
                                          ? null
                                          : key;
                                    }),
                                  ),
                                  const SizedBox(width: 6),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(height: 8),
                        ],
                        TextField(
                          controller: _filterController,
                          decoration: InputDecoration(
                            labelText: 'Filtrar recomendações',
                            prefixIcon: const Icon(Icons.search, size: 18),
                            suffixIcon: _filterQuery.isNotEmpty
                                ? IconButton(
                                    key: const Key('edhrec-filter-clear-button'),
                                    tooltip: 'Limpar filtro',
                                    onPressed: _clearRecommendationFilter,
                                    icon: const Icon(Icons.close, size: 18),
                                  )
                                : null,
                            isDense: true,
                          ),
                          onChanged: (value) =>
                              setState(() => _filterQuery = value),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            FilterChip(
                              key: const Key('edhrec-hide-in-deck-chip'),
                              label: Text('Ocultar já no deck ($inDeckCount)'),
                              selected: _hideInDeck,
                              onSelected: (selected) =>
                                  setState(() => _hideInDeck = selected),
                            ),
                            Text(
                              '$totalVisibleCards ${totalVisibleCards == 1 ? 'carta' : 'cartas'}',
                              style: text.bodySmall?.copyWith(
                                color: AppTheme.muted,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (filteredSections.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _filterQuery.trim().isNotEmpty
                                ? 'Nenhuma recomendação encontrada para "${_filterQuery.trim()}".'
                                : 'Nenhuma recomendação visível com os filtros atuais.',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            alignment: WrapAlignment.center,
                            children: [
                              if (_filterQuery.trim().isNotEmpty)
                                OutlinedButton.icon(
                                  onPressed: _clearRecommendationFilter,
                                  icon: const Icon(Icons.close, size: 18),
                                  label: const Text('Limpar filtro'),
                                ),
                              if (_hideInDeck)
                                OutlinedButton(
                                  onPressed: () =>
                                      setState(() => _hideInDeck = false),
                                  child: const Text('Mostrar cartas do deck'),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else
                for (final group in filteredSections) ...[
                  SliverToBoxAdapter(
                    child: _centeredMaxWidth(
                      Container(
                        margin: isDesktopGrid
                            ? const EdgeInsets.fromLTRB(12, 8, 12, 8)
                            : EdgeInsets.zero,
                        padding: EdgeInsets.symmetric(
                          horizontal: isDesktopGrid ? 14 : 16,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.surface.withValues(alpha: 0.7),
                          borderRadius: isDesktopGrid
                              ? BorderRadius.circular(10)
                              : null,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                group.section.header,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: text.titleSmall?.copyWith(
                                  color: AppTheme.accent,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            Text(
                              '${group.cards.length}',
                              style: text.labelLarge?.copyWith(
                                color: AppTheme.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (isDesktopGrid)
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        gridHorizontalPadding,
                        0,
                        gridHorizontalPadding,
                        8,
                      ),
                      sliver: SliverGrid(
                        gridDelegate:
                            const SliverGridDelegateWithMaxCrossAxisExtent(
                              maxCrossAxisExtent: 430,
                              mainAxisExtent: 162,
                              crossAxisSpacing: 12,
                              mainAxisSpacing: 12,
                            ),
                        delegate: SliverChildBuilderDelegate(
                          (context, index) => _buildRecommendationTile(
                            group: group,
                            index: index,
                            inDeckZones: inDeckZones,
                            normalizedOwned: normalizedOwned,
                            isGrid: true,
                          ),
                          childCount: group.cards.length,
                        ),
                      ),
                    )
                  else
                    SliverList.builder(
                      itemCount: group.cards.length,
                      itemBuilder: (context, index) => _buildRecommendationTile(
                        group: group,
                        index: index,
                        inDeckZones: inDeckZones,
                        normalizedOwned: normalizedOwned,
                        isGrid: false,
                      ),
                    ),
                ],
              const SliverToBoxAdapter(child: SizedBox(height: 32)),
            ],
          ],
        );
      },
    );
  }

  Widget _buildHeaderCard(
    BuildContext context, {
    required TextTheme text,
    required List<String> detectedCommanders,
    required List<String> candidates,
    required bool hasActiveTarget,
  }) {
    final activeTitle = _manualCardQuery != null
        ? _manualCardQuery!
        : _activeCommanderNames.isNotEmpty
        ? _activeCommanderNames.join(' & ')
        : 'Nenhum comandante definido';
    final activeSubtitle = _manualCardQuery != null
        ? 'Carta no EDHREC'
        : _isManualOverride
        ? 'Comandante em busca manual'
        : _activeCommanderNames.isNotEmpty
        ? (_activeCommanderNames.length > 1
              ? 'Comandantes do deck'
              : 'Comandante do deck')
        : 'Busque um comandante ou selecione um candidato';

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 2),
                child: Icon(
                  Icons.auto_awesome,
                  size: 18,
                  color: AppTheme.accent,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      activeTitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: text.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      activeSubtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall?.copyWith(color: AppTheme.muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              OutlinedButton.icon(
                onPressed: _loading || !hasActiveTarget
                    ? null
                    : () => _loadRecommendations(resetSection: false),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(Icons.refresh, size: 16),
                label: const Text('Atualizar'),
              ),
              OutlinedButton.icon(
                onPressed: _loading
                    ? null
                    : () => setState(() => _searchExpanded = !_searchExpanded),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(Icons.swap_horiz, size: 16),
                label: const Text('Trocar comandante'),
              ),
              if (_isManualOverride && detectedCommanders.isNotEmpty)
                TextButton(
                  onPressed: _loading
                      ? null
                      : () => _resetToDeckCommander(detectedCommanders),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text('Usar comandante do deck'),
                ),
            ],
          ),
          if (_searchExpanded || !hasActiveTarget) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                ChoiceChip(
                  label: const Text('Comandante'),
                  selected: !_searchAsCard,
                  onSelected: (_) => setState(() => _searchAsCard = false),
                ),
                ChoiceChip(
                  label: const Text('Carta'),
                  selected: _searchAsCard,
                  onSelected: (_) => setState(() => _searchAsCard = true),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _commanderSearchController,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _submitManualSearch(),
                    decoration: InputDecoration(
                      labelText: 'Buscar comandante no EDHREC',
                      hintText: _searchAsCard
                          ? 'Ex: Rhystic Study'
                          : "Ex: Atraxa, Praetors' Voice",
                      prefixIcon: const Icon(Icons.search, size: 18),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _loading ? null : () => _submitManualSearch(),
                  child: const Text('Buscar'),
                ),
              ],
            ),
          ],
          if (detectedCommanders.isEmpty && candidates.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              'Candidatos no deck:',
              style: text.labelSmall?.copyWith(color: AppTheme.muted),
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final candidate in candidates)
                  ActionChip(
                    avatar: const Icon(Icons.shield_outlined, size: 15),
                    label: Text(candidate),
                    onPressed: _loading
                        ? null
                        : () => _selectCandidate(candidate),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _EdhrecRecommendationTile extends StatelessWidget {
  const _EdhrecRecommendationTile({
    super.key,
    required this.recommendation,
    required this.existingZone,
    required this.ownedCount,
    required this.busyZone,
    this.isGrid = false,
    required this.onAddToDeck,
    required this.onAddToMaybeboard,
  });

  static final _uuidRegex = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  final EdhrecCardRecommendation recommendation;
  final DeckZone? existingZone;
  final int ownedCount;
  final DeckZone? busyZone;
  final bool isGrid;
  final VoidCallback onAddToDeck;
  final VoidCallback onAddToMaybeboard;

  String? _highResImageUri(EdhrecCardRecommendation rec) {
    final id = rec.scryfallId?.trim().toLowerCase();
    if (id != null && _uuidRegex.hasMatch(id)) {
      return 'https://cards.scryfall.io/normal/front/${id[0]}/${id[1]}/$id.jpg';
    }
    return rec.thumbnailUri;
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final rec = recommendation;
    final inclusionPct = rec.inclusionPercent != null
        ? (rec.inclusionPercent! * 100).round()
        : null;
    final synergyPct = rec.synergy != null ? (rec.synergy! * 100).round() : null;
    final isBusy = busyZone != null;

    final zoneBadgeText = switch (existingZone) {
      DeckZone.commander || DeckZone.mainboard => 'No deck',
      DeckZone.maybeboard => 'No Maybeboard',
      DeckZone.sideboard => 'No Sideboard',
      null => null,
    };

    final pills = <Widget>[
      if (inclusionPct != null) _InfoPill(label: '$inclusionPct% inclusão'),
      if (synergyPct != null)
        _InfoPill(
          label: '${synergyPct > 0 ? '+' : ''}$synergyPct% sinergia',
          highlight: synergyPct > 0,
        ),
      if (ownedCount > 0)
        _InfoPill(
          label: 'Na coleção: $ownedCount',
          color: const Color(0xFF81C784),
        ),
      if (zoneBadgeText != null)
        _InfoPill(
          label: zoneBadgeText,
          color: existingZone == DeckZone.maybeboard
              ? AppTheme.accent
              : const Color(0xFF81C784),
        ),
    ];

    final maybeButton = OutlinedButton(
      key: Key('edhrec-add-maybe-${rec.sanitizedSlug}'),
      onPressed: isBusy ? null : onAddToMaybeboard,
      style: OutlinedButton.styleFrom(
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        minimumSize: Size(0, isGrid ? 32 : 34),
        padding: EdgeInsets.symmetric(
          horizontal: isGrid ? 10 : 12,
          vertical: isGrid ? 4 : 6,
        ),
      ),
      child: busyZone == DeckZone.maybeboard
          ? const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Text('+ Maybe'),
    );

    final deckButton = FilledButton.tonal(
      key: Key('edhrec-add-deck-${rec.sanitizedSlug}'),
      onPressed: isBusy ? null : onAddToDeck,
      style: FilledButton.styleFrom(
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        minimumSize: Size(0, isGrid ? 32 : 34),
        padding: EdgeInsets.symmetric(
          horizontal: isGrid ? 10 : 12,
          vertical: isGrid ? 4 : 6,
        ),
      ),
      child: busyZone == DeckZone.mainboard
          ? const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Text('+ Deck'),
    );

    return Card(
      margin: isGrid
          ? EdgeInsets.zero
          : const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: isGrid
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ZoomableCardPicture(
                        name: rec.name,
                        thumbnailUri: rec.thumbnailUri,
                        imageUri: _highResImageUri(rec),
                        subtitle: rec.sectionHeader,
                        width: 42,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              rec.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: text.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              rec.sectionHeader,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.bodySmall?.copyWith(
                                color: AppTheme.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (pills.isNotEmpty)
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (var i = 0; i < pills.length; i++) ...[
                            if (i > 0) const SizedBox(width: 6),
                            pills[i],
                          ],
                        ],
                      ),
                    ),
                  const Spacer(),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          maybeButton,
                          const SizedBox(width: 8),
                          deckButton,
                        ],
                      ),
                    ),
                  ),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ZoomableCardPicture(
                        name: rec.name,
                        thumbnailUri: rec.thumbnailUri,
                        imageUri: _highResImageUri(rec),
                        subtitle: rec.sectionHeader,
                        width: 44,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              rec.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: text.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              rec.sectionHeader,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.bodySmall?.copyWith(
                                color: AppTheme.muted,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              children: pills,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 8,
                    runSpacing: 6,
                    children: [maybeButton, deckButton],
                  ),
                ],
              ),
      ),
    );
  }
}

class _InfoPill extends StatelessWidget {
  const _InfoPill({
    required this.label,
    this.color,
    this.highlight = false,
  });

  final String label;
  final Color? color;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final effectiveColor =
        color ?? (highlight ? AppTheme.accent : AppTheme.muted);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: effectiveColor.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: effectiveColor.withValues(alpha: 0.4)),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: effectiveColor,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
