import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../../core/app_theme.dart';
import '../../core/external_url.dart';
import '../../data/api_cache.dart';
import '../../domain/deck.dart';
import '../../domain/deck_categorizer.dart';
import '../../domain/price_service.dart';
import '../shared/card_widgets.dart';

class DeckStatsView extends StatefulWidget {
  const DeckStatsView({
    super.key,
    required this.deck,
    required this.cards,
    required this.ownedByName,
    this.store,
    this.fxRate,
    this.brlMultiplier,
    this.currency,
    this.ligaMagicQuote,
    this.onQuoteUpdated,
    this.onMultiplierUpdated,
    this.httpClient,
  });

  final Deck deck;
  final List<DeckCard> cards;
  final Map<String, int> ownedByName;
  final ApiCache? store;
  final FxRateSnapshot? fxRate;
  final double? brlMultiplier;
  final DisplayCurrency? currency;
  final LigaMagicDeckQuote? ligaMagicQuote;
  final ValueChanged<LigaMagicDeckQuote?>? onQuoteUpdated;
  final ValueChanged<double>? onMultiplierUpdated;
  final http.Client? httpClient;

  @override
  State<DeckStatsView> createState() => _DeckStatsViewState();
}

class _DeckStatsViewState extends State<DeckStatsView> {
  late FxRateSnapshot? _fxRate = widget.fxRate;
  late double _brlMultiplier = widget.brlMultiplier ?? 1.0;
  late DisplayCurrency _currency = widget.currency ?? DisplayCurrency.usd;
  late LigaMagicDeckQuote? _quote = widget.ligaMagicQuote;

  @override
  void initState() {
    super.initState();
    if (widget.store != null) {
      if (widget.fxRate == null) {
        unawaited(_loadFxRate());
      }
      if (widget.brlMultiplier == null) {
        unawaited(_loadMultiplier());
      }
      if (widget.currency == null) {
        unawaited(_loadCurrency());
      }
      if (widget.ligaMagicQuote == null && widget.deck.id != null) {
        unawaited(_loadQuote());
      }
    }
  }

  @override
  void didUpdateWidget(covariant DeckStatsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.fxRate != oldWidget.fxRate) {
      _fxRate = widget.fxRate;
    }
    if (widget.brlMultiplier != oldWidget.brlMultiplier &&
        widget.brlMultiplier != null) {
      _brlMultiplier = widget.brlMultiplier!;
    }
    if (widget.currency != oldWidget.currency && widget.currency != null) {
      _currency = widget.currency!;
    }
    if (widget.ligaMagicQuote != oldWidget.ligaMagicQuote) {
      _quote = widget.ligaMagicQuote;
    }
    if (widget.deck.id != oldWidget.deck.id &&
        widget.store != null &&
        widget.ligaMagicQuote == null &&
        widget.deck.id != null) {
      unawaited(_loadQuote());
    }
  }

  Future<void> _loadFxRate() async {
    final store = widget.store;
    if (store == null) return;
    try {
      final rate = await PriceService.loadUsdToBrlRate(
        store,
        client: widget.httpClient,
      );
      if (!mounted || widget.fxRate != null) return;
      setState(() => _fxRate = rate);
    } catch (_) {}
  }

  Future<void> _loadMultiplier() async {
    final store = widget.store;
    if (store == null) return;
    try {
      final mult = await PriceService.loadBrlMultiplier(store);
      if (!mounted || widget.brlMultiplier != null) return;
      setState(() => _brlMultiplier = mult);
    } catch (_) {}
  }

  Future<void> _loadCurrency() async {
    final store = widget.store;
    if (store == null) return;
    try {
      final currency = await PriceService.loadDisplayCurrency(store);
      if (!mounted || widget.currency != null) return;
      setState(() => _currency = currency);
    } catch (_) {}
  }

  Future<void> _loadQuote() async {
    final store = widget.store;
    final deckId = widget.deck.id;
    if (store == null || deckId == null) return;
    try {
      final quote = await PriceService.loadLigaMagicQuote(store, deckId);
      if (!mounted || widget.ligaMagicQuote != null) return;
      setState(() => _quote = quote);
    } catch (_) {}
  }

  String _formatDateBr(DateTime dt) {
    final local = dt.toLocal();
    final dd = local.day.toString().padLeft(2, '0');
    final mm = local.month.toString().padLeft(2, '0');
    final yyyy = local.year.toString();
    return '$dd/$mm/$yyyy';
  }

  Future<void> _quoteOnLigaMagic() async {
    final listText = PriceService.formatLigaMagicDeckList(widget.cards);
    if (listText.trim().isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Adicione cartas ao deck antes de cotar na LigaMagic.',
            ),
          ),
        );
      return;
    }
    await Clipboard.setData(ClipboardData(text: listText));
    await openExternalUrl(PriceService.ligaMagicDeckCreateUrl());
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text(
            'Lista copiada no padrão da LigaMagic! Cole no site para ver o preço real.',
          ),
        ),
      );
  }

  Future<void> _copyMissingForLigaMagic(int missingCount) async {
    final listText = PriceService.formatMissingLigaMagicDeckList(
      widget.cards,
      widget.ownedByName,
    );
    if (listText.trim().isEmpty) return;
    await Clipboard.setData(ClipboardData(text: listText));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            'Lista de $missingCount cartas faltantes copiada no padrão LigaMagic!',
          ),
        ),
      );
  }

  Future<void> _openCalibrateMultiplierDialog() async {
    final chosen = await showDialog<double>(
      context: context,
      builder: (_) => _CalibrateBrlDialog(initialMultiplier: _brlMultiplier),
    );
    if (chosen == null || !mounted) return;
    try {
      if (widget.store != null) {
        await PriceService.saveBrlMultiplier(widget.store!, chosen);
      }
      if (!mounted) return;
      setState(() => _brlMultiplier = chosen);
      widget.onMultiplierUpdated?.call(chosen);
    } catch (error) {
      if (mounted) showError(context, error);
    }
  }

  Future<void> _openSaveQuoteDialog() async {
    final action = await showDialog<_QuoteDialogResult>(
      context: context,
      builder: (_) => _SaveLigaMagicQuoteDialog(initialQuote: _quote),
    );
    if (action == null || !mounted) return;
    try {
      if (action.clear) {
        if (widget.store != null && widget.deck.id != null) {
          await PriceService.clearLigaMagicQuote(widget.store!, widget.deck.id!);
        }
        if (!mounted) return;
        setState(() => _quote = null);
        widget.onQuoteUpdated?.call(null);
        return;
      }
      final quote = action.quote!;
      if (widget.store != null && widget.deck.id != null) {
        await PriceService.saveLigaMagicQuote(
          widget.store!,
          widget.deck.id!,
          quote,
        );
      }
      if (!mounted) return;
      setState(() => _quote = quote);
      widget.onQuoteUpdated?.call(quote);
    } catch (error) {
      if (mounted) showError(context, error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final deck = widget.deck;
    final cards = widget.cards;
    final ownedByName = widget.ownedByName;
    final text = Theme.of(context).textTheme;
    final commanders = cards.where((c) => c.zone == DeckZone.commander).toList();
    final mainboard = cards.where((c) => c.zone == DeckZone.mainboard).toList();
    final activeDeck = [...commanders, ...mainboard];
    final sideboardCount = cards
        .where((c) => c.zone == DeckZone.sideboard)
        .fold<int>(0, (sum, c) => sum + c.quantity);
    final maybeboardCount = cards
        .where((c) => c.zone == DeckZone.maybeboard)
        .fold<int>(0, (sum, c) => sum + c.quantity);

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

    final remainingOwned = <String, int>{};
    for (final entry in ownedByName.entries) {
      final key = entry.key.trim().toLowerCase();
      if (key.isEmpty || entry.value <= 0) continue;
      remainingOwned[key] = (remainingOwned[key] ?? 0) + entry.value;
    }

    var ownedCount = 0;
    var missingCount = 0;
    var totalUsd = 0.0;
    var pricedCount = 0;
    var missingUsd = 0.0;
    var missingPricedCount = 0;
    for (final card in activeDeck) {
      final key = card.name.trim().toLowerCase();
      final owned = remainingOwned[key] ?? 0;
      final have = owned >= card.quantity ? card.quantity : owned;
      remainingOwned[key] = owned - have;
      final missing = card.quantity - have;
      ownedCount += have;
      missingCount += missing;
      final price = card.unitPriceUsd;
      if (price != null && price.isFinite && price >= 0) {
        totalUsd += price * card.quantity;
        pricedCount += card.quantity;
        if (missing > 0) {
          missingUsd += price * missing;
          missingPricedCount += missing;
        }
      }
    }
    final usdToBrl = _fxRate?.usdToBrl ?? PriceService.defaultUsdToBrl;
    final estimatedBrl = PriceService.estimateBrl(
      totalUsd,
      usdToBrl: usdToBrl,
      multiplier: _brlMultiplier,
    );
    final estimatedMissingBrl = PriceService.estimateBrl(
      missingUsd,
      usdToBrl: usdToBrl,
      multiplier: _brlMultiplier,
    );
    final fxFormatted = usdToBrl.toStringAsFixed(2).replaceAll('.', ',');
    final multiplierFormatted = _brlMultiplier
        .toStringAsFixed(2)
        .replaceAll('.', ',');
    final hasCustomMultiplier = (_brlMultiplier - 1.0).abs() > 0.001;
    final brlSubtitle = hasCustomMultiplier
        ? 'Baseado no TCGplayer (Scryfall) × câmbio R\$ $fxFormatted × fator ${multiplierFormatted}x'
        : 'Baseado no TCGplayer (Scryfall) × câmbio R\$ $fxFormatted';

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
        (a, b) => DeckCategorizer.compareCategories(
          a.key,
          b.key,
          customOrder: deck.customCategories,
        ),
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

    final warningsCard = warnings.isEmpty
        ? null
        : Card(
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
          );

    final summarySection = Wrap(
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
          value: '$ownedCount ($missingCount faltam)',
        ),
        if (sideboardCount > 0 || maybeboardCount > 0)
          _StatTile(
            label: 'Não contam',
            value: [
              if (sideboardCount > 0) '$sideboardCount Side',
              if (maybeboardCount > 0) '$maybeboardCount Maybe',
            ].join(' · '),
          ),
      ],
    );

    final pricingCard = Card(
      key: const Key('deck-stats-pricing-card'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.payments_outlined,
                  color: AppTheme.accent,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Valores do Deck (EUA · R\$ · LigaMagic)',
                    style: text.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Expanded(
                  child: Text(
                    'Preço EUA (TCGplayer)',
                    style: text.bodyMedium?.copyWith(color: AppTheme.muted),
                  ),
                ),
                Text(
                  PriceService.formatUsd(totalUsd),
                  style: text.titleMedium?.copyWith(
                    color: _currency == DisplayCurrency.usd
                        ? AppTheme.accent
                        : null,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              '$pricedCount / $totalCards ${totalCards == 1 ? 'carta' : 'cartas'} com preço',
              style: text.bodySmall?.copyWith(color: AppTheme.muted),
            ),
            const Divider(height: 20),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Expanded(
                  child: Text(
                    'Estimativa R\$ (BRL)',
                    style: text.bodyMedium?.copyWith(color: AppTheme.muted),
                  ),
                ),
                Text(
                  '≈ ${PriceService.formatBrl(estimatedBrl)}',
                  style: text.titleMedium?.copyWith(
                    color: _currency == DisplayCurrency.brl
                        ? AppTheme.accent
                        : null,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  brlSubtitle,
                  style: text.bodySmall?.copyWith(color: AppTheme.muted),
                ),
                OutlinedButton.icon(
                  key: const Key('deck-calibrate-brl-button'),
                  onPressed: _openCalibrateMultiplierDialog,
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  icon: const Icon(Icons.tune, size: 16),
                  label: const Text('Calibrar fator BR'),
                ),
              ],
            ),
            if (missingCount > 0) ...[
              const Divider(height: 20),
              Container(
                key: const Key('deck-stats-missing-cost-section'),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppTheme.background.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: AppTheme.accent.withValues(alpha: 0.28),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.shopping_bag_outlined,
                          color: AppTheme.accent,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Custo para completar ($missingCount faltantes)',
                            style: text.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: PriceService.formatUsd(missingUsd),
                            style: text.titleSmall?.copyWith(
                              color: _currency == DisplayCurrency.usd
                                  ? AppTheme.accent
                                  : AppTheme.foreground,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          TextSpan(
                            text: '  ·  ',
                            style: text.bodySmall?.copyWith(
                              color: AppTheme.muted,
                            ),
                          ),
                          TextSpan(
                            text:
                                '≈ ${PriceService.formatBrl(estimatedMissingBrl)}',
                            style: text.titleSmall?.copyWith(
                              color: _currency == DisplayCurrency.brl
                                  ? AppTheme.accent
                                  : AppTheme.foreground,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$missingPricedCount / $missingCount ${missingCount == 1 ? 'faltante' : 'faltantes'} com preço',
                      style: text.bodySmall?.copyWith(color: AppTheme.muted),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      key: const Key('deck-stats-copy-missing-ligamagic'),
                      onPressed: () => _copyMissingForLigaMagic(missingCount),
                      icon: const Icon(Icons.shopping_bag_outlined, size: 18),
                      label: const Text('Copiar só faltantes p/ LigaMagic'),
                    ),
                  ],
                ),
              ),
            ] else if (totalCards > 0) ...[
              const Divider(height: 20),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFF4ADE80).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: const Color(0xFF4ADE80).withValues(alpha: 0.35),
                  ),
                ),
                child: Text(
                  '✓ 100% das cartas deste deck estão na sua coleção',
                  style: text.bodySmall?.copyWith(
                    color: const Color(0xFF81C784),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
            const Divider(height: 20),
            Text(
              'Cotação LigaMagic',
              style: text.titleSmall?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            if (_quote != null) ...[
              Text(
                '${PriceService.formatBrl(_quote!.brlTotal)} · salva em ${_formatDateBr(_quote!.updatedAt)}',
                style: text.titleSmall?.copyWith(
                  color: const Color(0xFF81C784),
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (_quote!.note.trim().isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  _quote!.note.trim(),
                  style: text.bodySmall?.copyWith(color: AppTheme.muted),
                ),
              ],
            ] else
              Text(
                'Nenhuma cotação salva ainda',
                style: text.bodySmall?.copyWith(color: AppTheme.muted),
              ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  key: const Key('deck-quote-ligamagic-button'),
                  onPressed: _quoteOnLigaMagic,
                  icon: const Icon(Icons.open_in_new, size: 18),
                  label: const Text('Cotar na LigaMagic'),
                ),
                OutlinedButton.icon(
                  key: const Key('deck-save-ligamagic-quote-button'),
                  onPressed: _openSaveQuoteDialog,
                  icon: const Icon(Icons.bookmark_add_outlined, size: 18),
                  label: const Text('Salvar cotação da Liga'),
                ),
              ],
            ),
          ],
        ),
      ),
    );

    final manaCurveSection = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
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
      ],
    );

    final categoriesSection = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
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
      ],
    );

    final hasColorEntries = colorCounts.values.any((v) => v > 0);
    final colorsSection = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Cores das mágicas', style: text.titleMedium),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: hasColorEntries
                ? Wrap(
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
                            label: Text(
                              '${_manaLabel(entry.key)}: ${entry.value}',
                            ),
                          ),
                    ],
                  )
                : Text(
                    'Adicione mágicas ao deck para ver a distribuição de cores.',
                    style: text.bodyMedium?.copyWith(color: AppTheme.muted),
                  ),
          ),
        ),
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final isDesktop = constraints.maxWidth >= 880;
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1180),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (warningsCard != null) ...[
                    warningsCard,
                    const SizedBox(height: 12),
                  ],
                  if (isDesktop)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 11,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              summarySection,
                              const SizedBox(height: 16),
                              pricingCard,
                              const SizedBox(height: 18),
                              manaCurveSection,
                            ],
                          ),
                        ),
                        const SizedBox(width: 20),
                        Expanded(
                          flex: 10,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              colorsSection,
                              const SizedBox(height: 18),
                              categoriesSection,
                            ],
                          ),
                        ),
                      ],
                    )
                  else ...[
                    summarySection,
                    const SizedBox(height: 16),
                    pricingCard,
                    const SizedBox(height: 18),
                    manaCurveSection,
                    const SizedBox(height: 18),
                    categoriesSection,
                    const SizedBox(height: 18),
                    colorsSection,
                  ],
                ],
              ),
            ),
          ),
        );
      },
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
    final isCommander = DeckCategorizer.isCommanderCategory(category);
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
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isCommander) ...[
                    const Icon(
                      Icons.shield_outlined,
                      size: 15,
                      color: AppTheme.accent,
                    ),
                    const SizedBox(width: 5),
                  ],
                  Text(
                    category,
                    style: isCommander
                        ? const TextStyle(
                            color: AppTheme.accent,
                            fontWeight: FontWeight.w700,
                          )
                        : null,
                  ),
                ],
              ),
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

class _CalibrateBrlDialog extends StatefulWidget {
  const _CalibrateBrlDialog({required this.initialMultiplier});

  final double initialMultiplier;

  @override
  State<_CalibrateBrlDialog> createState() => _CalibrateBrlDialogState();
}

class _CalibrateBrlDialogState extends State<_CalibrateBrlDialog> {
  late double _value = widget.initialMultiplier.clamp(0.5, 2.0).toDouble();

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final formatted = _value.toStringAsFixed(2).replaceAll('.', ',');
    return AlertDialog(
      title: const Text('Calibrar fator BR'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Ajuste um fator sobre a conversão USD → BRL para aproximar preços praticados no Brasil.',
              style: text.bodySmall?.copyWith(color: AppTheme.muted),
            ),
            const SizedBox(height: 14),
            Text(
              'Fator atual: ${formatted}x',
              style: text.titleSmall?.copyWith(
                color: AppTheme.accent,
                fontWeight: FontWeight.w700,
              ),
              textAlign: TextAlign.center,
            ),
            Slider(
              min: 0.5,
              max: 2.0,
              divisions: 30,
              value: _value,
              label: '${formatted}x',
              onChanged: (next) => setState(() => _value = next),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => setState(() => _value = 1.0),
                child: const Text('Restaurar 1,00x'),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _value),
          child: const Text('Salvar'),
        ),
      ],
    );
  }
}

class _QuoteDialogResult {
  const _QuoteDialogResult.save(this.quote) : clear = false;
  const _QuoteDialogResult.remove() : quote = null, clear = true;

  final LigaMagicDeckQuote? quote;
  final bool clear;
}

class _SaveLigaMagicQuoteDialog extends StatefulWidget {
  const _SaveLigaMagicQuoteDialog({this.initialQuote});

  final LigaMagicDeckQuote? initialQuote;

  @override
  State<_SaveLigaMagicQuoteDialog> createState() =>
      _SaveLigaMagicQuoteDialogState();
}

class _SaveLigaMagicQuoteDialogState extends State<_SaveLigaMagicQuoteDialog> {
  late final TextEditingController _valueController = TextEditingController(
    text: widget.initialQuote != null
        ? widget.initialQuote!.brlTotal.toStringAsFixed(2).replaceAll('.', ',')
        : '',
  );
  late final TextEditingController _noteController = TextEditingController(
    text: widget.initialQuote?.note ?? '',
  );
  String? _error;

  @override
  void dispose() {
    _valueController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  static double? _parseBrlValue(String raw) {
    var clean = raw
        .trim()
        .replaceAll(RegExp(r'R\s*\$', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s+'), '');
    if (clean.isEmpty) return null;
    final hasComma = clean.contains(',');
    final hasDot = clean.contains('.');
    if (hasComma && hasDot) {
      if (clean.lastIndexOf(',') > clean.lastIndexOf('.')) {
        clean = clean.replaceAll('.', '').replaceAll(',', '.');
      } else {
        clean = clean.replaceAll(',', '');
      }
    } else if (hasComma) {
      clean = clean.replaceAll(',', '.');
    }
    final parsed = double.tryParse(clean);
    if (parsed == null || !parsed.isFinite || parsed < 0) return null;
    return parsed;
  }

  void _submit() {
    final parsed = _parseBrlValue(_valueController.text);
    if (parsed == null) {
      setState(() => _error = 'Informe um valor válido em reais (ex.: 642,50).');
      return;
    }
    Navigator.pop(
      context,
      _QuoteDialogResult.save(
        LigaMagicDeckQuote(
          brlTotal: parsed,
          updatedAt: DateTime.now().toUtc(),
          note: _noteController.text.trim(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Salvar cotação da LigaMagic'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const Key('ligamagic-quote-value-field'),
                controller: _valueController,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: 'Valor total (R\$)',
                  hintText: 'Ex: 642,50',
                  errorText: _error,
                ),
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('ligamagic-quote-note-field'),
                controller: _noteController,
                decoration: const InputDecoration(
                  labelText: 'Observação (opcional)',
                  hintText: 'Ex: Menor preço LigaMagic',
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        if (widget.initialQuote != null)
          TextButton(
            onPressed: () =>
                Navigator.pop(context, const _QuoteDialogResult.remove()),
            child: const Text('Remover'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          key: const Key('ligamagic-quote-save-confirm'),
          onPressed: _submit,
          child: const Text('Salvar'),
        ),
      ],
    );
  }
}
