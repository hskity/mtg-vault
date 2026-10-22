import 'package:flutter/material.dart';

import '../../data/collection_store.dart';
import '../../data/scryfall_client.dart';
import '../../domain/card_print.dart';
import '../../domain/collection_card.dart';
import '../shared/card_widgets.dart';
import 'confirmation_screen.dart';

class SearchScreen extends StatefulWidget {
  const SearchScreen({
    super.key,
    required this.store,
    required this.api,
    this.onAdded,
    this.selectOnly = false,
    this.collectionId = 1,
  });
  final CollectionStore store;
  final ScryfallClient api;
  final ValueChanged<int>? onAdded;
  final bool selectOnly;
  final int collectionId;
  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _query = TextEditingController();
  final _set = TextEditingController();
  String _language = '';
  List<CardPrint> _cards = [];
  bool _busy = false, _searched = false, _stale = false;
  String? _error;
  @override
  void dispose() {
    _query.dispose();
    _set.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    if (_busy || _query.text.trim().isEmpty) return;
    final set = _set.text.trim().toLowerCase();
    if (set.isNotEmpty && !RegExp(r'^[a-z0-9]{2,8}$').hasMatch(set)) {
      showError(context, 'Código de edição inválido.');
      return;
    }
    final name = _query.text.trim().replaceAll('"', '').replaceAll('\\', '');
    setState(() {
      _busy = true;
      _error = null;
      _cards = [];
      _searched = true;
    });
    try {
      final result = await widget.api.searchPrints(
        '"$name"${set.isEmpty ? '' : ' set:$set'}${_language.isEmpty ? '' : ' lang:$_language'}',
      );
      if (mounted)
        setState(() {
          _cards = result.value;
          _stale = result.stale;
        });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _select(CardPrint card) async {
    if (widget.selectOnly) {
      Navigator.pop(context, card);
      return;
    }
    final saved = await Navigator.push<CollectionCard>(
      context,
      MaterialPageRoute(
        builder: (_) => ConfirmationScreen(
          card: card,
          store: widget.store,
          collectionId: widget.collectionId,
          stale: _stale,
          onAdded: widget.onAdded,
        ),
      ),
    );
    if (mounted && saved != null) Navigator.pop(context, saved);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Buscar carta e edição')),
    body: CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    TextField(
                      controller: _query,
                      enabled: !_busy,
                      decoration: const InputDecoration(
                        labelText: 'Nome da carta',
                      ),
                      onSubmitted: (_) => _search(),
                    ),
                    TextField(
                      controller: _set,
                      enabled: !_busy,
                      decoration: const InputDecoration(
                        labelText: 'Código da edição (opcional)',
                        hintText: 'm11',
                      ),
                    ),
                    DropdownButtonFormField<String>(
                      initialValue: _language,
                      decoration: const InputDecoration(labelText: 'Idioma'),
                      items:
                          [
                                '',
                                'en',
                                'pt',
                                'es',
                                'fr',
                                'de',
                                'it',
                                'ja',
                                'ko',
                                'ru',
                                'zhs',
                                'zht',
                              ]
                              .map(
                                (l) => DropdownMenuItem(
                                  value: l,
                                  child: Text(
                                    l.isEmpty ? 'Todos' : languageLabel(l),
                                  ),
                                ),
                              )
                              .toList(),
                      onChanged: _busy
                          ? null
                          : (value) => setState(() => _language = value!),
                    ),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: _busy ? null : _search,
                      child: Text(_busy ? 'Buscando…' : 'Buscar impressões'),
                    ),
                  ],
                ),
              ),
              if (_busy) const LinearProgressIndicator(),
              if (_stale && !_busy && _error == null)
                const Padding(
                  padding: EdgeInsets.all(8),
                  child: Text('Resultados de cache vencido.'),
                ),
              if (_error != null)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(_error!),
                  ),
                )
              else if (_cards.isEmpty)
                Center(
                  child: Text(
                    _searched && !_busy
                        ? 'Nenhuma impressão encontrada. Revise os filtros.'
                        : 'Pesquise e selecione a edição correta.',
                  ),
                ),
            ],
          ),
        ),
        SliverList.builder(
          itemCount: _cards.length,
          itemBuilder: (_, index) {
            final card = _cards[index];
            return PrintOption(card: card, onSelect: () => _select(card));
          },
        ),
      ],
    ),
  );
}
