import '../../data/scryfall_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../data/collection_csv.dart';
import '../../domain/collection_card.dart';
import '../shared/card_widgets.dart';

Future<void> showExportSheet(
  BuildContext context,
  List<CollectionCard> cards,
  String collectionName,
  ScryfallClient api,
) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) =>
      ExportSheet(cards: cards, collectionName: collectionName, api: api),
);

class ExportSheet extends StatefulWidget {
  const ExportSheet({
    super.key,
    required this.cards,
    required this.collectionName,
    required this.api,
  });
  final List<CollectionCard> cards;
  final String collectionName;
  final ScryfallClient api;
  @override
  State<ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends State<ExportSheet> {
  CsvFormat _format = CsvFormat.ligaMagic;
  bool _busy = false;
  String _unknownLanguage = '';
  final _codes = <String, TextEditingController>{};
  @override
  void initState() {
    super.initState();
    for (final c in widget.cards) {
      _codes.putIfAbsent(
        CollectionCsv.printingGroup(c),
        () => TextEditingController(text: CollectionCsv.ligaCode(c)),
      );
    }
  }

  @override
  void dispose() {
    for (final controller in _codes.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _export() async {
    if (_busy || widget.cards.isEmpty) return;
    if (_format == CsvFormat.ligaMagic &&
        _codes.values.any((c) => c.text.trim().isEmpty)) {
      showError(context, 'Informe as siglas das edições.');
      return;
    }
    setState(() => _busy = true);
    try {
      final englishNames = <String, String>{};
      for (final card in widget.cards) {
        if (card.metadata['name'] is String ||
            card.language == 'en' ||
            englishNames.containsKey(card.scryfallId))
          continue;
        final found = (await widget.api.cardById(card.scryfallId)).value;
        if (found == null) throw StateError('Nome em inglês indisponível');
        englishNames[card.scryfallId] = found.name;
      }
      final bytes = CollectionCsv.encode(
        widget.cards,
        _format,
        ligaCodes: _codes.map((k, v) => MapEntry(k, v.text.trim())),
        unknownLanguage: _unknownLanguage,
        englishNames: englishNames,
      );
      final safeName = widget.collectionName.replaceAll(
        RegExp(r'[^a-zA-Z0-9_-]'),
        '_',
      );
      final saved = await const MethodChannel('br.com.henrique.mtg_vault/files')
          .invokeMethod<bool>('saveCsv', {
            'name': 'MTG_${safeName}_${_format.name}.csv',
            'bytes': bytes,
          });
      if (mounted && saved == true) {
        Navigator.pop(context);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('CSV salvo.')));
      }
    } catch (_) {
      if (mounted)
        showError(
          context,
          'Não foi possível salvar o CSV. Cartas antigas sem nome em inglês precisam de internet para consultar o Scryfall. Tente novamente.',
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .85,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Exportar CSV',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                Text(
                  '${widget.collectionName} · ${widget.cards.fold<int>(0, (n, c) => n + c.quantity)} cartas. Exporta a coleção selecionada inteira, sem aplicar os filtros de busca.',
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<CsvFormat>(
                  initialValue: _format,
                  decoration: const InputDecoration(labelText: 'Formato'),
                  items: CsvFormat.values
                      .map(
                        (f) => DropdownMenuItem(value: f, child: Text(f.label)),
                      )
                      .toList(),
                  onChanged: _busy
                      ? null
                      : (value) => setState(() => _format = value!),
                ),
                const SizedBox(height: 12),
                if (_format == CsvFormat.archidekt)
                  const Text(
                    'No Archidekt, escolha o mapeamento manual: Scryfall ID, Quantity, Name, Set Name, Set Code, Collector Number e Foil. Finish preserva a variante etched.',
                  ),
                if (_format == CsvFormat.moxfield)
                  const Text(
                    'Importe como coleção CSV no Moxfield. Confira a prévia de edição, número e acabamento antes de concluir.',
                  ),
                if (widget.cards.any((c) => c.language == 'und'))
                  DropdownButtonFormField<String>(
                    initialValue: _unknownLanguage,
                    decoration: const InputDecoration(
                      labelText:
                          'Idioma das cartas não identificadas (só no CSV)',
                    ),
                    items: ['', ...CollectionCsv.englishLanguages.keys]
                        .map(
                          (l) => DropdownMenuItem(
                            value: l,
                            child: Text(
                              l.isEmpty ? 'Deixar vazio' : languageLabel(l),
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: _busy
                        ? null
                        : (l) => setState(() => _unknownLanguage = l!),
                  ),
                if (_format == CsvFormat.ligaMagic)
                  ExpansionTile(
                    title: const Text('Conferir siglas da LigaMagic'),
                    subtitle: const Text(
                      'Edições e variantes podem usar siglas próprias.',
                    ),
                    children: [
                      for (final entry in _codes.entries)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: TextField(
                            controller: entry.value,
                            enabled: !_busy,
                            decoration: InputDecoration(
                              labelText:
                                  '${widget.cards.firstWhere((c) => CollectionCsv.printingGroup(c) == entry.key).setName} · ${entry.key}',
                            ),
                          ),
                        ),
                    ],
                  ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _busy || widget.cards.isEmpty ? null : _export,
                    icon: const Icon(Icons.save_alt),
                    label: Text(_busy ? 'Salvando…' : 'Salvar CSV'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
