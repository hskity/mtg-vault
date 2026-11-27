import '../../domain/named_collection.dart';
import '../../data/official_images.dart';
import 'collection_picker.dart';
import 'export_sheet.dart';
import 'package:flutter/material.dart';

import '../../data/collection_store.dart';
import '../../data/scryfall_client.dart';
import '../../domain/collection_card.dart';
import '../cards/search_screen.dart';
import '../decks/deck_picker.dart';
import '../shared/card_widgets.dart';

class CollectionScreen extends StatefulWidget {
  const CollectionScreen({super.key, required this.store, required this.api});
  final CollectionStore store;
  final ScryfallClient api;
  @override
  State<CollectionScreen> createState() => _CollectionScreenState();
}

class _CollectionScreenState extends State<CollectionScreen> {
  List<CollectionCard> _cards = [];
  List<NamedCollection> _collections = [];
  int _collectionId = 1;
  String _query = '', _sort = 'Nome';
  Map<String, String> _filters = {};
  bool _loading = true, _grid = false;
  int _loadGeneration = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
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
      if (mounted)
        setState(() {
          _cards = cards;
          _collections = groups;
          _loading = false;
          _error = null;
        });
    } catch (error) {
      if (mounted && generation == _loadGeneration)
        setState(() {
          _error = error.toString();
          _loading = false;
        });
    }
  }

  bool _matches(CollectionCard card) {
    if (!card.name.toLowerCase().contains(_query.toLowerCase())) return false;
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

  List<CollectionCard> get _visible {
    final result = _cards.where(_matches).toList();
    result.sort((a, b) {
      final comparison = switch (_sort) {
        'Quantidade' => b.quantity.compareTo(a.quantity),
        'Edição' => a.setName.compareTo(b.setName),
        'Data adicionada' => b.dateAdded.compareTo(a.dateAdded),
        _ => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      };
      return comparison != 0 ? comparison : a.id!.compareTo(b.id!);
    });
    return result;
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
    if (mounted && result != null) setState(() => _filters = result);
  }

  Future<void> _add() async {
    await Navigator.push<CollectionCard>(
      context,
      MaterialPageRoute(
        builder: (_) => SearchScreen(
          store: widget.store,
          api: widget.api,
          collectionId: _collectionId,
        ),
      ),
    );
    if (mounted) await _load();
  }

  Future<void> _details(CollectionCard initial) async {
    var card = initial;
    var busy = false;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      isDismissible: false,
      enableDrag: false,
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

          return PopScope(
            canPop: !busy,
            child: SafeArea(
              child: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CardPicture(card.imageUri, width: 180),
                      const SizedBox(height: 16),
                      Text(
                        card.name,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      Text(
                        '${card.setName} · ${card.setCode.toUpperCase()} · #${card.collectorNumber}',
                      ),
                      Text(
                        '${languageLabel(card.language)} · ${finishLabel(card.finish)} · ${conditionLabel(card.condition)}',
                      ),
                      Text(
                        'Adicionada em ${card.dateAdded.toLocal().toString().split(' ').first}',
                      ),
                      const Text('Preço LigaMagic: ainda não disponível.'),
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
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final cards = _loading || _error != null ? <CollectionCard>[] : _visible;
    final total = cards.fold<int>(0, (sum, c) => sum + c.quantity);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Minhas coleções'),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Coleções e exportação',
            onSelected: (action) async {
              if (action == 'export') {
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
                  title: 'Enviar ${visible.length} registros para qual deck?',
                );
                if (deck != null && mounted) {
                  final added = await widget.store.addCollectionCardsToDeck(
                    deckId: deck.id!,
                    cards: visible,
                  );
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          '$added cartas enviadas para "${deck.name}".',
                        ),
                      ),
                    );
                  }
                }
              } else {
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
                value: 'export',
                enabled: !_loading && _error == null && _cards.isNotEmpty,
                child: const Text('Exportar CSV'),
              ),
              PopupMenuItem(
                value: 'to_deck',
                enabled: !_loading && _error == null && _visible.isNotEmpty,
                child: const Text('Enviar para Deck / Criar Deck'),
              ),
              const PopupMenuItem(value: 'create', child: Text('Nova coleção')),
            ],
          ),
          IconButton(
            tooltip: 'Filtros',
            onPressed: _loading || _error != null ? null : _filterSheet,
            icon: const Icon(Icons.filter_list),
          ),
          IconButton(
            tooltip: _grid ? 'Mostrar lista' : 'Mostrar grid',
            onPressed: () => setState(() => _grid = !_grid),
            icon: Icon(_grid ? Icons.view_list : Icons.grid_view),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _collectionId == 0 || _loading ? null : _add,
        icon: const Icon(Icons.add),
        label: const Text('Adicionar carta'),
      ),
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  if (_collections.isNotEmpty)
                    DropdownButtonFormField<int>(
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
                            child: Text(c.name),
                          ),
                        ),
                      ],
                      onChanged: _loading
                          ? null
                          : (id) {
                              setState(() {
                                _collectionId = id!;
                                _loading = true;
                                _filters = {};
                              });
                              _load();
                            },
                    ),
                  TextField(
                    decoration: const InputDecoration(
                      labelText: 'Buscar por nome',
                      prefixIcon: Icon(Icons.search),
                    ),
                    onChanged: (value) => setState(() => _query = value),
                  ),
                  DropdownButtonFormField<String>(
                    initialValue: _sort,
                    decoration: const InputDecoration(labelText: 'Ordenar por'),
                    items: ['Nome', 'Quantidade', 'Edição', 'Data adicionada']
                        .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                        .toList(),
                    onChanged: (value) => setState(() => _sort = value!),
                  ),
                  const SizedBox(height: 12),
                  Text('$total cartas · ${cards.length} registros'),
                  if (_filters.values.any((v) => v.isNotEmpty))
                    const Text('Filtros ativos'),
                  const Text(
                    'Preços e ordenação por valor aguardam integração com a LigaMagic.',
                  ),
                  if (_loading) const LinearProgressIndicator(),
                  if (_error != null) ...[
                    Text(_error!),
                    TextButton(
                      onPressed: _load,
                      child: const Text('Tentar novamente'),
                    ),
                  ],
                  if (!_loading && _error == null && cards.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'Nenhuma carta. Adicione uma ou revise os filtros.',
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (_grid)
            SliverPadding(
              padding: const EdgeInsets.all(12),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 240,
                  mainAxisExtent: 310,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                ),
                delegate: SliverChildBuilderDelegate((context, index) {
                  final card = cards[index];
                  return Card(
                    child: InkWell(
                      onTap: () => _details(card),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          children: [
                            Expanded(
                              child: CardPicture(card.thumbnailUri, width: 140),
                            ),
                            Text(
                              card.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              '${card.setCode.toUpperCase()} · #${card.collectorNumber}',
                            ),
                            Text(
                              '${card.quantity}× · ${finishLabel(card.finish)}',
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
            SliverList(
              delegate: SliverChildBuilderDelegate((context, index) {
                final card = cards[index];
                return ListTile(
                  onTap: () => _details(card),
                  leading: CardPicture(card.thumbnailUri, width: 44),
                  title: Text(card.name),
                  subtitle: Text(
                    '${card.setCode.toUpperCase()} · #${card.collectorNumber}\n'
                    '${languageLabel(card.language)} · ${finishLabel(card.finish)}',
                  ),
                  trailing: Text('${card.quantity}×'),
                );
              }, childCount: cards.length),
            ),
          const SliverToBoxAdapter(child: SizedBox(height: 100)),
        ],
      ),
    );
  }
}
