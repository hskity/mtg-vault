import 'dart:math';

import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../domain/deck.dart';
import '../shared/card_widgets.dart';

Future<void> showDeckPlaytestSheet(
  BuildContext context,
  List<DeckCard> cards,
) {
  final libraryPool = <DeckCard>[
    for (final card in cards)
      if (card.zone == DeckZone.mainboard)
        for (var i = 0; i < card.quantity; i++) card,
  ];
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _DeckPlaytestSheet(pool: libraryPool),
  );
}

class _DeckPlaytestSheet extends StatefulWidget {
  const _DeckPlaytestSheet({required this.pool});
  final List<DeckCard> pool;

  @override
  State<_DeckPlaytestSheet> createState() => _DeckPlaytestSheetState();
}

class _DeckPlaytestSheetState extends State<_DeckPlaytestSheet> {
  final _random = Random();
  late List<DeckCard> _library;
  final List<DeckCard> _hand = [];
  int _mulligans = 0;

  @override
  void initState() {
    super.initState();
    _drawOpeningHand(resetMulligan: true);
  }

  void _drawOpeningHand({bool resetMulligan = false}) {
    _library = List<DeckCard>.from(widget.pool)..shuffle(_random);
    _hand.clear();
    if (resetMulligan) {
      _mulligans = 0;
    } else {
      _mulligans += 1;
    }
    final count = min(7, _library.length);
    for (var i = 0; i < count; i++) {
      _hand.add(_library.removeLast());
    }
    setState(() {});
  }

  void _drawOne() {
    if (_library.isEmpty) return;
    setState(() => _hand.add(_library.removeLast()));
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.85,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Simulador de Mão Inicial', style: text.titleLarge),
                        Text(
                          'Mão: ${_hand.length} · Grimório: ${_library.length} · Mulligans: $_mulligans',
                          style: text.bodySmall?.copyWith(color: AppTheme.muted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (widget.pool.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('Adicione cartas ao Deck Principal para testar.'),
                )
              else
                Flexible(
                  child: GridView.builder(
                    shrinkWrap: true,
                    gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 140,
                      mainAxisExtent: 190,
                      crossAxisSpacing: 8,
                      mainAxisSpacing: 8,
                    ),
                    itemCount: _hand.length,
                    itemBuilder: (context, index) {
                      final card = _hand[index];
                      return Column(
                        children: [
                          Expanded(child: CardPicture(card.thumbnailUri, width: 110)),
                          const SizedBox(height: 4),
                          Text(
                            card.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.labelSmall,
                          ),
                        ],
                      );
                    },
                  ),
                ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  OutlinedButton.icon(
                    onPressed: widget.pool.isEmpty
                        ? null
                        : () => _drawOpeningHand(resetMulligan: false),
                    icon: const Icon(Icons.refresh),
                    label: const Text('Mulligan'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _library.isEmpty ? null : _drawOne,
                    icon: const Icon(Icons.add_card),
                    label: const Text('Comprar 1'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Fechar'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
