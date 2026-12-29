import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../../core/app_theme.dart';
import '../../data/api_cache.dart';
import '../../data/collection_store.dart';
import '../../data/sync_client.dart';
import '../../data/trade_client.dart';
import '../../domain/price_service.dart';
import '../../domain/trade_models.dart';
import '../shared/card_widgets.dart';

/// Vitrine pública compartilhável (Have / Want) de um jogador.
/// Funciona com ou sem login — visitantes informam o nome ao declarar interesse.
class PublicTradeBinderScreen extends StatefulWidget {
  const PublicTradeBinderScreen({
    super.key,
    required this.store,
    required this.shareCode,
    this.serverUrl,
    this.tradeClient,
    this.syncClient,
    this.httpClient,
  });

  final CollectionStore store;
  final String shareCode;
  final String? serverUrl;
  final TradeClient? tradeClient;
  final SyncClient? syncClient;
  final http.Client? httpClient;

  @override
  State<PublicTradeBinderScreen> createState() =>
      _PublicTradeBinderScreenState();
}

class _PublicTradeBinderScreenState extends State<PublicTradeBinderScreen>
    with SingleTickerProviderStateMixin {
  static const String visitorProfileCacheKey = 'mtg-local:trade_visitor_profile';

  late final TradeClient _tradeClient =
      widget.tradeClient ??
      TradeClient(store: widget.store, client: widget.httpClient);
  late final SyncClient _syncClient =
      widget.syncClient ??
      SyncClient(store: widget.store, client: widget.httpClient);
  late final TabController _tabs = TabController(length: 2, vsync: this);

  TradeBinder? _binder;
  SyncSession? _session;
  ({List<TradeItem> theyHaveForMe, List<TradeItem> iHaveForThem})?
  _reverseMatch;
  bool _loading = true;
  String? _error;
  String _query = '';
  String _sortBy = 'Padrão';
  String _visitorName = '';
  String _visitorContact = '';
  final Set<String> _sentItemIds = {};
  final Map<String, int> _cartHave = {};
  final Map<String, int> _cartWant = {};

  DisplayCurrency _currency = DisplayCurrency.usd;
  FxRateSnapshot? _fxRate;
  double _brlMultiplier = 1.0;

  double get _usdToBrl => _fxRate?.usdToBrl ?? PriceService.defaultUsdToBrl;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    unawaited(_loadPricing());
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _loadPricing() async {
    try {
      final results = await Future.wait<Object>([
        PriceService.loadUsdToBrlRate(widget.store, client: widget.httpClient),
        PriceService.loadBrlMultiplier(widget.store),
        PriceService.loadDisplayCurrency(widget.store),
      ]);
      if (!mounted) return;
      setState(() {
        _fxRate = results[0] as FxRateSnapshot;
        _brlMultiplier = results[1] as double;
        _currency = results[2] as DisplayCurrency;
      });
    } catch (_) {}
  }

  Future<(String, String)> _loadVisitorProfile() async {
    try {
      final entry = await widget.store.readCache(visitorProfileCacheKey);
      if (entry == null || entry.body.trim().isEmpty) return ('', '');
      final decoded = jsonDecode(entry.body);
      if (decoded is Map) {
        final name = (decoded['name']?.toString() ?? '').trim();
        final contact = (decoded['contact']?.toString() ?? '').trim();
        return (name, contact);
      }
    } catch (_) {}
    return ('', '');
  }

  Future<void> _saveVisitorProfile(String name, String contact) async {
    final cleanName = name.trim();
    final cleanContact = contact.trim();
    _visitorName = cleanName;
    _visitorContact = cleanContact;
    try {
      await widget.store.writeCache(
        visitorProfileCacheKey,
        CacheEntry(
          jsonEncode({'name': cleanName, 'contact': cleanContact}),
          DateTime.utc(2099),
        ),
      );
    } catch (_) {}
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final session = await _syncClient.loadSession();
      final profile = await _loadVisitorProfile();
      final binder = await _tradeClient.fetchPublicBinder(
        widget.shareCode,
        serverUrl: widget.serverUrl ?? session?.serverUrl,
      );
      TradeBinder myLocalBinder = const TradeBinder();
      try {
        myLocalBinder = await _tradeClient.loadLocalBinder();
      } catch (_) {}
      ({List<TradeItem> theyHaveForMe, List<TradeItem> iHaveForThem})? reverse;
      final isDifferentBinder =
          myLocalBinder.shareCode.isEmpty ||
          binder.shareCode.toUpperCase() !=
              myLocalBinder.shareCode.toUpperCase();
      if (isDifferentBinder) {
        final computed = computeReverseBinderMatch(
          myBinder: myLocalBinder,
          theirBinder: binder,
        );
        if (computed.theyHaveForMe.isNotEmpty ||
            computed.iHaveForThem.isNotEmpty) {
          reverse = computed;
        }
      }
      if (!mounted) return;
      setState(() {
        _session = session;
        _visitorName = profile.$1;
        _visitorContact = profile.$2;
        _binder = binder;
        _reverseMatch = reverse;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  Future<void> _declareInterest(TradeItem item, TradeListType listType) async {
    var requesterName = _session?.username.isNotEmpty == true
        ? _session!.username
        : _visitorName;
    var contact = _visitorContact;
    var message = '';
    var qty = 1;
    var submitting = false;
    String? formError;

    final sent = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final isHave = listType == TradeListType.have;
          return AlertDialog(
            title: Text(
              isHave ? 'Tenho interesse nesta carta' : 'Eu tenho esta carta',
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      CardPicture(item.imageUri, width: 38),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.name,
                              style: Theme.of(ctx).textTheme.titleMedium
                                  ?.copyWith(
                                    color: AppTheme.accent,
                                    fontWeight: FontWeight.w700,
                                  ),
                            ),
                            if (item.setCode.isNotEmpty)
                              Text(
                                '${item.setCode.toUpperCase()}${item.collectorNumber.isNotEmpty ? ' · #${item.collectorNumber}' : ''} · ${finishLabel(item.finish)}',
                                style: Theme.of(ctx).textTheme.bodySmall
                                    ?.copyWith(color: AppTheme.muted),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  TextFormField(
                    key: const Key('trade-interest-name'),
                    initialValue: requesterName,
                    enabled: !submitting,
                    onChanged: (v) => requesterName = v,
                    decoration: InputDecoration(
                      labelText: _session != null
                          ? 'Seu nome (logado como @${_session!.username})'
                          : 'Seu nome *',
                      hintText: 'Ex.: Lucas',
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      const Expanded(child: Text('Quantidade:')),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        onPressed: submitting || qty <= 1
                            ? null
                            : () => setDialogState(() => qty--),
                        icon: const Icon(Icons.remove_circle_outline),
                      ),
                      Text('$qty / ${item.quantity}'),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        onPressed: submitting || qty >= item.quantity
                            ? null
                            : () => setDialogState(() => qty++),
                        icon: const Icon(Icons.add_circle_outline),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    key: const Key('trade-interest-contact'),
                    initialValue: contact,
                    enabled: !submitting,
                    onChanged: (v) => contact = v,
                    decoration: const InputDecoration(
                      labelText: 'Contato (opcional)',
                      hintText: 'WhatsApp, Discord ou mesa',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    key: const Key('trade-interest-message'),
                    initialValue: message,
                    enabled: !submitting,
                    maxLines: 2,
                    onChanged: (v) => message = v,
                    decoration: InputDecoration(
                      labelText: 'Recado (opcional)',
                      hintText: isHave
                          ? 'Ex.: Tenho interesse na foil, levo sexta!'
                          : 'Ex.: Tenho NM em inglês para trocar.',
                    ),
                  ),
                  if (formError != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      formError!,
                      style: const TextStyle(color: Colors.redAccent),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: submitting ? null : () => Navigator.pop(ctx, false),
                child: const Text('Cancelar'),
              ),
              FilledButton.icon(
                key: const Key('trade-interest-submit'),
                onPressed: submitting
                    ? null
                    : () async {
                        final cleanName = requesterName.trim();
                        if (cleanName.isEmpty) {
                          setDialogState(
                            () => formError = 'Informe seu nome para continuar.',
                          );
                          return;
                        }
                        setDialogState(() {
                          submitting = true;
                          formError = null;
                        });
                        try {
                          await _tradeClient.declareInterest(
                            shareCode: widget.shareCode,
                            listType: listType,
                            itemId: item.id,
                            requesterName: cleanName,
                            quantity: qty,
                            contact: contact.trim(),
                            message: message.trim(),
                            serverUrl:
                                widget.serverUrl ?? _session?.serverUrl,
                            session: _session,
                          );
                          await _saveVisitorProfile(cleanName, contact);
                          if (ctx.mounted) Navigator.pop(ctx, true);
                        } catch (error) {
                          setDialogState(() {
                            submitting = false;
                            formError = error.toString();
                          });
                        }
                      },
                icon: const Icon(Icons.send_rounded, size: 18),
                label: const Text('Enviar interesse'),
              ),
            ],
          );
        },
      ),
    );

    if (sent == true && mounted) {
      setState(() => _sentItemIds.add('${listType.name}:${item.id}'));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Interesse em "${item.name}" enviado para ${_binder?.displayName ?? 'o perfil'}!',
          ),
        ),
      );
    }
  }

  Widget _buildHeroHeader(TradeBinder binder) {
    final initial = binder.displayName.isNotEmpty
        ? binder.displayName.substring(0, 1).toUpperCase()
        : 'T';
    return ResponsivePageBody(
      maxWidth: 960,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              AppTheme.surface,
              AppTheme.background.withValues(alpha: 0.94),
            ],
          ),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: AppTheme.accent.withValues(alpha: 0.28),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 10,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircleAvatar(
                      radius: 20,
                      backgroundColor: AppTheme.accent.withValues(alpha: 0.18),
                      child: Text(
                        initial,
                        style: const TextStyle(
                          color: AppTheme.accent,
                          fontWeight: FontWeight.w800,
                          fontSize: 16,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            binder.displayName,
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                          Text(
                            'Código ${binder.shareCode} · ${binder.have.length} Have · ${binder.want.length} Want',
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: AppTheme.muted),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                SegmentedButton<DisplayCurrency>(
                  segments: const [
                    ButtonSegment<DisplayCurrency>(
                      value: DisplayCurrency.usd,
                      label: Text('US\$'),
                    ),
                    ButtonSegment<DisplayCurrency>(
                      value: DisplayCurrency.brl,
                      label: Text('R\$ est.'),
                    ),
                  ],
                  selected: {_currency},
                  showSelectedIcon: false,
                  style: ButtonStyle(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: WidgetStateProperty.all(
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    ),
                  ),
                  onSelectionChanged: (sel) {
                    if (sel.isNotEmpty) setState(() => _currency = sel.first);
                  },
                ),
              ],
            ),
            if (binder.bio.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                binder.bio,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: AppTheme.muted),
              ),
            ],
            if (binder.have.isNotEmpty || binder.want.isNotEmpty) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      decoration: const InputDecoration(
                        labelText: 'Filtrar cartas da vitrine',
                        prefixIcon: Icon(Icons.search, size: 20),
                        isDense: true,
                      ),
                      onChanged: (v) => setState(() => _query = v),
                    ),
                  ),
                  const SizedBox(width: 10),
                  DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      key: const Key('public-trade-sort'),
                      value: _sortBy,
                      items: const [
                        DropdownMenuItem(value: 'Padrão', child: Text('Padrão')),
                        DropdownMenuItem(
                          value: 'Maior valor',
                          child: Text('Maior valor'),
                        ),
                        DropdownMenuItem(
                          value: 'Menor valor',
                          child: Text('Menor valor'),
                        ),
                        DropdownMenuItem(value: 'Nome', child: Text('Nome')),
                      ],
                      onChanged: (value) {
                        if (value != null) setState(() => _sortBy = value);
                      },
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  void _autofillReverseMatches() {
    final binder = _binder;
    final reverse = _reverseMatch;
    if (binder == null || reverse == null) return;
    final theirWantNames = {
      for (final item in reverse.iHaveForThem)
        canonicalTradeCardName(item.name),
    };
    setState(() {
      for (final item in reverse.theyHaveForMe) {
        _cartHave.putIfAbsent(item.id, () => 1);
      }
      for (final wantItem in binder.want) {
        if (theirWantNames.contains(canonicalTradeCardName(wantItem.name))) {
          _cartWant.putIfAbsent(wantItem.id, () => 1);
        }
      }
    });
  }

  Widget _buildReverseMatchBanner() {
    final reverse = _reverseMatch;
    if (reverse == null) return const SizedBox.shrink();
    final wantMatches = reverse.theyHaveForMe.length;
    final haveMatches = reverse.iHaveForThem.length;
    return ResponsivePageBody(
      maxWidth: 960,
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Container(
        key: const Key('public-trade-reverse-match-banner'),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0xFF4ADE80).withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: const Color(0xFF4ADE80).withValues(alpha: 0.45),
          ),
        ),
        child: Wrap(
          spacing: 12,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Match com seu fichário!',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: const Color(0xFF4ADE80),
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '$wantMatches do seu Want disponíveis · $haveMatches do seu Have procuradas',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
            FilledButton.tonalIcon(
              key: const Key('public-trade-autofill-matches'),
              onPressed: _autofillReverseMatches,
              icon: const Icon(Icons.auto_awesome_rounded, size: 17),
              label: const Text('Montar proposta com matches'),
            ),
          ],
        ),
      ),
    );
  }

  void _toggleCartItem(TradeItem item, TradeListType listType) {
    final map = listType == TradeListType.have ? _cartHave : _cartWant;
    setState(() {
      if (map.containsKey(item.id)) {
        map.remove(item.id);
      } else {
        map[item.id] = 1;
      }
    });
  }

  String _formatBalancerAmount(double usd, {bool signed = false}) {
    final sign = signed
        ? (usd > 0.004 ? '+' : (usd < -0.004 ? '-' : ''))
        : '';
    final absUsd = usd.abs();
    if (_currency == DisplayCurrency.brl) {
      final brl = PriceService.estimateBrl(
        absUsd,
        usdToBrl: _usdToBrl,
        multiplier: _brlMultiplier,
      );
      return '$sign${PriceService.formatBrl(brl)}';
    }
    return '$sign${PriceService.formatUsd(absUsd)}';
  }

  ({
    List<(TradeItem, int)> haveEntries,
    List<(TradeItem, int)> wantEntries,
    double askUsd,
    double offerUsd,
    double diffUsd,
    int totalCount,
  }) _computeBalancer() {
    final binder = _binder;
    if (binder == null) {
      return (
        haveEntries: const [],
        wantEntries: const [],
        askUsd: 0,
        offerUsd: 0,
        diffUsd: 0,
        totalCount: 0,
      );
    }
    final haveById = {for (final item in binder.have) item.id: item};
    final wantById = {for (final item in binder.want) item.id: item};
    final haveEntries = <(TradeItem, int)>[];
    final wantEntries = <(TradeItem, int)>[];
    var askUsd = 0.0;
    var offerUsd = 0.0;
    var totalCount = 0;

    for (final entry in _cartHave.entries) {
      final item = haveById[entry.key];
      if (item == null || entry.value <= 0) continue;
      final qty = math.min(entry.value, item.quantity);
      haveEntries.add((item, qty));
      askUsd += (item.unitPriceUsd ?? 0.0) * qty;
      totalCount += qty;
    }
    for (final entry in _cartWant.entries) {
      final item = wantById[entry.key];
      if (item == null || entry.value <= 0) continue;
      final qty = math.min(entry.value, item.quantity);
      wantEntries.add((item, qty));
      offerUsd += (item.unitPriceUsd ?? 0.0) * qty;
      totalCount += qty;
    }
    return (
      haveEntries: haveEntries,
      wantEntries: wantEntries,
      askUsd: askUsd,
      offerUsd: offerUsd,
      diffUsd: offerUsd - askUsd,
      totalCount: totalCount,
    );
  }

  String _buildProposalSummaryText({
    required String binderOwner,
    required List<(TradeItem, int)> haveEntries,
    required List<(TradeItem, int)> wantEntries,
    required double askUsd,
    required double offerUsd,
    required double diffUsd,
    String note = '',
  }) {
    final buf = StringBuffer();
    buf.writeln('Proposta de troca para $binderOwner (${widget.shareCode.toUpperCase()})');
    if (haveEntries.isNotEmpty) {
      buf.writeln('');
      buf.writeln('Peço (Have):');
      for (final (item, qty) in haveEntries) {
        final price = item.unitPriceUsd == null
            ? ''
            : ' (${_formatBalancerAmount(item.unitPriceUsd! * qty)})';
        buf.writeln('• ${qty}× ${item.name}$price');
      }
    }
    if (wantEntries.isNotEmpty) {
      buf.writeln('');
      buf.writeln('Ofereço (Want):');
      for (final (item, qty) in wantEntries) {
        final price = item.unitPriceUsd == null
            ? ''
            : ' (${_formatBalancerAmount(item.unitPriceUsd! * qty)})';
        buf.writeln('• ${qty}× ${item.name}$price');
      }
    }
    buf.writeln('');
    buf.writeln(
      'Trade Balancer: Peço ${_formatBalancerAmount(askUsd)} · Ofereço ${_formatBalancerAmount(offerUsd)} · Dif ${_formatBalancerAmount(diffUsd, signed: true)}',
    );
    if (note.trim().isNotEmpty) {
      buf.writeln('Obs.: ${note.trim()}');
    }
    return buf.toString().trim();
  }

  Future<void> _openCartSheet() async {
    var requesterName = _session?.username.isNotEmpty == true
        ? _session!.username
        : _visitorName;
    var contact = _visitorContact;
    var message = '';
    var submitting = false;
    String? formError;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final bal = _computeBalancer();
          final ownerName = _binder?.displayName ?? widget.shareCode;

          void updateCartQty(
            Map<String, int> map,
            TradeItem item,
            int nextQty,
          ) {
            setSheetState(() {
              if (nextQty <= 0) {
                map.remove(item.id);
              } else {
                map[item.id] = math.min(nextQty, item.quantity);
              }
            });
            if (mounted) {
              setState(() {});
            }
            if (_cartHave.isEmpty && _cartWant.isEmpty && ctx.mounted) {
              Navigator.pop(ctx);
            }
          }

          return SafeArea(
            child: Padding(
              padding: EdgeInsets.only(
                left: 16,
                right: 16,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Proposta de Troca (${bal.totalCount} ${bal.totalCount == 1 ? 'carta' : 'cartas'})',
                      style: Theme.of(ctx).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppTheme.background,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: AppTheme.accent.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Trade Balancer',
                            style: Theme.of(ctx).textTheme.labelMedium
                                ?.copyWith(
                                  color: AppTheme.accent,
                                  fontWeight: FontWeight.w800,
                                ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Você pede: ${_formatBalancerAmount(bal.askUsd)} · Oferece: ${_formatBalancerAmount(bal.offerUsd)} · Dif: ${_formatBalancerAmount(bal.diffUsd, signed: true)}',
                            style: Theme.of(ctx).textTheme.bodyMedium
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                    ),
                    if (bal.haveEntries.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Text(
                        'Você pede (Have)',
                        style: Theme.of(ctx).textTheme.titleSmall?.copyWith(
                          color: AppTheme.accent,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      for (final (item, qty) in bal.haveEntries)
                        _buildCartItemRow(
                          ctx,
                          item: item,
                          qty: qty,
                          onChangeQty: (next) =>
                              updateCartQty(_cartHave, item, next),
                        ),
                    ],
                    if (bal.wantEntries.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Text(
                        'Você oferece (Want)',
                        style: Theme.of(ctx).textTheme.titleSmall?.copyWith(
                          color: const Color(0xFF81C784),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      for (final (item, qty) in bal.wantEntries)
                        _buildCartItemRow(
                          ctx,
                          item: item,
                          qty: qty,
                          onChangeQty: (next) =>
                              updateCartQty(_cartWant, item, next),
                        ),
                    ],
                    const SizedBox(height: 12),
                    TextFormField(
                      key: const Key('trade-cart-name'),
                      initialValue: requesterName,
                      enabled: !submitting,
                      onChanged: (v) => requesterName = v,
                      decoration: InputDecoration(
                        labelText: _session != null
                            ? 'Seu nome (logado como @${_session!.username})'
                            : 'Seu nome *',
                        hintText: 'Ex.: Lucas',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      key: const Key('trade-cart-contact'),
                      initialValue: contact,
                      enabled: !submitting,
                      onChanged: (v) => contact = v,
                      decoration: const InputDecoration(
                        labelText: 'Contato (opcional)',
                        hintText: 'WhatsApp, Discord ou mesa',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      key: const Key('trade-cart-message'),
                      initialValue: message,
                      enabled: !submitting,
                      maxLines: 2,
                      onChanged: (v) => message = v,
                      decoration: const InputDecoration(
                        labelText: 'Recado (opcional)',
                        hintText: 'Ex.: Podemos fechar sexta na loja!',
                      ),
                    ),
                    if (formError != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        formError!,
                        style: const TextStyle(color: Colors.redAccent),
                      ),
                    ],
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      key: const Key('trade-cart-copy-whatsapp'),
                      onPressed: submitting
                          ? null
                          : () async {
                              final text = _buildProposalSummaryText(
                                binderOwner: ownerName,
                                haveEntries: bal.haveEntries,
                                wantEntries: bal.wantEntries,
                                askUsd: bal.askUsd,
                                offerUsd: bal.offerUsd,
                                diffUsd: bal.diffUsd,
                                note: message,
                              );
                              await Clipboard.setData(
                                ClipboardData(text: text),
                              );
                              if (mounted) {
                                ScaffoldMessenger.of(context)
                                  ..hideCurrentSnackBar()
                                  ..showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                        'Resumo da proposta copiado para o WhatsApp!',
                                      ),
                                    ),
                                  );
                              }
                            },
                      icon: const Icon(Icons.copy_all_rounded, size: 18),
                      label: const Text('Copiar resumo p/ WhatsApp'),
                    ),
                    const SizedBox(height: 8),
                    FilledButton.icon(
                      key: const Key('trade-cart-submit'),
                      onPressed: submitting
                          ? null
                          : () async {
                              final cleanName = requesterName.trim();
                              final cleanContact = contact.trim();
                              if (cleanName.isEmpty) {
                                setSheetState(
                                  () => formError =
                                      'Informe seu nome para continuar.',
                                );
                                return;
                              }
                              setSheetState(() {
                                submitting = true;
                                formError = null;
                              });

                              final userMessage = message.trim();
                              final summaryTag =
                                  '[Proposta: pede ${_formatBalancerAmount(bal.askUsd)}, oferece ${_formatBalancerAmount(bal.offerUsd)}, dif ${_formatBalancerAmount(bal.diffUsd, signed: true)}]';
                              final combinedMessage = userMessage.isEmpty
                                  ? summaryTag
                                  : '$userMessage\n$summaryTag';

                              var sentCount = 0;
                              try {
                                final targets = <(TradeListType, TradeItem, int)>[
                                  for (final (item, qty) in bal.haveEntries)
                                    (TradeListType.have, item, qty),
                                  for (final (item, qty) in bal.wantEntries)
                                    (TradeListType.want, item, qty),
                                ];
                                for (final (listType, item, qty) in targets) {
                                  await _tradeClient.declareInterest(
                                    shareCode: widget.shareCode,
                                    listType: listType,
                                    itemId: item.id,
                                    requesterName: cleanName,
                                    quantity: qty,
                                    contact: cleanContact,
                                    message: combinedMessage,
                                    serverUrl:
                                        widget.serverUrl ?? _session?.serverUrl,
                                    session: _session,
                                  );
                                  sentCount++;
                                  _sentItemIds.add('${listType.name}:${item.id}');
                                  if (listType == TradeListType.have) {
                                    _cartHave.remove(item.id);
                                  } else {
                                    _cartWant.remove(item.id);
                                  }
                                }
                                await _saveVisitorProfile(
                                  cleanName,
                                  cleanContact,
                                );
                                if (mounted) setState(() {});
                                if (ctx.mounted) Navigator.pop(ctx);
                                if (mounted) {
                                  ScaffoldMessenger.of(context)
                                    ..hideCurrentSnackBar()
                                    ..showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          'Proposta com $sentCount ${sentCount == 1 ? 'carta' : 'cartas'} enviada para $ownerName!',
                                        ),
                                      ),
                                    );
                                }
                              } catch (error) {
                                if (mounted) setState(() {});
                                setSheetState(() {
                                  submitting = false;
                                  formError = error.toString();
                                });
                              }
                            },
                      icon: const Icon(Icons.send_rounded, size: 18),
                      label: const Text('Confirmar proposta'),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildCartItemRow(
    BuildContext context, {
    required TradeItem item,
    required int qty,
    required ValueChanged<int> onChangeQty,
  }) {
    final totalUsd =
        item.unitPriceUsd == null ? null : item.unitPriceUsd! * qty;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.name,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (totalUsd != null)
                  Text(
                    _formatBalancerAmount(totalUsd),
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: AppTheme.accent,
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: () => onChangeQty(qty - 1),
            icon: Icon(
              qty <= 1 ? Icons.delete_outline : Icons.remove_circle_outline,
              size: 18,
            ),
          ),
          Text('$qty/${item.quantity}'),
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: qty >= item.quantity ? null : () => onChangeQty(qty + 1),
            icon: const Icon(Icons.add_circle_outline, size: 18),
          ),
        ],
      ),
    );
  }

  Widget _buildItemList(List<TradeItem> items, TradeListType listType) {
    final isHave = listType == TradeListType.have;
    final filtered = items
        .where(
          (it) =>
              _query.trim().isEmpty ||
              it.name.toLowerCase().contains(_query.trim().toLowerCase()) ||
              it.setCode.toLowerCase().contains(_query.trim().toLowerCase()),
        )
        .toList();

    switch (_sortBy) {
      case 'Maior valor':
        filtered.sort((a, b) {
          final pa = a.unitPriceUsd;
          final pb = b.unitPriceUsd;
          if (pa == null && pb == null) return a.name.compareTo(b.name);
          if (pa == null) return 1;
          if (pb == null) return -1;
          return pb.compareTo(pa);
        });
      case 'Menor valor':
        filtered.sort((a, b) {
          final pa = a.unitPriceUsd;
          final pb = b.unitPriceUsd;
          if (pa == null && pb == null) return a.name.compareTo(b.name);
          if (pa == null) return 1;
          if (pb == null) return -1;
          return pa.compareTo(pb);
        });
      case 'Nome':
        filtered.sort(
          (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        );
      default:
        break;
    }

    if (filtered.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            items.isEmpty
                ? (isHave
                      ? 'Nenhuma carta disponível para troca no momento.'
                      : 'Nenhuma carta na lista de procuradas.')
                : 'Nenhuma carta encontrada para "$_query".',
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(color: AppTheme.muted),
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 32),
      children: [
        ResponsivePageBody(
          maxWidth: 960,
          child: Column(
            children: [
              for (final item in filtered)
                Builder(
                  builder: (context) {
                    final alreadySent = _sentItemIds.contains(
                      '${listType.name}:${item.id}',
                    );
                    final inCart = isHave
                        ? _cartHave.containsKey(item.id)
                        : _cartWant.containsKey(item.id);
                    final priceText = item.unitPriceUsd == null
                        ? null
                        : PriceService.formatPrimaryPrice(
                            item.unitPriceUsd!,
                            currency: _currency,
                            usdToBrl: _usdToBrl,
                            multiplier: _brlMultiplier,
                          );
                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: BorderSide(
                          color: alreadySent
                              ? const Color(0xFF4ADE80).withValues(alpha: 0.5)
                              : Colors.white10,
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            ZoomableCardPicture(
                              name: item.name,
                              thumbnailUri: item.imageUri,
                              imageUri: item.imageUri,
                              subtitle: [
                                if (item.setName.isNotEmpty) item.setName,
                                if (item.setCode.isNotEmpty)
                                  item.setCode.toUpperCase(),
                                if (item.collectorNumber.isNotEmpty)
                                  '#${item.collectorNumber}',
                              ].join(' · '),
                              priceLabel: PriceService.formatCardPriceSummary(
                                item.unitPriceUsd,
                                usdToBrl: _usdToBrl,
                                multiplier: _brlMultiplier,
                                currency: _currency,
                              ),
                              width: 46,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.name,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleSmall
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                  const SizedBox(height: 3),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        [
                                          '${item.quantity}×',
                                          if (item.setCode.isNotEmpty)
                                            item.setCode.toUpperCase(),
                                          if (item.collectorNumber.isNotEmpty)
                                            '#${item.collectorNumber}',
                                          finishLabel(item.finish),
                                        ].join(' · '),
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall
                                            ?.copyWith(color: AppTheme.muted),
                                      ),
                                      if (priceText != null)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 7,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: AppTheme.accent.withValues(
                                              alpha: 0.13,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              8,
                                            ),
                                          ),
                                          child: Text(
                                            priceText,
                                            style: Theme.of(context)
                                                .textTheme
                                                .labelSmall
                                                ?.copyWith(
                                                  color: AppTheme.accent,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                          ),
                                        ),
                                    ],
                                  ),
                                  if (item.note.isNotEmpty) ...[
                                    const SizedBox(height: 3),
                                    Text(
                                      item.note,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(color: AppTheme.accent),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            IconButton(
                              key: Key(
                                'public-trade-cart-toggle-${listType.name}-${item.id}',
                              ),
                              tooltip: inCart
                                  ? 'Remover da proposta'
                                  : 'Adicionar à proposta',
                              visualDensity: VisualDensity.compact,
                              onPressed: () => _toggleCartItem(item, listType),
                              icon: Icon(
                                inCart
                                    ? Icons.shopping_cart_checkout_rounded
                                    : Icons.add_shopping_cart_outlined,
                                color: inCart ? AppTheme.accent : null,
                              ),
                            ),
                            alreadySent
                                ? OutlinedButton.icon(
                                    key: Key('public-trade-action-${item.id}'),
                                    onPressed: () =>
                                        _declareInterest(item, listType),
                                    icon: const Icon(
                                      Icons.check_rounded,
                                      size: 16,
                                      color: Color(0xFF4ADE80),
                                    ),
                                    label: const Text('Enviado'),
                                  )
                                : FilledButton.tonal(
                                    key: Key('public-trade-action-${item.id}'),
                                    onPressed: () =>
                                        _declareInterest(item, listType),
                                    child: Text(isHave ? 'Quero' : 'Tenho'),
                                  ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final binder = _binder;
    final hasCart = _cartHave.isNotEmpty || _cartWant.isNotEmpty;
    final bal = hasCart ? _computeBalancer() : null;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          binder == null
              ? 'Trocas · ${widget.shareCode.toUpperCase()}'
              : 'Trocas de ${binder.displayName}',
        ),
        actions: [
          IconButton(
            tooltip: 'Atualizar',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
        bottom: binder == null
            ? null
            : TabBar(
                controller: _tabs,
                tabs: [
                  Tab(text: 'Have (${binder.have.length})'),
                  Tab(text: 'Want (${binder.want.length})'),
                ],
              ),
      ),
      bottomNavigationBar: bal == null || bal.totalCount == 0
          ? null
          : Container(
              key: const Key('public-trade-balancer-bar'),
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              decoration: BoxDecoration(
                color: AppTheme.surface,
                border: Border(
                  top: BorderSide(
                    color: AppTheme.accent.withValues(alpha: 0.35),
                  ),
                ),
              ),
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Trade Balancer',
                            style: Theme.of(context).textTheme.labelMedium
                                ?.copyWith(
                                  color: AppTheme.accent,
                                  fontWeight: FontWeight.w800,
                                ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        FilledButton.icon(
                          key: const Key('public-trade-cart-open'),
                          onPressed: _openCartSheet,
                          icon: const Icon(Icons.send_rounded, size: 18),
                          label: Text('Enviar proposta (${bal.totalCount})'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Você pede: ${_formatBalancerAmount(bal.askUsd)} · Oferece: ${_formatBalancerAmount(bal.offerUsd)} · Dif: ${_formatBalancerAmount(bal.diffUsd, signed: true)}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_error!, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: _load,
                      child: const Text('Tentar novamente'),
                    ),
                  ],
                ),
              ),
            )
          : Column(
              children: [
                _buildHeroHeader(binder!),
                _buildReverseMatchBanner(),
                Expanded(
                  child: TabBarView(
                    controller: _tabs,
                    children: [
                      _buildItemList(binder.have, TradeListType.have),
                      _buildItemList(binder.want, TradeListType.want),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}
