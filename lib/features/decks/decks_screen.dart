import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../data/collection_store.dart';
import '../../data/scryfall_client.dart';
import '../../domain/deck.dart';
import '../shared/card_widgets.dart';
import 'deck_builder_screen.dart';

class DecksScreen extends StatefulWidget {
  const DecksScreen({super.key, required this.store, required this.api});

  final CollectionStore store;
  final ScryfallClient api;

  @override
  State<DecksScreen> createState() => _DecksScreenState();
}

class _DecksScreenState extends State<DecksScreen> {
  List<Deck> _decks = [];
  Map<int, int> _counts = {};
  bool _loading = true;
  String? _error;
  DeckFormat? _formatFilter;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final decks = await widget.store.decks();
      final counts = await widget.store.deckCardCounts();
      if (!mounted) return;
      setState(() {
        _decks = decks;
        _counts = counts;
        _loading = false;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error.toString();
          _loading = false;
        });
      }
    }
  }

  Future<void> _createDeck() async {
    final name = TextEditingController();
    final desc = TextEditingController();
    var format = DeckFormat.commander;
    final tags = <String>{};

    final created = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('Novo Deck'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: name,
                  autofocus: true,
                  maxLength: 80,
                  decoration: const InputDecoration(
                    labelText: 'Nome do deck',
                    hintText: 'Ex: Atraxa Superfriends',
                  ),
                ),
                const SizedBox(height: 8),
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
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Notas / Estratégia (opcional)',
                  ),
                ),
                const SizedBox(height: 12),
                const Text('Tags (estilo Archidekt)'),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final tag in Deck.suggestedTags.take(12))
                      FilterChip(
                        label: Text(tag),
                        selected: tags.contains(tag),
                        onSelected: (selected) => update(() {
                          if (selected) {
                            tags.add(tag);
                          } else {
                            tags.remove(tag);
                          }
                        }),
                      ),
                  ],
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
              child: const Text('Criar'),
            ),
          ],
        ),
      ),
    );

    if (created == true && mounted) {
      try {
        final deck = await widget.store.createDeck(
          name: name.text.trim(),
          format: format,
          description: desc.text.trim(),
          tags: tags.toList(),
        );
        await _load();
        if (mounted) {
          await _openDeck(deck);
        }
      } catch (error) {
        if (mounted) showError(context, error);
      }
    }
    name.dispose();
    desc.dispose();
  }

  Future<void> _openDeck(Deck deck) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => DeckBuilderScreen(
          store: widget.store,
          api: widget.api,
          initialDeck: deck,
        ),
      ),
    );
    if (mounted) await _load();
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
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible = _formatFilter == null
        ? _decks
        : _decks.where((d) => d.format == _formatFilter).toList();

    return Scaffold(
      appBar: AppBar(title: const Text('Meus decks')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _createDeck,
        icon: const Icon(Icons.add),
        label: const Text('Novo deck'),
      ),
      body: Column(
        children: [
          if (_decks.isNotEmpty)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Row(
                children: [
                  ChoiceChip(
                    label: const Text('Todos'),
                    selected: _formatFilter == null,
                    onSelected: (_) => setState(() => _formatFilter = null),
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
                        'Nenhum deck criado ainda',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Organize suas listas com categorias funcionais estilo Archidekt, curva de mana e simulador de mão inicial.',
                        textAlign: TextAlign.center,
                        style: Theme.of(
                          context,
                        ).textTheme.bodyMedium?.copyWith(color: AppTheme.muted),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
                itemCount: visible.length,
                itemBuilder: (context, index) {
                  final deck = visible[index];
                  final count = _counts[deck.id] ?? 0;
                  return Card(
                    margin: const EdgeInsets.only(bottom: 12),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => _openDeck(deck),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    deck.name,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                ),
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
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelMedium
                                        ?.copyWith(color: AppTheme.accent),
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Excluir deck',
                                  onPressed: () => _deleteDeck(deck),
                                  icon: const Icon(
                                    Icons.delete_outline,
                                    size: 20,
                                  ),
                                ),
                              ],
                            ),
                            Text(
                              deck.format.label,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: AppTheme.muted),
                            ),
                            if (deck.tags.isNotEmpty) ...[
                              const SizedBox(height: 8),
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
                },
              ),
            ),
        ],
      ),
    );
  }
}
