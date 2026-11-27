import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app_theme.dart';
import '../../data/collection_store.dart';
import '../../data/official_images.dart';
import '../../data/scryfall_client.dart';
import '../../domain/card_print.dart';
import '../../domain/collection_card.dart';
import '../../domain/deck.dart';
import '../../domain/deck_categorizer.dart';
import '../../domain/deck_url_importer.dart';
import '../../domain/external_card_resolver.dart';
import '../cards/search_screen.dart';
import '../scanner/scanner_screen.dart';
import '../shared/card_widgets.dart';
import 'deck_playtest_sheet.dart';
import 'deck_stats_view.dart';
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

class DeckBuilderScreen extends StatefulWidget {
  const DeckBuilderScreen({
    super.key,
    required this.store,
    required this.api,
    required this.initialDeck,
  });

  final CollectionStore store;
  final ScryfallClient api;
  final Deck initialDeck;

  @override
  State<DeckBuilderScreen> createState() => _DeckBuilderScreenState();
}

class _DeckBuilderScreenState extends State<DeckBuilderScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 4, vsync: this);
  late Deck _deck = widget.initialDeck;
  List<DeckCard> _cards = [];
  Map<String, int> _ownedByName = {};
  _DeckGroupBy _groupBy = _DeckGroupBy.category;
  bool _multiCategory = false;
  String _query = '';
  bool _loading = true;
  final Set<String> _collapsed = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final freshDeck = await widget.store.findDeck(_deck.id!);
      final cards = await widget.store.deckCards(_deck.id!);
      final owned = await widget.store.collectionQuantitiesByName();
      if (!mounted) return;
      OfficialImages.prefetch(cards.map((c) => c.thumbnailUri));
      setState(() {
        if (freshDeck != null) _deck = freshDeck;
        _cards = cards;
        _ownedByName = owned;
        _loading = false;
      });
    } catch (error) {
      if (mounted) {
        setState(() => _loading = false);
        showError(context, error);
      }
    }
  }

  List<String> get _allCategories => [
    ...DeckCategorizer.defaultCategories,
    ..._deck.customCategories.where(
      (c) => !DeckCategorizer.defaultCategories.contains(c),
    ),
  ];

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
        zone: defaultZone,
        primaryCategory: cats.first,
        categories: cats,
        imageUri: picked.imageUri,
        cardJson: jsonEncode(picked.raw),
      ),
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
          final filtered = collectionCards
              .where(
                (c) =>
                    search.isEmpty ||
                    c.name.toLowerCase().contains(search.toLowerCase()),
              )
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
        zone: defaultZone,
        primaryCategory: cats.first,
        categories: cats,
        imageUri: chosen.imageUri,
        cardJson: chosen.cardJson,
      ),
    );
    await _load();
  }

  Future<void> _showAddMenu() async {
    final currentZone = switch (_tabs.index) {
      1 => DeckZone.sideboard,
      2 => DeckZone.maybeboard,
      _ => DeckZone.mainboard,
    };
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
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
    if (action == 'scryfall') {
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
    var imported = 0;
    final notFound = <String>[];
    for (final entry in entries) {
      try {
        CardPrint? card;
        if (entry.scryfallId != null) {
          card = (await widget.api.cardById(entry.scryfallId!)).value;
        }
        if (card == null) {
          final query = entry.setCode != null
              ? '!"${entry.name}" set:${entry.setCode}'
              : '!"${entry.name}"';
          final result = await widget.api.searchPrints(query);
          card = result.value.isNotEmpty
              ? result.value.first
              : (await widget.api.searchPrints('"${entry.name}"'))
                    .value
                    .firstOrNull;
        }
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
        final importedCats = entry.categories.isNotEmpty
            ? entry.categories
            : [if (entry.category != null) entry.category!];
        final primary = importedCats.isNotEmpty
            ? importedCats.first
            : autoCats.first;
        final allCats = {
          primary,
          ...importedCats,
          ...autoCats,
        }.toList(growable: false);
        await widget.store.addCardToDeck(
          DeckCard(
            deckId: _deck.id!,
            scryfallId: card.id,
            name: card.displayName,
            setCode: card.setCode,
            collectorNumber: card.collectorNumber,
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
    await _load();
    if (mounted) {
      final msg = notFound.isEmpty
          ? '$imported registros importados.'
          : '$imported importados. Não encontrados: ${notFound.take(3).join(', ')}';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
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
          zone: targetZone,
          primaryCategory: cats.first,
          categories: cats,
          imageUri: card.imageUri,
          cardJson: jsonEncode(card.raw),
        ),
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
    final noteController = TextEditingController(text: card.note);
    var busy = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          final categories = _allCategories;
          Future<void> addCustomCategory() async {
            final controller = TextEditingController();
            final created = await showDialog<String>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Nova categoria'),
                content: TextField(
                  controller: controller,
                  autofocus: true,
                  maxLength: 32,
                  decoration: const InputDecoration(
                    labelText: 'Ex: Blink, Sacrifício, Tokens',
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancelar'),
                  ),
                  FilledButton(
                    onPressed: () =>
                        Navigator.pop(context, controller.text.trim()),
                    child: const Text('Criar'),
                  ),
                ],
              ),
            );
            controller.dispose();
            if (created != null && created.isNotEmpty) {
              final nextCustom = {..._deck.customCategories, created}.toList();
              await widget.store.updateDeck(
                _deck.copyWith(customCategories: nextCustom),
              );
              _deck = _deck.copyWith(customCategories: nextCustom);
              update(() {
                primary = created;
                secondary.add(created);
              });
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
                note: noteController.text.trim(),
              );
              await widget.store.updateDeckCard(updated);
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
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        CardPicture(card.imageUri ?? card.thumbnailUri, width: 92),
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
                    const SizedBox(height: 12),
                    DropdownButtonFormField<DeckZone>(
                      initialValue: zone,
                      decoration: const InputDecoration(labelText: 'Zona'),
                      items: DeckZone.values
                          .map(
                            (z) => DropdownMenuItem(
                              value: z,
                              child: Text(z.label),
                            ),
                          )
                          .toList(),
                      onChanged: (v) => update(() => zone = v!),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: categories.contains(primary)
                                ? primary
                                : categories.first,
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
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        TextButton.icon(
                          onPressed: busy
                              ? null
                              : () async {
                                  await widget.store.removeDeckCard(card.id!);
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
      final next = _deck.copyWith(
        name: name.text.trim(),
        format: format,
        description: desc.text.trim(),
        tags: tags.toList(),
      );
      await widget.store.updateDeck(next);
      await _load();
    }
    name.dispose();
    desc.dispose();
  }

  Future<void> _importOrExport() async {
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.paste),
              title: const Text('Importar lista (Texto ou CSV)'),
              subtitle: const Text('LigaMagic, ManaBox, Archidekt, Moxfield e MTGA'),
              onTap: () => Navigator.pop(context, 'import'),
            ),
            ListTile(
              leading: const Icon(Icons.link),
              title: const Text('Importar por link (Archidekt)'),
              subtitle: const Text('Cole a URL do deck para importar com categorias'),
              onTap: () => Navigator.pop(context, 'import_url'),
            ),
            ListTile(
              leading: const Icon(Icons.copy),
              title: const Text('Copiar lista com categorias'),
              subtitle: const Text('Compatível com Archidekt'),
              onTap: () => Navigator.pop(context, 'export_cats'),
            ),
            ListTile(
              leading: const Icon(Icons.content_copy),
              title: const Text('Copiar lista simples'),
              subtitle: const Text('Compatível com MTG Arena / Moxfield'),
              onTap: () => Navigator.pop(context, 'export_plain'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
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
              hintText: 'https://archidekt.com/decks/123456/...',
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
        final entries = await DeckUrlImporter.fetchFromUrl(url);
        if (entries.isEmpty) {
          if (mounted) {
            setState(() => _loading = false);
            showError(context, 'Nenhuma carta encontrada neste link.');
          }
          return;
        }
        await _importParsedEntries(entries);
      } catch (error) {
        if (mounted) {
          setState(() => _loading = false);
          showError(context, error);
        }
      }
      return;
    }
    if (action == 'export_cats' || action == 'export_plain') {
      final text = DeckListCodec.exportText(
        _deck,
        _cards,
        includeCategories: action == 'export_cats',
      );
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Lista copiada para a área de transferência.')),
        );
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

    final entries = DeckListCodec.parse(submitted);
    if (entries.isEmpty) {
      showError(context, 'Nenhuma carta válida encontrada no texto.');
      return;
    }

    setState(() => _loading = true);
    var imported = 0;
    final notFound = <String>[];
    for (final entry in entries) {
      try {
        CardPrint? card;
        if (entry.scryfallId != null) {
          card = (await widget.api.cardById(entry.scryfallId!)).value;
        }
        if (card == null) {
          final query = entry.setCode != null
              ? '!"${entry.name}" set:${entry.setCode}'
              : '!"${entry.name}"';
          final result = await widget.api.searchPrints(query);
          card = result.value.isNotEmpty
              ? result.value.first
              : (await widget.api.searchPrints('"${entry.name}"'))
                    .value
                    .firstOrNull;
        }
        if (card == null) {
          notFound.add(entry.name);
          continue;
        }
        final autoCats = DeckCategorizer.categorize(
          typeLine: card.typeLine,
          oracleText: card.oracleText,
          zone: entry.zone,
        );
        final importedCats = entry.categories.isNotEmpty
            ? entry.categories
            : [if (entry.category != null) entry.category!];
        final primary = importedCats.isNotEmpty
            ? importedCats.first
            : autoCats.first;
        final allCats = {
          primary,
          ...importedCats,
          ...autoCats,
        }.toList(growable: false);
        await widget.store.addCardToDeck(
          DeckCard(
            deckId: _deck.id!,
            scryfallId: card.id,
            name: card.displayName,
            setCode: card.setCode,
            collectorNumber: card.collectorNumber,
            zone: entry.zone,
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
    await _load();
    if (mounted) {
      final msg = notFound.isEmpty
          ? '$imported registros importados.'
          : '$imported importados. Não encontrados: ${notFound.take(3).join(', ')}';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final activeCount = _cards
        .where(
          (c) => c.zone == DeckZone.commander || c.zone == DeckZone.mainboard,
        )
        .fold<int>(0, (s, c) => s + c.quantity);

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_deck.name, overflow: TextOverflow.ellipsis),
            Text(
              '${_deck.format.label} · $activeCount/${_deck.format.targetSize}',
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: AppTheme.muted),
            ),
          ],
        ),
        actions: [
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
          IconButton(
            tooltip: 'Editar deck',
            onPressed: _loading ? null : _editDeckMeta,
            icon: const Icon(Icons.edit_outlined),
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          isScrollable: true,
          tabs: const [
            Tab(text: 'Deck'),
            Tab(text: 'Sideboard'),
            Tab(text: 'Maybeboard'),
            Tab(text: 'Estatísticas'),
          ],
        ),
      ),
      floatingActionButton: ListenableBuilder(
        listenable: _tabs,
        builder: (context, _) => _tabs.index == 3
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
                  DeckStatsView(
                    deck: _deck,
                    cards: _cards,
                    ownedByName: _ownedByName,
                  ),
                ],
              ),
      ),
    );
  }

  Widget _buildZoneView(List<DeckZone> zones) {
    final zoneCards = _cards
        .where((c) => zones.contains(c.zone))
        .where(
          (c) =>
              _query.isEmpty ||
              c.name.toLowerCase().contains(_query.toLowerCase()),
        )
        .toList();

    final groups = _groupCards(zoneCards);

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<_DeckGroupBy>(
                        initialValue: _groupBy,
                        decoration: const InputDecoration(
                          labelText: 'Agrupar por',
                          isDense: true,
                        ),
                        items: _DeckGroupBy.values
                            .map(
                              (g) => DropdownMenuItem(
                                value: g,
                                child: Text(g.label),
                              ),
                            )
                            .toList(),
                        onChanged: (v) => setState(() => _groupBy = v!),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        decoration: const InputDecoration(
                          labelText: 'Filtrar cartas',
                          prefixIcon: Icon(Icons.search, size: 18),
                          isDense: true,
                        ),
                        onChanged: (v) => setState(() => _query = v),
                      ),
                    ),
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
                    onChanged: (v) => setState(() => _multiCategory = v),
                  ),
              ],
            ),
          ),
        ),
        if (groups.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Nenhuma carta nesta zona. Toque em "Adicionar carta" ou importe uma lista.',
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          )
        else
          for (final group in groups) ...[
            SliverToBoxAdapter(
              child: InkWell(
                onTap: () => setState(() {
                  if (_collapsed.contains(group.title)) {
                    _collapsed.remove(group.title);
                  } else {
                    _collapsed.add(group.title);
                  }
                }),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  color: AppTheme.surface.withValues(alpha: 0.7),
                  child: Row(
                    children: [
                      Icon(
                        _collapsed.contains(group.title)
                            ? Icons.expand_more
                            : Icons.expand_less,
                        size: 20,
                        color: AppTheme.accent,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          group.title,
                          style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            color: AppTheme.accent,
                          ),
                        ),
                      ),
                      Text(
                        '${group.totalCount}',
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (!_collapsed.contains(group.title))
              SliverList(
                delegate: SliverChildBuilderDelegate((context, index) {
                  final item = group.items[index];
                  final owned = _ownedByName[item.card.name.toLowerCase()] ?? 0;
                  final hasEnough = owned >= item.card.quantity;
                  return Opacity(
                    opacity: item.isSecondary ? 0.62 : 1.0,
                    child: ListTile(
                      onTap: () => _editCard(item.card),
                      leading: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (item.card.colorTag != DeckCardTag.none)
                            Container(
                              width: 4,
                              height: 44,
                              margin: const EdgeInsets.only(right: 6),
                              decoration: BoxDecoration(
                                color: Color(item.card.colorTag.colorValue),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          CardPicture(item.card.thumbnailUri, width: 36),
                        ],
                      ),
                      title: Text(
                        item.card.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        [
                          if (item.card.manaCost.isNotEmpty) item.card.manaCost,
                          item.card.primaryCategory,
                          if (item.isSecondary) 'secundária',
                          if (owned > 0)
                            hasEnough ? 'Na coleção ($owned)' : 'Parcial ($owned/${item.card.quantity})'
                          else
                            'Falta na coleção',
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: hasEnough
                              ? const Color(0xFF81C784)
                              : AppTheme.muted,
                        ),
                      ),
                      trailing: Text(
                        '${item.card.quantity}×',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    ),
                  );
                }, childCount: group.items.length),
              ),
          ],
        const SliverToBoxAdapter(child: SizedBox(height: 100)),
      ],
    );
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
          return DeckCategorizer.sortOrder(
            a,
          ).compareTo(DeckCategorizer.sortOrder(b));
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

class _CardGroup {
  _CardGroup({required this.title, required this.items});
  final String title;
  final List<_GroupedCardItem> items;

  int get totalCount => items.fold<int>(0, (sum, i) => sum + i.card.quantity);
}

class _GroupedCardItem {
  const _GroupedCardItem(this.card, {this.isSecondary = false});
  final DeckCard card;
  final bool isSecondary;
}
