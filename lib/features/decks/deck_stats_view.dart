import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../domain/deck.dart';
import '../../domain/deck_categorizer.dart';

class DeckStatsView extends StatelessWidget {
  const DeckStatsView({
    super.key,
    required this.deck,
    required this.cards,
    required this.ownedByName,
  });

  final Deck deck;
  final List<DeckCard> cards;
  final Map<String, int> ownedByName;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final commanders = cards.where((c) => c.zone == DeckZone.commander).toList();
    final mainboard = cards.where((c) => c.zone == DeckZone.mainboard).toList();
    final activeDeck = [...commanders, ...mainboard];

    final totalCards = activeDeck.fold<int>(0, (sum, c) => sum + c.quantity);
    final landCount = activeDeck
        .where((c) => c.isLand)
        .fold<int>(0, (sum, c) => sum + c.quantity);
    final nonLandCards = activeDeck.where((c) => !c.isLand).toList();
    final nonLandCount = nonLandCards.fold<int>(0, (s, c) => s + c.quantity);
    final totalCmc = nonLandCards.fold<double>(
      0,
      (sum, c) => sum + (c.cmc * c.quantity),
    );
    final avgCmc = nonLandCount == 0 ? 0.0 : totalCmc / nonLandCount;

    var ownedCount = 0;
    var missingCount = 0;
    var totalUsd = 0.0;
    for (final card in activeDeck) {
      final owned = ownedByName[card.name.toLowerCase()] ?? 0;
      final have = owned >= card.quantity ? card.quantity : owned;
      ownedCount += have;
      missingCount += card.quantity - have;
      final price = card.unitPriceUsd;
      if (price != null) totalUsd += price * card.quantity;
    }

    // Curva de mana (CMC 0 a 7+)
    final curve = <int, int>{for (var i = 0; i <= 7; i++) i: 0};
    for (final card in nonLandCards) {
      final bucket = card.cmc.round().clamp(0, 7);
      curve[bucket] = (curve[bucket] ?? 0) + card.quantity;
    }
    final maxBucket = curve.values.fold<int>(1, (a, b) => a > b ? a : b);

    // Categorias primárias no deck ativo
    final categoryCounts = <String, int>{};
    for (final card in activeDeck) {
      categoryCounts[card.primaryCategory] =
          (categoryCounts[card.primaryCategory] ?? 0) + card.quantity;
    }
    final sortedCategories = categoryCounts.entries.toList()
      ..sort(
        (a, b) => DeckCategorizer.sortOrder(
          a.key,
        ).compareTo(DeckCategorizer.sortOrder(b.key)),
      );

    // Cores (W, U, B, R, G, C)
    final colorCounts = <String, int>{
      'W': 0,
      'U': 0,
      'B': 0,
      'R': 0,
      'G': 0,
      'C': 0,
    };
    for (final card in nonLandCards) {
      if (card.colors.isEmpty) {
        colorCounts['C'] = colorCounts['C']! + card.quantity;
      } else {
        for (final color in card.colors) {
          if (colorCounts.containsKey(color)) {
            colorCounts[color] = colorCounts[color]! + card.quantity;
          }
        }
      }
    }

    // Validações de formato
    final warnings = _buildWarnings(
      deck: deck,
      commanders: commanders,
      activeDeck: activeDeck,
      totalCards: totalCards,
    );

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
      children: [
        if (warnings.isNotEmpty) ...[
          Card(
            color: const Color(0xFF2B2118),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.warning_amber_rounded,
                        color: AppTheme.accent,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Text('Alertas de formato', style: text.titleMedium),
                    ],
                  ),
                  const SizedBox(height: 8),
                  for (final w in warnings)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        '• $w',
                        style: text.bodyMedium?.copyWith(color: AppTheme.muted),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            _StatTile(
              label: 'Cartas',
              value: '$totalCards / ${deck.format.targetSize}',
            ),
            _StatTile(label: 'Terrenos', value: '$landCount'),
            _StatTile(label: 'CMC médio', value: avgCmc.toStringAsFixed(2)),
            _StatTile(
              label: 'Na coleção',
              value: '$ownedCount (${missingCount} faltam)',
            ),
            if (totalUsd > 0)
              _StatTile(
                label: 'Valor est. (USD)',
                value: '\$${totalUsd.toStringAsFixed(2)}',
              ),
          ],
        ),
        const SizedBox(height: 18),
        Text('Curva de Mana (sem terrenos)', style: text.titleMedium),
        const SizedBox(height: 10),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: SizedBox(
              height: 140,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var i = 0; i <= 7; i++)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Text(
                              '${curve[i]}',
                              style: text.labelSmall?.copyWith(
                                color: AppTheme.muted,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Flexible(
                              child: FractionallySizedBox(
                                heightFactor: (curve[i]! / maxBucket).clamp(
                                  0.06,
                                  1.0,
                                ),
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: AppTheme.accent,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              i == 7 ? '7+' : '$i',
                              style: text.labelMedium,
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 18),
        Text('Categorias (Archidekt)', style: text.titleMedium),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: sortedCategories.isEmpty
                ? const Text('Adicione cartas ao deck para ver as categorias.')
                : Column(
                    children: [
                      for (final entry in sortedCategories)
                        _CategoryBarRow(
                          category: entry.key,
                          count: entry.value,
                          target: deck.format == DeckFormat.commander
                              ? DeckCategorizer.commanderTargets[entry.key]
                              : null,
                          total: totalCards == 0 ? 1 : totalCards,
                        ),
                    ],
                  ),
          ),
        ),
        const SizedBox(height: 18),
        Text('Cores das mágicas', style: text.titleMedium),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                for (final entry in colorCounts.entries)
                  if (entry.value > 0)
                    Chip(
                      avatar: CircleAvatar(
                        backgroundColor: _manaColor(entry.key),
                        child: Text(
                          entry.key,
                          style: const TextStyle(
                            fontSize: 11,
                            color: Colors.black,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      label: Text('${_manaLabel(entry.key)}: ${entry.value}'),
                    ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  List<String> _buildWarnings({
    required Deck deck,
    required List<DeckCard> commanders,
    required List<DeckCard> activeDeck,
    required int totalCards,
  }) {
    final warnings = <String>[];
    if (deck.format.hasCommander && commanders.isEmpty) {
      warnings.add('Nenhum comandante definido na zona de Comandante.');
    }
    if (totalCards < deck.format.targetSize) {
      warnings.add(
        'Faltam ${deck.format.targetSize - totalCards} cartas para atingir ${deck.format.targetSize}.',
      );
    } else if (deck.format == DeckFormat.commander && totalCards > 100) {
      warnings.add('Commander deve ter exatamente 100 cartas (atual: $totalCards).');
    }

    if (deck.format.isSingleton) {
      final countsByName = <String, int>{};
      for (final card in activeDeck) {
        final isBasic = card.typeLine.toLowerCase().contains('basic land');
        if (isBasic) continue;
        countsByName[card.name] = (countsByName[card.name] ?? 0) + card.quantity;
      }
      final duplicates = countsByName.entries
          .where((e) => e.value > 1)
          .map((e) => '${e.key} (${e.value}×)')
          .toList();
      if (duplicates.isNotEmpty) {
        warnings.add('Formato singleton — duplicadas: ${duplicates.join(', ')}.');
      }
    }

    if (deck.format.hasCommander && commanders.isNotEmpty) {
      final commanderIdentity = commanders
          .expand((c) => c.colorIdentity)
          .toSet();
      final offColor = <String>[];
      for (final card in activeDeck) {
        if (card.zone == DeckZone.commander) continue;
        final invalid = card.colorIdentity.any(
          (color) => !commanderIdentity.contains(color),
        );
        if (invalid) offColor.add(card.name);
      }
      if (offColor.isNotEmpty) {
        warnings.add(
          'Fora da identidade de cor do comandante: ${offColor.take(4).join(', ')}${offColor.length > 4 ? '…' : ''}.',
        );
      }
    }
    return warnings;
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 140),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: Theme.of(
              context,
            ).textTheme.labelMedium?.copyWith(color: AppTheme.muted),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}

class _CategoryBarRow extends StatelessWidget {
  const _CategoryBarRow({
    required this.category,
    required this.count,
    required this.total,
    this.target,
  });

  final String category;
  final int count;
  final int total;
  final (int, int)? target;

  @override
  Widget build(BuildContext context) {
    final targetLabel = target == null ? '' : ' (meta ${target!.$1}–${target!.$2})';
    final inRange =
        target == null || (count >= target!.$1 && count <= target!.$2);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(category),
              Text(
                '$count$targetLabel',
                style: TextStyle(
                  color: inRange ? AppTheme.foreground : AppTheme.accent,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          LinearProgressIndicator(
            value: (count / total).clamp(0.02, 1.0),
            minHeight: 6,
            borderRadius: BorderRadius.circular(4),
          ),
        ],
      ),
    );
  }
}

Color _manaColor(String code) => switch (code) {
  'W' => const Color(0xFFF8F3D4),
  'U' => const Color(0xFF7CC4FA),
  'B' => const Color(0xFF9E8FB2),
  'R' => const Color(0xFFF27D65),
  'G' => const Color(0xFF7ED18C),
  _ => const Color(0xFFB0BEC5),
};

String _manaLabel(String code) => switch (code) {
  'W' => 'Branco',
  'U' => 'Azul',
  'B' => 'Preto',
  'R' => 'Vermelho',
  'G' => 'Verde',
  _ => 'Incolor',
};
