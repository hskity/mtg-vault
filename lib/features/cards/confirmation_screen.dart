import 'package:flutter/material.dart';

import '../../data/collection_store.dart';
import '../../domain/card_print.dart';
import '../../domain/collection_card.dart';
import '../shared/card_widgets.dart';

class ConfirmationScreen extends StatefulWidget {
  const ConfirmationScreen({
    super.key,
    required this.card,
    required this.store,
    this.stale = false,
    this.confidence,
    this.recognitionNote,
    this.incorrectBuilder,
    this.initialFinish,
    this.onAdded,
    this.collectionId = 1,
  });
  final CardPrint card;
  final int collectionId;
  final CollectionStore store;
  final bool stale;
  final double? confidence;
  final String? recognitionNote;
  final WidgetBuilder? incorrectBuilder;
  final CardFinish? initialFinish;
  final ValueChanged<int>? onAdded;
  @override
  State<ConfirmationScreen> createState() => _ConfirmationScreenState();
}

class _ConfirmationScreenState extends State<ConfirmationScreen> {
  CardFinish? _finish;
  bool _foil = false, _etched = false;
  CardCondition _condition = CardCondition.unspecified;
  final _quantity = TextEditingController(text: '1');
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final options = CardFinish.values
        .where((f) => widget.card.finishes.contains(f.name))
        .toList();
    _finish = options.contains(CardFinish.nonfoil) ? CardFinish.nonfoil : null;
    if (options.contains(widget.initialFinish)) {
      _finish = widget.initialFinish;
      _foil = _finish != CardFinish.nonfoil;
      _etched = _finish == CardFinish.etched;
    }
  }

  @override
  void dispose() {
    _quantity.dispose();
    super.dispose();
  }

  void _updateFinish() {
    final finish = !_foil
        ? CardFinish.nonfoil
        : _etched
        ? CardFinish.etched
        : CardFinish.foil;
    _finish = widget.card.finishes.contains(finish.name) ? finish : null;
  }

  Future<void> _save() async {
    final quantity = int.tryParse(_quantity.text);
    if (quantity == null || quantity < 1 || _finish == null) {
      showError(context, 'Informe quantidade positiva e acabamento.');
      return;
    }
    setState(() => _saving = true);
    try {
      final saved = await widget.store.add(
        widget.card.toCollection(
          finish: _finish!,
          collectionId: widget.collectionId,
          quantity: quantity,
          condition: _condition,
          dateAdded: DateTime.now(),
          priceDate: widget.stale ? null : DateTime.now(),
        ),
      );
      widget.onAdded?.call(quantity);
      if (mounted) Navigator.pop(context, saved);
    } catch (error) {
      if (mounted) showError(context, error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final card = widget.card;
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(title: const Text('Conferir impressão')),
        body: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Center(child: CardPicture(card.imageUri, width: 220)),
            const SizedBox(height: 20),
            Text(
              card.displayName,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 12),
            Text(
              '${card.setName}\n${card.setCode.toUpperCase()} · #${card.collectorNumber}\n'
              '${card.rarity} · ${languageLabel(card.language)}',
            ),
            if (card.variants.isNotEmpty)
              Text('Variante: ${card.variants.join(', ')}'),
            if (widget.confidence != null)
              Text(
                'Confiança estimada: ${(widget.confidence! * 100).round()}%',
              ),
            if (widget.recognitionNote != null) Text(widget.recognitionNote!),
            if (widget.stale)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text(
                  'Dados do cache vencido. Confira os dados da impressão.',
                ),
              ),
            const SizedBox(height: 20),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Foil'),
              subtitle: Text(
                card.finishes.contains('nonfoil')
                    ? 'Deixe desmarcado se a carta não tiver brilho foil.'
                    : 'Esta impressão só tem acabamento foil. Marque para confirmar.',
              ),
              value: _foil,
              onChanged:
                  _saving ||
                      !(card.finishes.contains('foil') ||
                          card.finishes.contains('etched'))
                  ? null
                  : (value) => setState(() {
                      _foil = value!;
                      _etched =
                          _foil &&
                          !card.finishes.contains('foil') &&
                          card.finishes.contains('etched');
                      _updateFinish();
                    }),
            ),
            if (_foil && card.finishes.contains('etched'))
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Etched foil'),
                subtitle: const Text(
                  'Marque somente se for a variante etched.',
                ),
                value: _etched,
                onChanged: _saving || !card.finishes.contains('foil')
                    ? null
                    : (value) => setState(() {
                        _etched = value!;
                        _updateFinish();
                      }),
              ),
            const SizedBox(height: 8),
            SegmentedButton<CardFinish>(
              key: const ValueKey('confirmation-finish-toggle'),
              style: SegmentedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              showSelectedIcon: false,
              emptySelectionAllowed: true,
              segments: [
                ButtonSegment(
                  value: CardFinish.nonfoil,
                  label: const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text('Normal'),
                  ),
                  enabled: card.finishes.contains('nonfoil'),
                ),
                ButtonSegment(
                  value: CardFinish.foil,
                  label: const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text('Foil'),
                  ),
                  enabled: card.finishes.contains('foil'),
                ),
                ButtonSegment(
                  value: CardFinish.etched,
                  label: const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text('Etched'),
                  ),
                  enabled: card.finishes.contains('etched'),
                ),
              ],
              selected: _finish == null
                  ? const <CardFinish>{}
                  : <CardFinish>{_finish!},
              onSelectionChanged: _saving
                  ? null
                  : (values) {
                      if (values.isEmpty) return;
                      final chosen = values.single;
                      if (!card.finishes.contains(chosen.name)) return;
                      setState(() {
                        _finish = chosen;
                        _foil = chosen != CardFinish.nonfoil;
                        _etched = chosen == CardFinish.etched;
                      });
                    },
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _quantity,
              enabled: !_saving,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Quantidade'),
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<CardCondition>(
              initialValue: _condition,
              decoration: const InputDecoration(
                labelText: 'Condição (opcional)',
              ),
              items: CardCondition.values
                  .map(
                    (c) => DropdownMenuItem(
                      value: c,
                      child: Text(conditionLabel(c)),
                    ),
                  )
                  .toList(),
              onChanged: _saving
                  ? null
                  : (value) => setState(() => _condition = value!),
            ),
            const SizedBox(height: 28),
            FilledButton(
              onPressed: _saving || _finish == null ? null : _save,
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(56),
              ),
              child: Text(_saving ? 'Adicionando…' : 'Adicionar à coleção'),
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: _saving
                  ? null
                  : () {
                      if (widget.incorrectBuilder == null) {
                        Navigator.pop(context);
                      } else {
                        Navigator.pushReplacement<
                          CollectionCard,
                          CollectionCard
                        >(
                          context,
                          MaterialPageRoute(builder: widget.incorrectBuilder!),
                        );
                      }
                    },
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(56),
              ),
              child: const Text('Identificação incorreta'),
            ),
          ],
        ),
      ),
    );
  }
}
