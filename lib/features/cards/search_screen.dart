import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../data/collection_store.dart';
import '../../data/scryfall_client.dart';
import '../../domain/card_print.dart';
import '../../domain/collection_card.dart';
import '../../domain/price_service.dart';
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
    this.initialQuery = '',
  });
  final CollectionStore store;
  final ScryfallClient api;
  final ValueChanged<int>? onAdded;
  final bool selectOnly;
  final int collectionId;
  final String initialQuery;
  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  late final _query = TextEditingController(text: widget.initialQuery);
  final _set = TextEditingController();
  String _language = '';
  List<CardPrint> _cards = [];
  bool _busy = false, _searched = false, _stale = false;
  String? _error;
  DisplayCurrency _currency = DisplayCurrency.usd;
  FxRateSnapshot? _fxRate;
  double _brlMultiplier = 1.0;

  double get _usdToBrl => _fxRate?.usdToBrl ?? PriceService.defaultUsdToBrl;

  @override
  void initState() {
    super.initState();
    unawaited(_loadPricing());
  }

  Future<void> _loadPricing() async {
    try {
      final results = await Future.wait<Object>([
        PriceService.loadDisplayCurrency(widget.store),
        PriceService.loadUsdToBrlRate(widget.store),
        PriceService.loadBrlMultiplier(widget.store),
      ]);
      if (!mounted) return;
      setState(() {
        _currency = results[0] as DisplayCurrency;
        _fxRate = results[1] as FxRateSnapshot;
        _brlMultiplier = results[2] as double;
      });
    } catch (_) {}
  }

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
      if (Navigator.canPop(context)) Navigator.pop(context, card);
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
    if (!mounted || saved == null) return;
    if (Navigator.canPop(context)) {
      Navigator.pop(context, saved);
    } else {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              '${saved.quantity}× ${saved.name} adicionado à coleção.',
            ),
          ),
        );
    }
  }

  List<DropdownMenuItem<String>> _languageItems() =>
      const [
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
                overflow: TextOverflow.ellipsis,
              ),
            ),
          )
          .toList();

  Widget _buildDesktopToolbar() {
    return ResponsivePageBody(
      maxWidth: 1120,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                flex: 4,
                child: TextField(
                  controller: _query,
                  enabled: !_busy,
                  decoration: const InputDecoration(
                    labelText: 'Nome da carta',
                    prefixIcon: Icon(Icons.search),
                  ),
                  onSubmitted: (_) => _search(),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: TextField(
                  controller: _set,
                  enabled: !_busy,
                  decoration: const InputDecoration(
                    labelText: 'Edição (opcional)',
                    hintText: 'm11',
                  ),
                  onSubmitted: (_) => _search(),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: DropdownButtonFormField<String>(
                  initialValue: _language,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Idioma'),
                  items: _languageItems(),
                  onChanged: _busy
                      ? null
                      : (value) => setState(() => _language = value!),
                ),
              ),
              const SizedBox(width: 12),
              FilledButton.icon(
                onPressed: _busy ? null : _search,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 16,
                  ),
                ),
                icon: const Icon(Icons.search, size: 18),
                label: Text(_busy ? 'Buscando…' : 'Buscar impressões'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMobileToolbar() {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          TextField(
            controller: _query,
            enabled: !_busy,
            decoration: const InputDecoration(labelText: 'Nome da carta'),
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
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Idioma'),
            items: _languageItems(),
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
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Buscar carta e edição')),
    body: LayoutBuilder(
      builder: (context, constraints) {
        final isDesktop = constraints.maxWidth >= 820;
        return CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Column(
                children: [
                  if (isDesktop)
                    _buildDesktopToolbar()
                  else
                    _buildMobileToolbar(),
                  if (_busy)
                    ResponsivePageBody(
                      maxWidth: isDesktop ? 1120 : double.infinity,
                      child: const LinearProgressIndicator(),
                    ),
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
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          _searched && !_busy
                              ? 'Nenhuma impressão encontrada. Revise os filtros.'
                              : 'Pesquise e selecione a edição correta.',
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (isDesktop && _cards.isNotEmpty)
              DesktopConstrainedSliver(
                maxWidth: 1120,
                minHorizontalPadding: 16,
                bottom: 24,
                sliver: SliverGrid(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 260,
                    mainAxisExtent: 430,
                    crossAxisSpacing: 14,
                    mainAxisSpacing: 14,
                  ),
                  delegate: SliverChildBuilderDelegate((context, index) {
                    final card = _cards[index];
                    return _SearchGridCard(
                      card: card,
                      currency: _currency,
                      usdToBrl: _usdToBrl,
                      brlMultiplier: _brlMultiplier,
                      onSelect: () => _select(card),
                    );
                  }, childCount: _cards.length),
                ),
              )
            else
              SliverList.builder(
                itemCount: _cards.length,
                itemBuilder: (_, index) {
                  final card = _cards[index];
                  return PrintOption(card: card, onSelect: () => _select(card));
                },
              ),
          ],
        );
      },
    ),
  );
}

class _SearchGridCard extends StatelessWidget {
  const _SearchGridCard({
    required this.card,
    required this.onSelect,
    this.currency = DisplayCurrency.usd,
    this.usdToBrl = PriceService.defaultUsdToBrl,
    this.brlMultiplier = 1.0,
  });

  final CardPrint card;
  final VoidCallback onSelect;
  final DisplayCurrency currency;
  final double usdToBrl;
  final double brlMultiplier;

  void _openPreview(BuildContext context, double? usd) {
    showCardZoomDialog(
      context,
      name: card.displayName,
      imageUri: card.imageUri ?? card.thumbnailUri,
      backImageUri: extractBackImageUriFromData(card.raw),
      subtitle:
          '${card.setName} · ${card.setCode.toUpperCase()} · #${card.collectorNumber}',
      priceLabel: usd == null
          ? null
          : PriceService.formatCardPriceSummary(
              usd,
              usdToBrl: usdToBrl,
              multiplier: brlMultiplier,
              currency: currency,
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final usd = cardPrintUsdPrice(card);
    final subtitle =
        '${card.setName} · ${card.setCode.toUpperCase()} · #${card.collectorNumber}';
    final priceLabel = usd == null
        ? null
        : PriceService.formatCardPriceSummary(
            usd,
            usdToBrl: usdToBrl,
            multiplier: brlMultiplier,
            currency: currency,
          );
    final finishTags = card.finishes
        .map(
          (f) => switch (f) {
            'nonfoil' => 'Non-Foil',
            'foil' => 'Foil',
            'etched' => 'Etched',
            _ => f,
          },
        )
        .join(' / ');

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onSelect,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Center(
                      child: ZoomableCardPicture(
                        name: card.displayName,
                        thumbnailUri: card.imageUri ?? card.thumbnailUri,
                        imageUri: card.imageUri ?? card.thumbnailUri,
                        backImageUri: extractBackImageUriFromData(card.raw),
                        subtitle: subtitle,
                        priceLabel: priceLabel,
                        width: 200,
                      ),
                    ),
                    Positioned(
                      top: 2,
                      right: 2,
                      child: Material(
                        color: AppTheme.background.withValues(alpha: 0.78),
                        shape: const CircleBorder(),
                        child: IconButton(
                          tooltip: 'Ampliar imagem',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _openPreview(context, usd),
                          icon: const Icon(Icons.zoom_in, size: 18),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Text(
                card.displayName,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: text.titleSmall?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 2),
              Text(
                '${card.setName} · ${card.setCode.toUpperCase()} #${card.collectorNumber}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.bodySmall?.copyWith(color: AppTheme.muted),
              ),
              const SizedBox(height: 2),
              Text(
                finishTags.isEmpty
                    ? languageLabel(card.language)
                    : '${languageLabel(card.language)} · $finishTags',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.labelSmall?.copyWith(color: AppTheme.accent),
              ),
              if (usd != null) ...[
                const SizedBox(height: 4),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: AppTheme.accent.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      PriceService.formatPrimaryPrice(
                        usd,
                        currency: currency,
                        usdToBrl: usdToBrl,
                        multiplier: brlMultiplier,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.labelMedium?.copyWith(
                        color: AppTheme.accent,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 8),
              FilledButton(
                onPressed: onSelect,
                child: const Text('Selecionar'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
