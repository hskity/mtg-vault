import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/app_theme.dart';
import '../../data/collection_store.dart';
import '../../data/scryfall_client.dart';
import '../../data/sync_client.dart';
import '../../data/trade_client.dart';
import '../../domain/card_print.dart';
import '../../domain/collection_card.dart';
import '../../domain/price_service.dart';
import '../../domain/trade_models.dart';
import '../shared/card_widgets.dart';
import '../sync/sync_screen.dart';
import 'public_trade_binder_screen.dart';

/// Hub de trocas atrelado ao perfil: Have, Want, Compartilhamento e Central de Trade.
class TradeHubScreen extends StatefulWidget {
  const TradeHubScreen({
    super.key,
    required this.store,
    required this.api,
    this.syncClient,
    this.tradeClient,
    this.initialTab = 0,
  });

  final CollectionStore store;
  final ScryfallClient api;
  final SyncClient? syncClient;
  final TradeClient? tradeClient;
  final int initialTab;

  @override
  State<TradeHubScreen> createState() => _TradeHubScreenState();
}

class _TradeHubScreenState extends State<TradeHubScreen>
    with SingleTickerProviderStateMixin {
  late final SyncClient _syncClient =
      widget.syncClient ?? SyncClient(store: widget.store);
  late final TradeClient _tradeClient =
      widget.tradeClient ?? TradeClient(store: widget.store);
  late final TabController _tabs = TabController(
    length: 3,
    vsync: this,
    initialIndex: widget.initialTab.clamp(0, 2),
  );

  SyncSession? _session;
  TradeBinder _binder = const TradeBinder();
  List<TradeInterest> _inbox = const [];
  int _pendingCount = 0;
  bool _loading = true;
  bool _busy = false;
  String? _statusMessage;

  String _haveQuery = '';
  String _wantQuery = '';
  String _inboxFilter = 'all'; // all | pending | accepted | declined

  DisplayCurrency _currency = DisplayCurrency.usd;
  FxRateSnapshot? _fxRate;
  double _brlMultiplier = 1.0;

  double get _usdToBrl => _fxRate?.usdToBrl ?? PriceService.defaultUsdToBrl;

  @override
  void initState() {
    super.initState();
    _tabs.addListener(() {
      if (!_tabs.indexIsChanging && mounted) setState(() {});
    });
    unawaited(_loadAll());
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
        PriceService.loadUsdToBrlRate(widget.store),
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

  Future<void> _setCurrency(DisplayCurrency next) async {
    if (_currency == next) return;
    setState(() => _currency = next);
    try {
      await PriceService.saveDisplayCurrency(widget.store, next);
    } catch (_) {}
  }

  String _formatPrice(double usd) => PriceService.formatPrimaryPrice(
    usd,
    currency: _currency,
    usdToBrl: _usdToBrl,
    multiplier: _brlMultiplier,
  );

  String _formatRelativeTime(int epochSeconds) {
    if (epochSeconds <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(
      epochSeconds * 1000,
      isUtc: true,
    ).toLocal();
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return 'agora';
    if (diff.inMinutes < 60) return 'há ${diff.inMinutes} min';
    if (diff.inHours < 24) return 'há ${diff.inHours}h';
    if (diff.inDays < 7) return 'há ${diff.inDays}d';
    final d = dt.day.toString().padLeft(2, '0');
    final m = dt.month.toString().padLeft(2, '0');
    return '$d/$m';
  }

  Future<void> _loadAll({bool showSpinner = true}) async {
    if (showSpinner && mounted) {
      setState(() {
        _loading = true;
        _statusMessage = null;
      });
    }
    try {
      final session = await _syncClient.loadSession();
      var binder = await _tradeClient.loadLocalBinder();
      var inbox = const <TradeInterest>[];
      var pending = binder.pendingCount;
      String? note;

      if (session != null) {
        try {
          binder = await _tradeClient.syncOrFetchMyBinder(session);
          final inboxSnap = await _tradeClient.fetchInbox(session);
          inbox = inboxSnap.interests;
          pending = inboxSnap.pendingCount;
        } catch (error) {
          note = 'Modo offline: ${error.toString()}';
        }
      }

      if (!mounted) return;
      setState(() {
        _session = session;
        _binder = binder;
        _inbox = inbox;
        _pendingCount = pending;
        _statusMessage = note;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _statusMessage = error.toString();
        _loading = false;
      });
    }
  }

  Future<void> _persistBinder(
    TradeBinder next, {
    bool regenerateCode = false,
  }) async {
    setState(() => _busy = true);
    try {
      final saved = await _tradeClient.saveMyBinder(
        next,
        session: _session,
        regenerateCode: regenerateCode,
      );
      if (!mounted) return;
      setState(() {
        _binder = saved;
        _busy = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      showError(context, error);
    }
  }

  Future<void> _adjustItemQuantity(
    TradeItem item,
    TradeListType type,
    int delta,
  ) async {
    final nextQty = item.quantity + delta;
    if (nextQty <= 0) {
      await _removeItem(item, type);
      return;
    }
    final previousBinder = _binder;
    final updatedBinder = type == TradeListType.have
        ? _binder.copyWith(
            have: _binder.have
                .map(
                  (e) => e.id == item.id ? e.copyWith(quantity: nextQty) : e,
                )
                .toList(),
          )
        : _binder.copyWith(
            want: _binder.want
                .map(
                  (e) => e.id == item.id ? e.copyWith(quantity: nextQty) : e,
                )
                .toList(),
          );
    setState(() => _binder = updatedBinder);
    try {
      final saved = await _tradeClient.saveMyBinder(
        updatedBinder,
        session: _session,
      );
      if (!mounted) return;
      if (identical(_binder, updatedBinder)) {
        setState(() => _binder = saved);
      }
    } catch (error) {
      if (!mounted) return;
      if (identical(_binder, updatedBinder)) {
        setState(() => _binder = previousBinder);
      }
      showError(context, error);
    }
  }

  Future<void> _addHaveFromCollection() async {
    final allCards = await widget.store.list();
    if (!mounted) return;
    if (allCards.isEmpty) {
      showError(context, 'Sua coleção ainda não possui cartas.');
      return;
    }

    var query = '';
    final picked = await showModalBottomSheet<CollectionCard>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final filtered = allCards
              .where(
                (c) =>
                    query.trim().isEmpty ||
                    c.name.toLowerCase().contains(query.trim().toLowerCase()),
              )
              .toList();
          return SafeArea(
            child: SizedBox(
              height: MediaQuery.of(ctx).size.height * 0.72,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Column(
                  children: [
                    Text(
                      'Adicionar carta da coleção ao Have',
                      style: Theme.of(ctx).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      decoration: const InputDecoration(
                        labelText: 'Filtrar coleção',
                        prefixIcon: Icon(Icons.search),
                      ),
                      onChanged: (v) => setSheetState(() => query = v),
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: ListView.builder(
                        itemCount: filtered.length,
                        itemBuilder: (ctx, i) {
                          final card = filtered[i];
                          return ListTile(
                            leading: CardPicture(card.thumbnailUri, width: 38),
                            title: Text(card.name),
                            subtitle: Text(
                              '${card.setCode.toUpperCase()} · #${card.collectorNumber} · ${finishLabel(card.finish)}',
                            ),
                            trailing: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text('${card.quantity}×'),
                                if (card.unitPriceUsd != null)
                                  Text(
                                    _formatPrice(card.unitPriceUsd!),
                                    style: Theme.of(ctx).textTheme.labelSmall
                                        ?.copyWith(color: AppTheme.accent),
                                  ),
                              ],
                            ),
                            onTap: () => Navigator.pop(ctx, card),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    if (picked == null || !mounted) return;

    var qty = 1;
    var note = '';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text('Ofertar ${picked.name}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Text('Quantidade para troca:'),
                  const Spacer(),
                  IconButton(
                    onPressed: qty <= 1
                        ? null
                        : () => setDialogState(() => qty--),
                    icon: const Icon(Icons.remove_circle_outline),
                  ),
                  Text('$qty / ${picked.quantity}'),
                  IconButton(
                    onPressed: qty >= picked.quantity
                        ? null
                        : () => setDialogState(() => qty++),
                    icon: const Icon(Icons.add_circle_outline),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextFormField(
                initialValue: note,
                onChanged: (v) => note = v,
                decoration: const InputDecoration(
                  labelText: 'Observação (opcional)',
                  hintText: 'Ex.: NM, aceito staples de Commander',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Adicionar ao Have'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      final updated = await _tradeClient.addCollectionCardToHave(
        picked,
        quantity: qty,
        note: note.trim(),
        session: _session,
      );
      if (!mounted) return;
      setState(() {
        _binder = updated;
        _busy = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      showError(context, error);
    }
  }

  Future<void> _addWantCard() async {
    var searchText = '';
    var noteText = '';
    var qty = 1;
    var searching = false;
    var results = <CardPrint>[];
    String? searchError;

    final addedItem = await showModalBottomSheet<TradeItem>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          Future<void> runSearch() async {
            final q = searchText.trim();
            if (q.isEmpty) return;
            setSheetState(() {
              searching = true;
              searchError = null;
            });
            try {
              final res = await widget.api.searchPrints(q, maxPages: 1);
              setSheetState(() {
                results = res.value.take(25).toList();
                searching = false;
              });
            } catch (err) {
              setSheetState(() {
                searching = false;
                searchError = err.toString();
              });
            }
          }

          return SafeArea(
            child: Padding(
              padding: EdgeInsets.only(
                left: 16,
                right: 16,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
              ),
              child: SizedBox(
                height: MediaQuery.of(ctx).size.height * 0.72,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Adicionar carta ao Want (Procurando)',
                      style: Theme.of(ctx).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            key: const Key('trade-want-search'),
                            initialValue: searchText,
                            onChanged: (v) => searchText = v,
                            decoration: const InputDecoration(
                              labelText: 'Nome da carta',
                              hintText: 'Ex.: Rhystic Study',
                            ),
                            onFieldSubmitted: (_) => unawaited(runSearch()),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: searching ? null : runSearch,
                          child: const Text('Buscar'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        const Text('Qtd:'),
                        IconButton(
                          onPressed: qty <= 1
                              ? null
                              : () => setSheetState(() => qty--),
                          icon: const Icon(Icons.remove_circle_outline),
                        ),
                        Text('$qty'),
                        IconButton(
                          onPressed: () => setSheetState(() => qty++),
                          icon: const Icon(Icons.add_circle_outline),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextFormField(
                            initialValue: noteText,
                            onChanged: (v) => noteText = v,
                            decoration: const InputDecoration(
                              labelText: 'Nota (opcional)',
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    OutlinedButton.icon(
                      key: const Key('trade-want-add-manual'),
                      onPressed: () {
                        final rawName = searchText.trim();
                        if (rawName.isEmpty) return;
                        Navigator.pop(
                          ctx,
                          TradeItem(
                            id: 'want-manual-${DateTime.now().microsecondsSinceEpoch}',
                            name: rawName,
                            quantity: qty,
                            note: noteText.trim(),
                          ),
                        );
                      },
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('Adicionar pelo nome digitado'),
                    ),
                    if (searching) ...[
                      const SizedBox(height: 8),
                      const LinearProgressIndicator(),
                    ],
                    if (searchError != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        searchError!,
                        style: const TextStyle(color: Colors.redAccent),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Expanded(
                      child: ListView.builder(
                        itemCount: results.length,
                        itemBuilder: (ctx, i) {
                          final print = results[i];
                          return ListTile(
                            leading: CardPicture(
                              print.thumbnailUri ?? print.imageUri,
                              width: 36,
                            ),
                            title: Text(print.name),
                            subtitle: Text(
                              '${print.setName} · ${print.setCode.toUpperCase()} #${print.collectorNumber}',
                            ),
                            onTap: () => Navigator.pop(
                              ctx,
                              TradeItem.fromCardPrint(
                                print,
                                quantity: qty,
                                note: noteText.trim(),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );

    if (addedItem == null || !mounted) return;
    final nextWant = List<TradeItem>.from(_binder.want)..add(addedItem);
    await _persistBinder(_binder.copyWith(want: nextWant));
  }

  Future<void> _removeItem(TradeItem item, TradeListType listType) async {
    if (listType == TradeListType.have) {
      final next = _binder.have.where((e) => e.id != item.id).toList();
      await _persistBinder(_binder.copyWith(have: next));
    } else {
      final next = _binder.want.where((e) => e.id != item.id).toList();
      await _persistBinder(_binder.copyWith(want: next));
    }
  }

  Future<void> _editTradeProfile() async {
    var nextName = _binder.displayName.isEmpty
        ? (_session?.username ?? '')
        : _binder.displayName;
    var nextBio = _binder.bio;
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Perfil de Troca'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              initialValue: nextName,
              onChanged: (v) => nextName = v,
              decoration: const InputDecoration(
                labelText: 'Nome exibido na vitrine',
              ),
            ),
            const SizedBox(height: 10),
            TextFormField(
              initialValue: nextBio,
              onChanged: (v) => nextBio = v,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Recado / regras de troca',
                hintText: 'Ex.: Troco presencialmente em SP ou pelos correios.',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Salvar'),
          ),
        ],
      ),
    );
    if (saved != true || !mounted) return;
    await _persistBinder(
      _binder.copyWith(
        displayName: nextName.trim(),
        bio: nextBio.trim(),
      ),
    );
  }

  Future<void> _copyShareLinkQuick() async {
    if (_session == null) {
      showError(
        context,
        'Faça login em Sincronização para gerar seu link compartilhável.',
      );
      return;
    }
    var current = _binder;
    if (current.shareCode.isEmpty) {
      await _persistBinder(current);
      current = _binder;
    }
    if (!mounted || current.shareCode.isEmpty) return;
    final shareUrl = TradeClient.buildShareUrl(
      current.shareCode,
      serverUrl: _session?.serverUrl,
    );
    await Clipboard.setData(ClipboardData(text: shareUrl));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Link da vitrine (${current.shareCode}) copiado!'),
        ),
      );
    }
  }

  String _buildShareWhatsAppSummary(TradeBinder binder, String shareUrl) {
    final name = binder.displayName.isNotEmpty
        ? binder.displayName
        : (_session?.username ?? 'Minha vitrine');
    final buf = StringBuffer();
    buf.writeln('Vitrine de Trocas — $name (${binder.shareCode})');

    List<TradeItem> topFive(List<TradeItem> items) {
      final copy = List<TradeItem>.from(items);
      copy.sort((a, b) {
        final pa = a.unitPriceUsd ?? -1.0;
        final pb = b.unitPriceUsd ?? -1.0;
        return pb.compareTo(pa);
      });
      return copy.take(5).toList();
    }

    if (binder.have.isNotEmpty) {
      buf.writeln('');
      buf.writeln('Disponíveis para troca (Have):');
      for (final item in topFive(binder.have)) {
        final price = item.unitPriceUsd == null
            ? ''
            : ' (${_formatPrice(item.unitPriceUsd!)})';
        buf.writeln('• ${item.quantity}× ${item.name}$price');
      }
      if (binder.have.length > 5) {
        buf.writeln('... e mais ${binder.have.length - 5} cartas.');
      }
    }

    if (binder.want.isNotEmpty) {
      buf.writeln('');
      buf.writeln('Procurando (Want):');
      for (final item in topFive(binder.want)) {
        final price = item.unitPriceUsd == null
            ? ''
            : ' (${_formatPrice(item.unitPriceUsd!)})';
        buf.writeln('• ${item.quantity}× ${item.name}$price');
      }
      if (binder.want.length > 5) {
        buf.writeln('... e mais ${binder.want.length - 5} cartas.');
      }
    }

    buf.writeln('');
    buf.writeln('Acesse minha vitrine: $shareUrl');
    return buf.toString().trim();
  }

  Future<void> _openShareSheet() async {
    if (_session == null) {
      final goLogin = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Conta necessária para compartilhar'),
          content: const Text(
            'Faça login em Sincronização para gerar seu link compartilhável e QR Code de troca.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton.icon(
              key: const Key('trade-share-login-cta'),
              onPressed: () => Navigator.pop(ctx, true),
              icon: const Icon(Icons.login_rounded, size: 18),
              label: const Text('Entrar em Sincronização'),
            ),
          ],
        ),
      );
      if (goLogin == true && mounted) {
        await Navigator.push<void>(
          context,
          MaterialPageRoute(
            builder: (_) => SyncScreen(
              store: widget.store,
              syncClient: _syncClient,
            ),
          ),
        );
        if (mounted) await _loadAll();
      }
      return;
    }
    var current = _binder;
    if (current.shareCode.isEmpty) {
      await _persistBinder(current);
      current = _binder;
    }
    if (!mounted || current.shareCode.isEmpty) return;

    final shareUrl = TradeClient.buildShareUrl(
      current.shareCode,
      serverUrl: _session?.serverUrl,
    );

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Compartilhar vitrine de trocas',
                style: Theme.of(ctx).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(
                'Qualquer pessoa com o link, código ou QR Code pode ver seu Have/Want e declarar interesse — mesmo sem conta.',
                style: Theme.of(
                  ctx,
                ).textTheme.bodySmall?.copyWith(color: AppTheme.muted),
              ),
              const SizedBox(height: 14),
              Center(
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: QrImageView(
                    key: const Key('trade-share-qr'),
                    data: shareUrl,
                    size: 176,
                    backgroundColor: Colors.white,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppTheme.background,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: AppTheme.accent.withValues(alpha: 0.4),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Código: ${current.shareCode}',
                      style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                        color: AppTheme.accent,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.5,
                      ),
                    ),
                    const SizedBox(height: 4),
                    SelectableText(
                      shareUrl,
                      style: Theme.of(ctx).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: shareUrl));
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Link de troca copiado!'),
                            ),
                          );
                        }
                      },
                      icon: const Icon(Icons.link_rounded, size: 18),
                      label: const Text('Copiar link'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        await Clipboard.setData(
                          ClipboardData(text: current.shareCode),
                        );
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Código de troca copiado!'),
                            ),
                          );
                        }
                      },
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      label: const Text('Copiar código'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const Key('trade-share-whatsapp-summary'),
                onPressed: () async {
                  final summary = _buildShareWhatsAppSummary(current, shareUrl);
                  await Clipboard.setData(ClipboardData(text: summary));
                  if (ctx.mounted) Navigator.pop(ctx);
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Resumo da vitrine copiado para o WhatsApp!',
                        ),
                      ),
                    );
                  }
                },
                icon: const Icon(Icons.chat_outlined, size: 18),
                label: const Text('Copiar resumo p/ WhatsApp'),
              ),
              const SizedBox(height: 4),
              TextButton.icon(
                onPressed: () {
                  Navigator.pop(ctx);
                  Navigator.push<void>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => PublicTradeBinderScreen(
                        store: widget.store,
                        shareCode: current.shareCode,
                        serverUrl: _session?.serverUrl,
                        tradeClient: _tradeClient,
                        syncClient: _syncClient,
                      ),
                    ),
                  );
                },
                icon: const Icon(Icons.visibility_outlined),
                label: const Text('Visualizar como visitante'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openByCodeDialog() async {
    var rawCode = '';
    final code = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Abrir vitrine por código'),
        content: TextFormField(
          onChanged: (v) => rawCode = v,
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(
            labelText: 'Código de troca (ex.: ABC123)',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, rawCode.trim().toUpperCase()),
            child: const Text('Abrir'),
          ),
        ],
      ),
    );
    if (code == null || code.isEmpty || !mounted) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => PublicTradeBinderScreen(
          store: widget.store,
          shareCode: code,
          serverUrl: _session?.serverUrl,
          tradeClient: _tradeClient,
          syncClient: _syncClient,
        ),
      ),
    );
  }

  Future<void> _acceptInterest(TradeInterest interest) async {
    final session = _session;
    if (session == null) return;
    final isHave = interest.listType == TradeListType.have;
    var removeFromCollection = isHave;
    var updateBinder = true;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Aceitar solicitação de troca?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${interest.requesterName} ${isHave ? 'quer' : 'tem'} ${interest.quantity}× ${interest.card.name}.',
              ),
              const SizedBox(height: 12),
              if (isHave)
                CheckboxListTile(
                  key: const Key('trade-accept-remove-collection'),
                  value: removeFromCollection,
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    'Remover ${interest.quantity}× da minha coleção',
                  ),
                  subtitle: const Text(
                    'Decrementa automaticamente a quantidade na coleção local.',
                  ),
                  onChanged: (v) =>
                      setDialogState(() => removeFromCollection = v ?? false),
                ),
              CheckboxListTile(
                value: updateBinder,
                contentPadding: EdgeInsets.zero,
                title: Text(
                  isHave
                      ? 'Atualizar minha lista Have'
                      : 'Atualizar minha lista Want',
                ),
                onChanged: (v) =>
                    setDialogState(() => updateBinder = v ?? false),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              key: const Key('trade-accept-confirm'),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Confirmar'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      await _tradeClient.resolveInterest(
        session,
        interestId: interest.id,
        status: TradeInterestStatus.accepted,
        updateBinder: updateBinder,
      );
      String feedback = 'Interesse aceito!';
      if (isHave && removeFromCollection) {
        final result = await _tradeClient.removeInterestCardFromCollection(
          interest,
        );
        if (result.matched) {
          feedback = result.remainingQuantity == 0
              ? 'Aceito! "${result.cardName}" foi removida da sua coleção.'
              : 'Aceito! ${result.removedQuantity}× "${result.cardName}" removida (restam ${result.remainingQuantity}×).';
          unawaited(_syncClient.tryAutoSync(force: true));
        } else {
          feedback =
              'Aceito! Carta não encontrada na coleção local para remoção.';
        }
      }
      await _loadAll(showSpinner: false);
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(feedback)));
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      showError(context, error);
    }
  }

  Future<void> _declineInterest(TradeInterest interest) async {
    final session = _session;
    if (session == null) return;
    setState(() => _busy = true);
    try {
      await _tradeClient.resolveInterest(
        session,
        interestId: interest.id,
        status: TradeInterestStatus.declined,
      );
      await _loadAll(showSpinner: false);
      if (mounted) setState(() => _busy = false);
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      showError(context, error);
    }
  }

  Widget _buildHeaderBanner() {
    final haveTotalUsd = _binder.have.fold<double>(
      0,
      (sum, item) => sum + (item.unitPriceUsd ?? 0) * item.quantity,
    );
    final hasHavePrices = _binder.have.any((i) => i.unitPriceUsd != null);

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
        child: Wrap(
          spacing: 12,
          runSpacing: 10,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      _binder.displayName.isEmpty
                          ? (_session?.username ?? 'Sua vitrine de trocas')
                          : _binder.displayName,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    if (_binder.shareCode.isNotEmpty)
                      InkWell(
                        onTap: _copyShareLinkQuick,
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: AppTheme.accent.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: AppTheme.accent.withValues(alpha: 0.45),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _binder.shareCode,
                                style: const TextStyle(
                                  color: AppTheme.accent,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 12,
                                  letterSpacing: 1.1,
                                ),
                              ),
                              const SizedBox(width: 4),
                              const Icon(
                                Icons.copy_rounded,
                                size: 13,
                                color: AppTheme.accent,
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  hasHavePrices
                      ? '${_binder.have.length} Have (${_formatPrice(haveTotalUsd)}) · ${_binder.want.length} Want'
                      : '${_binder.have.length} Have · ${_binder.want.length} Want',
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: AppTheme.muted),
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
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
                    if (sel.isNotEmpty) unawaited(_setCurrency(sel.first));
                  },
                ),
                if (_session != null)
                  FilledButton.tonalIcon(
                    onPressed: _busy ? null : _openShareSheet,
                    icon: const Icon(Icons.share_rounded, size: 17),
                    label: const Text('Compartilhar'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildListTab(List<TradeItem> items, TradeListType type) {
    final isHave = type == TradeListType.have;
    final query = isHave ? _haveQuery : _wantQuery;
    final filtered = items
        .where(
          (it) =>
              query.trim().isEmpty ||
              it.name.toLowerCase().contains(query.trim().toLowerCase()) ||
              it.setCode.toLowerCase().contains(query.trim().toLowerCase()),
        )
        .toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 88),
      children: [
        ResponsivePageBody(
          maxWidth: 960,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_statusMessage != null) ...[
                Card(
                  color: AppTheme.surface,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      _statusMessage!,
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(color: AppTheme.muted),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              if (items.length >= 3) ...[
                TextField(
                  decoration: InputDecoration(
                    labelText: isHave
                        ? 'Buscar no seu Have'
                        : 'Buscar no seu Want',
                    prefixIcon: const Icon(Icons.search, size: 20),
                    isDense: true,
                  ),
                  onChanged: (v) => setState(() {
                    if (isHave) {
                      _haveQuery = v;
                    } else {
                      _wantQuery = v;
                    }
                  }),
                ),
                const SizedBox(height: 10),
              ],
              if (filtered.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 36,
                    horizontal: 16,
                  ),
                  child: Column(
                    children: [
                      Icon(
                        isHave
                            ? Icons.swap_horiz_rounded
                            : Icons.favorite_border_rounded,
                        size: 46,
                        color: AppTheme.muted,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        items.isEmpty
                            ? (isHave
                                  ? 'Nenhuma carta no seu Have ainda.'
                                  : 'Nenhuma carta no seu Want ainda.')
                            : 'Nenhuma carta corresponde à busca.',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        isHave
                            ? 'Adicione cartas da sua coleção para disponibilizar na sua vitrine de troca.'
                            : 'Adicione cartas que você procura para amigos avisarem quando tiverem.',
                        textAlign: TextAlign.center,
                        style: Theme.of(
                          context,
                        ).textTheme.bodySmall?.copyWith(color: AppTheme.muted),
                      ),
                    ],
                  ),
                )
              else
                for (final item in filtered)
                  Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: const BorderSide(color: Colors.white10),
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
                            width: 44,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.name,
                                  style: Theme.of(context).textTheme.titleSmall
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                ),
                                const SizedBox(height: 3),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      [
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
                                    if (item.unitPriceUsd != null)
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
                                          _formatPrice(item.unitPriceUsd!),
                                          style: Theme.of(context)
                                              .textTheme
                                              .labelSmall
                                              ?.copyWith(
                                                color: AppTheme.accent,
                                                fontWeight: FontWeight.w700,
                                              ),
                                        ),
                                      ),
                                    if (isHave && item.hasPriceSpike)
                                      Tooltip(
                                        message:
                                            'Subiu de ${PriceService.formatUsd(item.baselinePriceUsd!)} para ${PriceService.formatUsd(item.unitPriceUsd!)} desde que entrou no Have — revise antes de trocar!',
                                        child: Container(
                                          key: Key(
                                            'trade-spike-badge-${item.id}',
                                          ),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 7,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: Colors.orange.withValues(
                                              alpha: 0.16,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              8,
                                            ),
                                            border: Border.all(
                                              color: Colors.orange.withValues(
                                                alpha: 0.5,
                                              ),
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              const Icon(
                                                Icons.trending_up_rounded,
                                                size: 13,
                                                color: Colors.orangeAccent,
                                              ),
                                              const SizedBox(width: 4),
                                              Text(
                                                'Spike +${(item.priceSpikeRatio! * 100).round()}%',
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .labelSmall
                                                    ?.copyWith(
                                                      color:
                                                          Colors.orangeAccent,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                    ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                if (item.note.isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    item.note,
                                    style: Theme.of(context).textTheme.bodySmall
                                        ?.copyWith(color: AppTheme.accent),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                key: Key(
                                  'trade-item-dec-${type.name}-${item.id}',
                                ),
                                tooltip: item.quantity <= 1
                                    ? 'Remover da lista'
                                    : 'Diminuir quantidade',
                                visualDensity: VisualDensity.compact,
                                onPressed: _busy
                                    ? null
                                    : () => _adjustItemQuantity(item, type, -1),
                                icon: Icon(
                                  item.quantity <= 1
                                      ? Icons.delete_outline
                                      : Icons.remove_circle_outline,
                                  size: 20,
                                ),
                              ),
                              Text(
                                '${item.quantity}×',
                                style: Theme.of(context).textTheme.labelLarge
                                    ?.copyWith(fontWeight: FontWeight.w800),
                              ),
                              IconButton(
                                key: Key(
                                  'trade-item-inc-${type.name}-${item.id}',
                                ),
                                tooltip: 'Aumentar quantidade',
                                visualDensity: VisualDensity.compact,
                                onPressed: _busy
                                    ? null
                                    : () => _adjustItemQuantity(item, type, 1),
                                icon: const Icon(
                                  Icons.add_circle_outline,
                                  size: 20,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildInboxTab() {
    if (_session == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.notifications_none_rounded, size: 48),
              const SizedBox(height: 10),
              const Text(
                'Conecte sua conta para receber notificações na Central de Trade.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: () async {
                  await Navigator.push<void>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => SyncScreen(
                        store: widget.store,
                        syncClient: _syncClient,
                      ),
                    ),
                  );
                  if (mounted) await _loadAll();
                },
                icon: const Icon(Icons.login_rounded),
                label: const Text('Entrar na conta'),
              ),
            ],
          ),
        ),
      );
    }

    final pendingList = _inbox.where((i) => i.isPending).toList();
    final acceptedList = _inbox
        .where((i) => i.status == TradeInterestStatus.accepted)
        .toList();
    final declinedList = _inbox
        .where((i) => i.status == TradeInterestStatus.declined)
        .toList();

    final visibleInbox = switch (_inboxFilter) {
      'pending' => pendingList,
      'accepted' => acceptedList,
      'declined' => declinedList,
      _ => _inbox,
    };

    return RefreshIndicator(
      onRefresh: () => _loadAll(showSpinner: false),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 32),
        children: [
          ResponsivePageBody(
            maxWidth: 960,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_inbox.isNotEmpty) ...[
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        ChoiceChip(
                          label: Text('Todas (${_inbox.length})'),
                          selected: _inboxFilter == 'all',
                          onSelected: (_) =>
                              setState(() => _inboxFilter = 'all'),
                        ),
                        const SizedBox(width: 8),
                        ChoiceChip(
                          label: Text('Pendentes (${pendingList.length})'),
                          selected: _inboxFilter == 'pending',
                          onSelected: (_) =>
                              setState(() => _inboxFilter = 'pending'),
                        ),
                        const SizedBox(width: 8),
                        ChoiceChip(
                          label: Text('Aceitas (${acceptedList.length})'),
                          selected: _inboxFilter == 'accepted',
                          onSelected: (_) =>
                              setState(() => _inboxFilter = 'accepted'),
                        ),
                        const SizedBox(width: 8),
                        ChoiceChip(
                          label: Text('Recusadas (${declinedList.length})'),
                          selected: _inboxFilter == 'declined',
                          onSelected: (_) =>
                              setState(() => _inboxFilter = 'declined'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (visibleInbox.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 40,
                      horizontal: 16,
                    ),
                    child: Column(
                      children: [
                        const Icon(
                          Icons.mark_email_read_outlined,
                          size: 46,
                          color: AppTheme.muted,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          _inbox.isEmpty
                              ? 'Nenhuma solicitação de troca ainda.'
                              : 'Nenhuma solicitação neste filtro.',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Compartilhe seu link de trocas para receber interesses aqui.',
                          textAlign: TextAlign.center,
                          style: Theme.of(
                            context,
                          ).textTheme.bodySmall?.copyWith(color: AppTheme.muted),
                        ),
                      ],
                    ),
                  )
                else
                  for (final item in visibleInbox) _buildInboxCard(item),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInboxCard(TradeInterest item) {
    final isHave = item.listType == TradeListType.have;
    final statusColor = switch (item.status) {
      TradeInterestStatus.pending => AppTheme.accent,
      TradeInterestStatus.accepted => const Color(0xFF4ADE80),
      TradeInterestStatus.declined => AppTheme.muted,
    };
    final statusLabel = switch (item.status) {
      TradeInterestStatus.pending => 'Pendente',
      TradeInterestStatus.accepted => 'Aceito',
      TradeInterestStatus.declined => 'Recusado',
    };
    final directionColor = isHave ? AppTheme.accent : const Color(0xFF4ADE80);
    final initial = item.requesterName.isNotEmpty
        ? item.requesterName.substring(0, 1).toUpperCase()
        : '?';
    final relTime = _formatRelativeTime(item.createdAt);

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: item.isPending
              ? AppTheme.accent.withValues(alpha: 0.45)
              : Colors.white10,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 16,
                  backgroundColor: AppTheme.accent.withValues(alpha: 0.18),
                  child: Text(
                    initial,
                    style: const TextStyle(
                      color: AppTheme.accent,
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        item.requesterName,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.background,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          item.isGuest
                              ? 'Visitante'
                              : '@${item.requesterUsername}',
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(color: AppTheme.muted),
                        ),
                      ),
                      if (relTime.isNotEmpty)
                        Text(
                          '· $relTime',
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(color: AppTheme.muted),
                        ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    statusLabel,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: statusColor,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CardPicture(item.card.imageUri, width: 42),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: directionColor.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          isHave ? 'Quer do seu Have' : 'Tem do seu Want',
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: directionColor,
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${item.quantity}× ${item.card.name}',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (item.card.setCode.isNotEmpty ||
                          item.card.unitPriceUsd != null)
                        Text(
                          [
                            if (item.card.setCode.isNotEmpty)
                              item.card.setCode.toUpperCase(),
                            if (item.card.collectorNumber.isNotEmpty)
                              '#${item.card.collectorNumber}',
                            if (item.card.unitPriceUsd != null)
                              _formatPrice(item.card.unitPriceUsd!),
                          ].join(' · '),
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: AppTheme.muted),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            if (item.contact.isNotEmpty) ...[
              const SizedBox(height: 8),
              InkWell(
                onTap: () async {
                  await Clipboard.setData(ClipboardData(text: item.contact));
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Contato copiado!')),
                    );
                  }
                },
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: AppTheme.background,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.chat_bubble_outline_rounded,
                        size: 14,
                        color: AppTheme.accent,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          item.contact,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: AppTheme.accent),
                        ),
                      ),
                      const SizedBox(width: 6),
                      const Icon(
                        Icons.copy_rounded,
                        size: 13,
                        color: AppTheme.muted,
                      ),
                    ],
                  ),
                ),
              ),
            ],
            if (item.message.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                '"${item.message}"',
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: AppTheme.muted),
              ),
            ],
            if (item.isPending) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      key: Key('trade-inbox-accept-${item.id}'),
                      onPressed: _busy ? null : () => _acceptInterest(item),
                      icon: const Icon(Icons.check_rounded, size: 18),
                      label: Text(isHave ? 'Aceitar e baixar' : 'Aceitar'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    key: Key('trade-inbox-decline-${item.id}'),
                    onPressed: _busy ? null : () => _declineInterest(item),
                    child: const Text('Recusar'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _openMatchesSheet() async {
    final session = _session;
    if (session == null) {
      final goLogin = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Conta necessária para matches'),
          content: const Text(
            'Faça login em Sincronização para cruzar automaticamente seu Have × Want com outros jogadores do servidor.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(ctx, true),
              icon: const Icon(Icons.login_rounded, size: 18),
              label: const Text('Entrar em Sincronização'),
            ),
          ],
        ),
      );
      if (goLogin == true && mounted) {
        await Navigator.push<void>(
          context,
          MaterialPageRoute(
            builder: (_) => SyncScreen(
              store: widget.store,
              syncClient: _syncClient,
            ),
          ),
        );
        if (mounted) await _loadAll();
      }
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => _TradeMatchesSheet(
        session: session,
        tradeClient: _tradeClient,
        onOpenPartner: (shareCode) {
          Navigator.pop(ctx);
          Navigator.push<void>(
            context,
            MaterialPageRoute(
              builder: (_) => PublicTradeBinderScreen(
                store: widget.store,
                shareCode: shareCode,
                serverUrl: session.serverUrl,
                tradeClient: _tradeClient,
                syncClient: _syncClient,
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Trocas (Have / Want)'),
        actions: [
          IconButton(
            key: const Key('trade-hub-matches-button'),
            tooltip: 'Encontrar matches de troca',
            onPressed: _busy ? null : _openMatchesSheet,
            icon: const Icon(Icons.auto_awesome_outlined),
          ),
          IconButton(
            tooltip: 'Abrir lista por código',
            onPressed: _openByCodeDialog,
            icon: const Icon(Icons.qr_code_scanner_rounded),
          ),
          IconButton(
            tooltip: 'Editar perfil de troca',
            onPressed: _busy ? null : _editTradeProfile,
            icon: const Icon(Icons.edit_outlined),
          ),
          IconButton(
            tooltip: 'Compartilhar vitrine',
            onPressed: _busy ? null : _openShareSheet,
            icon: const Icon(Icons.share_outlined),
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          onTap: (_) => setState(() {}),
          tabs: [
            Tab(text: 'Have (${_binder.have.length})'),
            Tab(text: 'Want (${_binder.want.length})'),
            Tab(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Central'),
                  if (_pendingCount > 0) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.redAccent,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '$_pendingCount',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
      floatingActionButton: _tabs.index == 2
          ? null
          : FloatingActionButton.extended(
              onPressed: _busy
                  ? null
                  : (_tabs.index == 0 ? _addHaveFromCollection : _addWantCard),
              icon: const Icon(Icons.add),
              label: Text(
                _tabs.index == 0 ? 'Adicionar Have' : 'Adicionar Want',
              ),
            ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                if (_busy) const LinearProgressIndicator(),
                _buildHeaderBanner(),
                Expanded(
                  child: TabBarView(
                    controller: _tabs,
                    children: [
                      _buildListTab(_binder.have, TradeListType.have),
                      _buildListTab(_binder.want, TradeListType.want),
                      _buildInboxTab(),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}

class _TradeMatchesSheet extends StatefulWidget {
  const _TradeMatchesSheet({
    required this.session,
    required this.tradeClient,
    required this.onOpenPartner,
  });

  final SyncSession session;
  final TradeClient tradeClient;
  final ValueChanged<String> onOpenPartner;

  @override
  State<_TradeMatchesSheet> createState() => _TradeMatchesSheetState();
}

class _TradeMatchesSheetState extends State<_TradeMatchesSheet> {
  bool _loading = true;
  String? _error;
  List<TradePartnerMatch> _matches = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_loadMatches());
  }

  Future<void> _loadMatches() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final matches = await widget.tradeClient.fetchTradeMatches(widget.session);
      if (!mounted) return;
      setState(() {
        _matches = matches;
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

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      key: const Key('trade-hub-matches-sheet'),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.72,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.auto_awesome_rounded,
                    color: AppTheme.accent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Matches de Troca (Have × Want)',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Atualizar matches',
                    onPressed: _loading ? null : _loadMatches,
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : _error != null
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(_error!, textAlign: TextAlign.center),
                            const SizedBox(height: 10),
                            FilledButton(
                              onPressed: _loadMatches,
                              child: const Text('Tentar novamente'),
                            ),
                          ],
                        ),
                      )
                    : _matches.isEmpty
                    ? Center(
                        child: Text(
                          'Nenhum match encontrado ainda com outros jogadores do servidor.',
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(color: AppTheme.muted),
                        ),
                      )
                    : ListView.builder(
                        itemCount: _matches.length,
                        itemBuilder: (ctx, idx) {
                          final match = _matches[idx];
                          final title = match.partnerDisplayName.isNotEmpty
                              ? match.partnerDisplayName
                              : match.partnerUsername;
                          return Card(
                            margin: const EdgeInsets.only(bottom: 10),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                              side: BorderSide(
                                color: match.isMutual
                                    ? const Color(0xFF4ADE80)
                                          .withValues(alpha: 0.45)
                                    : Colors.white10,
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Wrap(
                                          spacing: 6,
                                          runSpacing: 4,
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          children: [
                                            Text(
                                              title,
                                              style: Theme.of(ctx)
                                                  .textTheme
                                                  .titleSmall
                                                  ?.copyWith(
                                                    fontWeight: FontWeight.w800,
                                                  ),
                                            ),
                                            if (match
                                                .partnerUsername
                                                .isNotEmpty)
                                              Text(
                                                '@${match.partnerUsername}',
                                                style: Theme.of(ctx)
                                                    .textTheme
                                                    .labelSmall
                                                    ?.copyWith(
                                                      color: AppTheme.muted,
                                                    ),
                                              ),
                                            if (match.isMutual)
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 7,
                                                      vertical: 2,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: const Color(
                                                    0xFF4ADE80,
                                                  ).withValues(alpha: 0.16),
                                                  borderRadius:
                                                      BorderRadius.circular(8),
                                                ),
                                                child: Text(
                                                  'Mútuo',
                                                  style: Theme.of(ctx)
                                                      .textTheme
                                                      .labelSmall
                                                      ?.copyWith(
                                                        color: const Color(
                                                          0xFF4ADE80,
                                                        ),
                                                        fontWeight:
                                                            FontWeight.w800,
                                                      ),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                      FilledButton.tonal(
                                        onPressed: () => widget.onOpenPartner(
                                          match.shareCode,
                                        ),
                                        child: const Text('Abrir vitrine'),
                                      ),
                                    ],
                                  ),
                                  if (match.theyHaveForYou.isNotEmpty) ...[
                                    const SizedBox(height: 6),
                                    Text(
                                      'Tem para você (${match.theyHaveForYou.length}): ${match.theyHaveForYou.map((e) => e.name).join(', ')}',
                                      style: Theme.of(ctx).textTheme.bodySmall
                                          ?.copyWith(
                                            color: const Color(0xFF4ADE80),
                                          ),
                                    ),
                                  ],
                                  if (match.youHaveForThem.isNotEmpty) ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      'Você tem para ele (${match.youHaveForThem.length}): ${match.youHaveForThem.map((e) => e.name).join(', ')}',
                                      style: Theme.of(ctx).textTheme.bodySmall
                                          ?.copyWith(color: AppTheme.accent),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
